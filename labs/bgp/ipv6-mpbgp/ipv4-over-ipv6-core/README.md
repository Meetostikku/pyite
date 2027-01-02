# End-to-end IPv4 forwarding across the IPv6-only core

## Introduction

**Multiprotocol BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS). Multiprotocol BGP (MP-BGP) lets it carry routes of protocols other than Internet Protocol version 4 (IPv4), and Request for Comments (RFC) 8950 lets an IPv4 route carry an Internet Protocol version 6 (IPv6) next hop. `bgp-ipv6-mpbgp-mpbgp-ipv6` tells MP-BGP's story, and `bgp-ipv6-mpbgp-extended-nexthop` tells where the IPv6 next hop came from.

**What this lab is about: an IPv4 service across an IPv6-only core.** A network can run only IPv6 on its transit links and still forward its customers' IPv4 traffic. That is the goal of this lab: no IPv4 address on any core link, and IPv4 packets crossing from edge to edge.

**Where the problem came from.** In July 2007 a working group described how to join IPv4 networks across an IPv6-only network, and the reverse ([RFC 4925](https://www.rfc-editor.org/rfc/rfc4925.html#section-1)). Its framework for backbones, RFC 5565, followed in June 2009.

The problem is older than RFC 8950. An earlier framework, RFC 5565, describes backbones that join IPv4 networks across an IPv6-only core. In its IPv4-over-IPv6 case, the interior routers know nothing of IPv4: they hold no IPv4 routes and aren't expected to read an IPv4 header. So the edge router must wrap each IPv4 packet in a tunnel. The edge still needed a way to announce an IPv4 route with an IPv6 next hop ([RFC 5565 §1](https://www.rfc-editor.org/rfc/rfc5565.html#section-1)).

This lab uses the same kind of announcement but skips the tunnel. The framework calls this **native forwarding**: every router on the path reads the packet's own header. The trade is easy to state.

A tunneled core keeps customer routes out of its interior routers and pays with an extra header on every packet. A native core adds no header, but its routers must hold the IPv4 routes themselves.

**Where this lab fits.** This is the last of three labs in the MP-BGP and IPv6 series of the BGP module. `extended-nexthop` let `r1` and `r2` exchange IPv4 routes with IPv6 next hops; here you extend that to `r2–r3` and follow IPv4 packets, and the errors they trigger, across the whole core. The next series, on scale and convergence, turns to how fast BGP reacts to failures.

## Before you start

<!-- only: srl -->
- `bgp-ipv6-mpbgp-extended-nexthop`: Request for Comments (RFC) 2545 IPv6 next hops and RFC 8950 Extended Next Hop on `r1–r2`.
<!-- /only -->
<!-- only: frr -->
- `bgp-ipv6-mpbgp-extended-nexthop-frr`: Request for Comments (RFC) 2545 IPv6 next hops and RFC 8950 Extended Next Hop on `r1–r2`.
<!-- /only -->
- Traceroute and Time to Live (TTL): each router lowers a packet's TTL by one, and the router that brings it to zero sends an error back.

## Scenario

<!-- only: srl -->
`r1` (Nokia SR Linux, Autonomous System (AS) 65001) and `r2` (FRRouting (FRR), AS 65002) now exchange Internet Protocol version 4 (IPv4) prefixes with Internet Protocol version 6 (IPv6) next hops, using RFC 8950. So `r2` knows `192.168.1.0/24` via `2001:db8:0:1::`. But `r2–r3` still runs IPv6 unicast only, so `h1` cannot reach `h2` (`192.168.2.10`) over IPv4 yet. In this lab you enable RFC 8950 on `r2–r3`, then verify unencapsulated IPv4 forwarding across the IPv6-only core.
<!-- /only -->
<!-- only: frr -->
`r1` (Autonomous System (AS) 65001) and `r2` (AS 65002), both FRRouting (FRR), now exchange Internet Protocol version 4 (IPv4) prefixes with Internet Protocol version 6 (IPv6) next hops, using RFC 8950. So `r2` knows `192.168.1.0/24` via `2001:db8:0:1::`. But `r2–r3` still runs IPv6 unicast only, so `h1` cannot reach `h2` (`192.168.2.10`) over IPv4 yet. In this lab you enable RFC 8950 on `r2–r3`, then verify unencapsulated IPv4 forwarding across the IPv6-only core.
<!-- /only -->

| Node | Platform | Role / AS | Transit link (`r2–r3`) | IPv4 loopback / Local Area Network (LAN) |
|---|---|---|---|---|
| `r2` | FRR | Transit, AS 65002 | `eth2` `2001:db8:0:2::/127` → `r3` | `lo` `10.255.0.2/32` |
| `r3` | FRR | Edge, AS 65003 | `eth1` `2001:db8:0:2::1/127` → `r2` | `lo` `10.255.0.3/32`, `eth2` `192.168.2.1/24` → `h2` |
| `h1`, `h2` | Host | Dual-stack hosts | — | `192.168.1.10/24` → `r1`, `192.168.2.10/24` → `r3` |

## Concepts for this lab

<!-- only: srl -->
In the previous lab (`bgp-ipv6-mpbgp-extended-nexthop`), `r1` and `r2` negotiated RFC 8950 Capability `5` (`EXT_NH_ENCODING`). That let them exchange IPv4 prefixes with IPv6 next hops over their IPv6 Border Gateway Protocol (BGP) session. Extending RFC 8950 across `r2–r3` completes an **IPv4-over-IPv6-only core**: zero IPv4 transit subnets and zero tunnel headers. The reading lesson `bgp-reading-mpbgp-and-convergence` covers it in more depth.
<!-- /only -->
<!-- only: frr -->
In the previous lab (`bgp-ipv6-mpbgp-extended-nexthop-frr`), `r1` and `r2` negotiated RFC 8950 Capability `5` (`EXT_NH_ENCODING`). That let them exchange IPv4 prefixes with IPv6 next hops over their IPv6 Border Gateway Protocol (BGP) session. Extending RFC 8950 across `r2–r3` completes an **IPv4-over-IPv6-only core**: zero IPv4 transit subnets and zero tunnel headers. The reading lesson `bgp-reading-mpbgp-and-convergence` covers it in more depth.
<!-- /only -->

### One packet, hop by hop

Trace an IPv4 packet from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) across the IPv6-only core:

1. **`h1 → r1`:** `h1` sends an ordinary IPv4 packet to its default gateway `192.168.1.1`.
<!-- only: srl -->
2. **`r1 → r2`:** `r1` looks up `192.168.2.0/24` in its IPv4 Forwarding Information Base (FIB) and finds IPv6 next hop `2001:db8:0:1::1` on `e1-1`. It resolves `r2`'s Media Access Control (MAC) address with IPv6 Neighbor Discovery (ND), and sends a plain Ethernet (`0x0800`) + IPv4 frame.
3. **`r2 → r3`:** Linux/FRR accepts the incoming IPv4 packet on IPv6-only `eth1` automatically once `net.ipv4.ip_forward=1` is enabled. (SR Linux needed `ipv4 unnumbered` for this in the previous lab.) `r2`'s IPv4 FIB points `192.168.2.0/24` straight at `r3`'s RFC 2545 link-local next hop (`via inet6 fe80::... dev eth2`). `r2` resolves `r3`'s MAC with IPv6 ND and forwards plain Ethernet + IPv4 to `r3`.

   The two neighbors name their next hops differently. FRR on `r3` sends a global and a link-local address, and `r2` uses the link-local one. SR Linux on `r1` sends only its global address, so `r2` reaches `192.168.1.0/24` `via inet6 2001:db8:0:1::`.
<!-- /only -->
<!-- only: frr -->
2. **`r1 → r2`:** `r1` looks up `192.168.2.0/24` in its IPv4 Forwarding Information Base (FIB). It finds an IPv6 next hop on `eth1`: `r2`'s link-local address, learned with RFC 2545. It resolves `r2`'s Media Access Control (MAC) address with IPv6 Neighbor Discovery (ND), and sends a plain Ethernet (`0x0800`) + IPv4 frame.
3. **`r2 → r3`:** Linux/FRR accepts the incoming IPv4 packet on IPv6-only `eth1` automatically once `net.ipv4.ip_forward=1` is enabled. The interface needs no IPv4 address of its own. `r2`'s IPv4 FIB points `192.168.2.0/24` straight at `r3`'s RFC 2545 link-local next hop (`via inet6 fe80::... dev eth2`). `r2` resolves `r3`'s MAC with IPv6 ND and forwards plain Ethernet + IPv4 to `r3`.
<!-- /only -->
4. **`r3 → h2`:** `r3` delivers the packet to `h2` over `192.168.2.0/24`.

### Who answers with an ICMP error?

Sometimes a router must send an Internet Control Message Protocol (ICMP) error back to the sender:

- **Time Exceeded**, when a packet's Time to Live (TTL) runs out. `traceroute` relies on it.
- **Fragmentation Needed**, when a packet is too big for the next link's Maximum Transmission Unit (MTU). Path MTU Discovery (PMTUD) relies on it.

Every ICMP error needs an IPv4 source address. But `r2:eth1` and `r3:eth1` have no IPv4 addresses. So the router has to take that source from some other IPv4 address it owns. The task's traceroute shows which one.

### Why build a core this way

Operators remove every transit IPv4 `/31` from core interfaces and manage a single IPv6 underlay. Edge customers still get native, unencapsulated IPv4 forwarding. That avoids both the header overhead of IP-in-IP tunnels and the state of Network Address Translation (NAT).

It works only because every core router still has an IPv4 forwarding table alongside IPv6 ND. Carrying IPv6 over an IPv4-only core needs Multiprotocol Label Switching (MPLS) labels or tunneling instead.

<!-- only: srl -->
In the task you'll verify both halves: `r2`'s FIB and `r1`'s `route-table ipv4-unicast` for `192.168.2.0/24`, then `h1`'s IPv4 `traceroute`.
<!-- /only -->
<!-- only: frr -->
In the task you'll verify both halves: `show ip route 192.168.2.0/24` on `r2` and on `r1`, then `h1`'s IPv4 `traceroute`.

Before Task 1, that traceroute stops at the first hop: `1  192.168.1.1  0.982 ms !N`. The `!N` means `r1` itself answered with ICMP Destination Unreachable, network unreachable. It has no route for `192.168.2.0/24` yet, because `r3` hasn't announced it to anyone over IPv4.
<!-- /only -->

## Native IPv4 across an IPv6-only core

**Why.** `h1`'s IPv4 packets stop at the core: `r2` and `r3` don't exchange IPv4 routes yet. Enabling RFC 8950 on `r2–r3` and originating `192.168.2.0/24` on `r3` completes the end-to-end IPv4 path, with zero IPv4 transit subnets and zero tunnels.

**What to watch.** Two things make the data plane concrete: `r2`'s Linux FIB (`via inet6 fe80::...`), and how a router with no IPv4 interface address answers `h1`'s IPv4 `traceroute`.

Here is the whole path once Task 1 is in place, for one ping:

```show
title: Native IPv4 packets crossing an IPv6-only transit core (r1–r2–r3)
text: After Task 1, IPv4 packets from h1 to h2 traverse r1, r2, and r3 using IPv6 next hops resolved via IPv6 Neighbor Discovery.
simulate:
  - caption: h1 sends an IPv4 echo request with destination address 192.168.2.10. r1's route for 192.168.2.0/24 points at an IPv6 next hop on r2, so r1 finds r2's MAC address with IPv6 Neighbor Discovery and sends a plain IPv4 frame. r2 and r3 do the same, hop by hop, until h2 gets it.
    send:
      - {path: [h1, r1, r2, r3, h2], label: "IPv4 echo (via IPv6 NHs)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, EtherType: 0x0800 (IPv4)}, tag: [Destination IP, EtherType]}
  - caption: h2's reply with destination address 192.168.1.10 comes back the same way, using the routes r3 and r2 learned for 192.168.1.0/24. No tunnel and no IPv4 transit subnet is involved.
    send:
      - {path: [h2, r3, r2, r1, h1], label: "IPv4 reply", color: "#c2255c", pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, EtherType: 0x0800 (IPv4)}, tag: [Destination IP, EtherType]}
```

**Predict:** When `h1` runs `traceroute -n -q1 -w1 192.168.2.10`, `r2:eth1` and `r3:eth1` have **no IPv4 addresses**. What IPv4 source addresses will `r2` and `r3` use when they reply with ICMP Time Exceeded?

**Task 1.** Enable `capability extended-nexthop` and `ipv4 unicast` on `r2–r3`, and originate `192.168.2.0/24` on `r3`:

```on:r2
configure terminal
router bgp 65002
 neighbor 2001:db8:0:2::1 capability extended-nexthop
 address-family ipv4 unicast
  neighbor 2001:db8:0:2::1 activate
  neighbor 2001:db8:0:2::1 route-map ALL in
  neighbor 2001:db8:0:2::1 route-map ALL out
 exit-address-family
exit
end
```

<!-- only: srl -->
```vendors
junos:
  cmd: set protocols bgp group ebgp family inet unicast extended-nexthop
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/autogen-protocols-bgp-group-family-inet-unicast-extended-nexthop.html
sros:
  cmd: |
    /configure router "Base" bgp group "ebgp" extended-nh-encoding ipv4 true
    /configure router "Base" bgp group "ebgp" advertise-ipv6-next-hops ipv4 true
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1225-ipv4-nlri-ipv6-nh-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
junos:
  cmd: |
    # IPv4 unicast over the IPv6 session, with IPv6 next hops (RFC 8950)
    set protocols bgp group ebgp family inet unicast extended-nexthop
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/autogen-protocols-bgp-group-family-inet-unicast-extended-nexthop.html
```
<!-- /only -->

```on:r3
configure terminal
router bgp 65003
 neighbor 2001:db8:0:2:: capability extended-nexthop
 address-family ipv4 unicast
  network 192.168.2.0/24
  neighbor 2001:db8:0:2:: activate
  neighbor 2001:db8:0:2:: route-map ALL in
  neighbor 2001:db8:0:2:: route-map ALL out
 exit-address-family
exit
end
```

Inspect the IPv4 routes with IPv6 next hops on `r2` and `r1`, then run **IPv4 traceroute h1 → h2 (RFC 8950)** from **Tests** (or ping and traceroute from `h1`):

```on:r2
show bgp ipv4 unicast
show ip route 192.168.2.0/24
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.2.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-detail.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 192.168.2.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show ip route 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-multi-load-0.html
junos:
  cmd: show route 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: show router route-table 192.168.2.0/24
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

```sh on:r1
ip route show 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

<!-- only: srl -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   2001:db8:0:1::                         0 65001 i
 *>  192.168.2.0/24   fe80::a8c1:abff:fe8b:96a
                                             0             0 65003 i
...
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * fe80::a8c1:abff:fe8b:96a, via eth2, weight 1
```
<!-- /only -->
<!-- only: frr -->
`r1`'s IPv4 route points at an IPv6 address, and the kernel shows how Linux stores it, with `via inet6`:
<!-- /only -->

<!-- only: srl -->
(Header lines cut. The link-local address is built from `r3`'s MAC, so yours differs.) Two IPv4 prefixes, two IPv6 next hops: `r1`'s global `2001:db8:0:1::` and `r3`'s link-local.
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * fe80::a8c1:abff:fe1e:1576, via eth1, weight 1

192.168.2.0/24 nhid 23 via inet6 fe80::a8c1:abff:fe1e:1576 dev eth1 proto bgp metric 20
```
<!-- /only -->

<!-- only: srl -->
- `show bgp ipv4 unicast 192.168.2.0/24` shows that `r3` sent both kinds: `2001:db8:0:2::1 from 2001:db8:0:2::1`, and on the next line `(fe80::a8c1:abff:fe8b:96a) (used)`. FRR prefers the link-local one when the peer is on the same link.
- `show bgp neighbors 2001:db8:0:2::1` confirms the negotiation with `Extended nexthop: advertised and received`.
<!-- /only -->
<!-- only: frr -->
`r2`'s route looks the same one hop on (`* fe80::..., via eth2`, toward `r3`). Your link-local addresses will differ, since they come from random MAC addresses. `show bgp ipv4 unicast 192.168.2.0/24` on `r1` shows where the link-local comes from:
<!-- /only -->

<!-- only: srl -->
Here is the Linux FIB, as the check reads it:
<!-- /only -->
<!-- only: frr -->
```text
  65002 65003
    2001:db8:0:1::1 from 2001:db8:0:1::1 (10.255.0.2)
    (fe80::a8c1:abff:fe1e:1576) (used)
      Origin IGP, valid, external, best (First path received)
```
<!-- /only -->

<!-- only: srl -->
```bash on:r2
ip route show 192.168.2.0/24
ip nexthop show
```
<!-- /only -->
<!-- only: frr -->
`r2` sent two IPv6 next hops in one `UPDATE`, its global `2001:db8:0:1::1` and its link-local, as RFC 2545 §3 allows when the peer shares the link. FRR uses the link-local one, marked `(used)`. `r2`'s entry from `r3` reads the same way, with `2001:db8:0:2::1` and `r3`'s link-local. `show bgp neighbors 2001:db8:0:1::1` on `r1` confirms what made it possible: `Extended nexthop: advertised and received`.
<!-- /only -->

<!-- only: srl -->
```text
192.168.2.0/24 nhid 21 via inet6 fe80::a8c1:abff:fe8b:96a dev eth2 proto bgp metric 20
id 21 via fe80::a8c1:abff:fe8b:96a dev eth2 scope link proto zebra
id 23 via 2001:db8:0:1:: dev eth1 scope link proto zebra
```

The route points at kernel next-hop object `21`, whose gateway is an IPv6 address. `r1`'s side resolves the same prefix over the IPv6 link:

```text
| 192.168.2.0/24 | 0 | bgp | bgp_mgr | True | default | 0 | 170 | 2001:db8:0:1::/127 (indirect/local) | ethernet-1/1.0 |
```

Then `h1`'s IPv4 traceroute:
<!-- /only -->
<!-- only: frr -->
Now `h1`'s IPv4 traceroute:
<!-- /only -->

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  2.021 ms
 2  10.255.0.2  0.415 ms
 3  10.255.0.3  0.438 ms
 4  192.168.2.10  0.544 ms
```

Step through that traceroute, probe by probe:

```show
title: Traceroute across routers with no IPv4 on their links
text: Simulated. h1 traces 192.168.2.10 after Task 1.
simulate:
  - caption: r3 announces 192.168.2.0/24 to r2 with an IPv6 link-local next hop, and r2 passes it to r1 with 2001:db8:0:1::1. No link between the routers has an IPv4 address.
    send:
      - {from: r3, to: r2, label: "192.168.2.0/24 NH fe80::", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "192.168.2.0/24 NH v6", color: "#2b8a3e", at: 0.7}
  - caption: h1's first probes with TTL 2 expire at r2. r2 must source the ICMP Time Exceeded from an IPv4 address it owns, so it uses its loopback, 10.255.0.2.
    send:
      - {path: [h1, r1, r2], label: "probe TTL 2", color: "#e8590c"}
      - {path: [r2, r1, h1], label: "Time Exceeded src .0.2", color: "#c92a2a", at: 1.6}
  - caption: The TTL 3 probe expires at r3, which answers from its loopback 10.255.0.3.
    send:
      - {path: [h1, r1, r2, r3], label: "probe TTL 3", color: "#e8590c"}
      - {path: [r3, r2, r1, h1], label: "Time Exceeded src .0.3", color: "#c92a2a", at: 2.2}
  - caption: The TTL 4 probe reaches h2. Every frame on the way was plain IPv4, sent to MAC addresses found with IPv6 Neighbor Discovery.
    send: [{path: [h1, r1, r2, r3, h2], label: "probe TTL 4", color: "#e8590c"}]
```

<!-- only: srl -->
The same trace next to r2's forwarding table, in the routers' own words:

```show
title: "Who answers the trace, and r2's IPv6 next hop"
text: h1's traceroute and r2's Linux FIB after Task 1.
simplifies: The outputs as printed in this lab; r2's third next-hop object and the route table on r1 are cut.
scene:
  - {type: terminal, id: h1, host: "h1", prompt: "$", from: "bgp-ipv6-mpbgp-ipv4-over-ipv6-core, traceroute after Task 1 (this README)"}
  - {type: terminal, id: r2, host: "r2 (FRR 10.4, Linux shell)", prompt: "#", from: "bgp-ipv6-mpbgp-ipv4-over-ipv6-core, r2's FIB after Task 1 (this README)"}
simulate:
  - caption: "Hop 1 is r1's LAN address. Hops 2 and 3 answer from their loopbacks, 10.255.0.2 and 10.255.0.3: the links between the routers have no IPv4 address to answer from."
    run:
      h1:
        cmd: traceroute -n -q1 -w1 192.168.2.10
        out: |
          traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
           1  192.168.1.1  2.021 ms
           2  10.255.0.2  0.415 ms
           3  10.255.0.3  0.438 ms
           4  192.168.2.10  0.544 ms
        hl: {"10.255.0.2": warn, "10.255.0.3": warn}
  - caption: "On r2 the IPv4 route for h2's LAN points at an IPv6 gateway: r3's link-local address on eth2 (via inet6). The kernel keeps it as next-hop object 21."
    run:
      r2:
        cmd: ip route show 192.168.2.0/24
        out: |
          192.168.2.0/24 nhid 21 via inet6 fe80::a8c1:abff:fe8b:96a dev eth2 proto bgp metric 20
        hl: {"via inet6 fe80::a8c1:abff:fe8b:96a": ok}
  - caption: "Object 21 is a plain IPv6 neighbor. r2 finds r3's MAC with IPv6 Neighbor Discovery and sends the IPv4 packet to it."
    run:
      r2:
        cmd: ip nexthop show
        out: |
          id 21 via fe80::a8c1:abff:fe8b:96a dev eth2 scope link proto zebra
        hl: {"id 21": ok}
```

```show
title: IPv4 echoes on the IPv6-only r2–r3 link
text: Live. Ping h2 from h1 with this card active. The frames are plain IPv4 (EtherType 0x0800) on a link with no IPv4 addresses.
live:
  link: r2:eth2
  filter: icmp
  label: IPv4 ICMP
  color: "#e8590c"
```

**What if `r1` loses `ipv4 unnumbered`?** You set it in the previous lab. We deleted it on `r1` (`delete / interface ethernet-1/1 subinterface 0 ipv4 unnumbered`, then `commit now`) and pinged again:

- The ping failed: `3 packets transmitted, 0 received, 100% packet loss`, although `r1` still had its route for `192.168.2.0/24`.
- A capture on `r2:eth1` (filter `icmp`) at the same time showed all three echo requests going toward `r3`, and all three replies coming back toward `r1`.

So `r1` still forwarded IPv4 out of the unaddressed subinterface, but dropped the IPv4 replies arriving on it. Putting the two `unnumbered` lines back restored the ping. If you try it, restore them the same way.

<!-- /only -->
### What happened

<!-- only: srl -->
`r3` advertised `192.168.2.0/24` to `r2` with its RFC 2545 IPv6 link-local next hop (`fe80::...`). FRR programmed a Linux `via inet6` route (`192.168.2.0/24 via inet6 fe80::... dev eth2`). `r2` re-advertised `192.168.2.0/24` to `r1` with `2001:db8:0:1::1`, and SR Linux installed it over IPv6 link `2001:db8:0:1::/127`.
<!-- /only -->
<!-- only: frr -->
`r3` advertised `192.168.2.0/24` to `r2` with its global and link-local IPv6 next hops (RFC 2545). FRR programmed a Linux `via inet6` route (`192.168.2.0/24 via inet6 fe80::... dev eth2`). `r2` re-advertised `192.168.2.0/24` to `r1` with `2001:db8:0:1::1` plus its own link-local address. `r1` installed it the same way over `eth1`.
<!-- /only -->

<!-- only: srl -->
When `h1` ran `traceroute`, `r2` and `r3` had no IPv4 addresses on their transit links. So Linux sourced the ICMP Time Exceeded replies from their `/32` IPv4 loopbacks (`10.255.0.2` and `10.255.0.3`). Giving every core router a `/32` loopback makes that source predictable, for traceroute and for PMTUD alike. On the wire, every data packet is plain Ethernet (`0x0800`) + IPv4 — zero tunnel overhead.
<!-- /only -->
<!-- only: frr -->
When `h1` ran `traceroute`, `r2` and `r3` had no IPv4 addresses on their transit links. So Linux sourced the ICMP Time Exceeded replies from their `/32` IPv4 loopbacks (`10.255.0.2` and `10.255.0.3`). Giving every core router a `/32` loopback makes that source predictable, for traceroute and for PMTUD alike. On the wire, every data packet is plain Ethernet (`0x0800`) + IPv4, with zero tunnel overhead. `tcpdump -e` on `r2`'s `eth1` during one ping from `h1` showed exactly two frames:
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: Linux vs SR Linux IPv4 ingress on IPv6-only interfaces</summary>
<!-- /only -->
<!-- only: frr -->
```text
aa:c1:ab:97:58:52 > aa:c1:ab:1e:15:76, ethertype IPv4 (0x0800), length 98: 192.168.1.10 > 192.168.2.10: ICMP echo request
aa:c1:ab:1e:15:76 > aa:c1:ab:97:58:52, ethertype IPv4 (0x0800), length 98: 192.168.2.10 > 192.168.1.10: ICMP echo reply
```
<!-- /only -->

<!-- only: srl -->
Linux/FRR forwards IPv4 packets arriving on IPv6-only interfaces automatically once `net.ipv4.ip_forward=1` is enabled. SR Linux 25.10 drops incoming IPv4 packets on an unaddressed IPv6-only subinterface unless `ipv4 unnumbered` is enabled (borrowing `system0.0`; you configured it in the previous lab).
<!-- /only -->
<!-- only: frr -->
98 bytes is 14 of Ethernet, 20 of IPv4, 8 of ICMP and 56 of ping data: not one byte of IPv6.

**What if `r2` had no IPv4 loopback?** We removed it for a moment (`ip addr del 10.255.0.2/32 dev lo` on `r2`) and traced again. Hop 2 became `172.20.20.11`. That is `r2`'s address on `eth0`, the lab's management network, and the only IPv4 address it had left.

The trace still completed, but it showed an address that has nothing to do with the data path. In a real network, such an address might not be routable back to the sender at all. Then the Time Exceeded and Fragmentation Needed messages that traceroute and PMTUD depend on could be lost. With the loopback back, hop 2 read `10.255.0.2` again.

```show
title: The core link, live
text: Live. Keep this card active and ping h2 from h1 (or run the Tests traceroute); the IPv4 packets cross r2's eth1, an interface with no IPv4 address.
live:
  link: r2:eth1
  filter: icmp
  label: IPv4 ICMP
  color: "#e8590c"
```

<details class="deeper"><summary>Going deeper: IPv4 ingress on IPv6-only interfaces</summary>

Linux/FRR forwards IPv4 packets arriving on IPv6-only interfaces automatically once `net.ipv4.ip_forward=1` is enabled. Forwarding is a per-router setting, and the kernel doesn't require an IPv4 address on the incoming interface. Not every router agrees. In the Nokia SR Linux version of this lab (SR Linux 25.10), incoming IPv4 was dropped on a subinterface with no IPv4 configuration until `ipv4 unnumbered` (borrowing the loopback's address) was set. That is what that lab observed; check your vendor's documentation for other routers. If an RFC 8950 core shows routes but drops traffic, check that first.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: an IPv4 route through an IPv6 gateway in the Linux kernel</summary>

A normal IPv4 route names an IPv4 gateway, and Address Resolution Protocol (ARP) turns it into a MAC address. Since Linux 5.2, an IPv4 route can instead name an IPv6 gateway (Kernel Newbies, Linux 5.2 changes). `ip route` prints it as `via inet6 fe80::... dev eth2`. Forwarding then works like this for `192.168.2.10`:

1. Longest-prefix match in the IPv4 table finds `192.168.2.0/24 via inet6 fe80::… dev eth2`.
2. The kernel looks up `fe80::…` in the IPv6 neighbor table (Neighbor Discovery), not the ARP table, and gets `r3`'s MAC address.
3. It decrements the IPv4 TTL, recomputes the IPv4 header checksum, and sends an Ethernet frame with EtherType `0x0800`. Nothing on the wire mentions IPv6.

<!-- only: srl -->
So `ip -6 neigh show dev eth2` on `r2` lists `r3`'s link-local address with its MAC. `ip -4 neigh` holds a surprise: `169.254.0.1 dev eth2 lladdr aa:c1:ab:8b:09:6a PERMANENT proto zebra`, `r3`'s MAC under a made-up IPv4 address. FRR's zebra, the daemon that writes routes to the kernel, adds that entry for a BGP peer's link-local address (`if_nbr_ipv6ll_to_ipv4ll_neigh_update` in `zebra/interface.c`).
<!-- /only -->
<!-- only: frr -->
So `ip -6 neigh` on `r2` shows `r3`'s link-local entry with its MAC. `ip -4 neigh` holds a surprise: `169.254.0.1 dev eth2 lladdr aa:c1:ab:ad:48:70 PERMANENT proto zebra`, `r3`'s MAC under a made-up IPv4 address, and the same for `r1` on `eth1`. FRR's zebra, the daemon that writes routes to the kernel, adds that entry for a BGP peer's link-local address (`if_nbr_ipv6ll_to_ipv4ll_neigh_update` in `zebra/interface.c`).
<!-- /only -->

<!-- only: srl -->
It is the gateway zebra writes when it installs an RFC 5549-style route as a plain route without a kernel next-hop object (`zebra/rt_netlink.c`, "used for all 5549 additions to the kernel"). Here the routes use next-hop objects with a real IPv6 gateway, so the entry sits unused. Nobody sent ARP for it: `proto zebra` means zebra wrote it.
<!-- /only -->
<!-- only: frr -->
It is the gateway zebra writes when it installs an RFC 5549-style route as a plain route without a kernel next-hop object (`zebra/rt_netlink.c`, "used for all 5549 additions to the kernel"). Here the routes use next-hop objects with a real IPv6 gateway (`ip nexthop` on `r1`: `id 23 via fe80::a8c1:abff:fe1e:1576 dev eth1`), so the entry sits unused. Nobody sent ARP for it: `proto zebra` means zebra wrote it.
<!-- /only -->

<!-- only: srl -->
**ICMP errors.** By default Linux sends an ICMP error from the primary address of the exiting interface; the sysctl `net.ipv4.icmp_errors_use_inbound_ifaddr` switches that to the receiving interface (Linux ip-sysctl documentation). On an IPv6-only core link neither has an IPv4 address, and the lab's traceroute shows the routers' loopback addresses instead.
<!-- /only -->
<!-- only: frr -->
**ICMP errors.** By default, Linux sends an ICMP error from the primary address of the exiting interface. The sysctl `net.ipv4.icmp_errors_use_inbound_ifaddr`, `0` on these routers, switches that to the receiving interface (Linux ip-sysctl documentation). On an IPv6-only core link neither has an IPv4 address, and the lab's traceroute shows the routers' loopback addresses instead, or, with the loopback removed, the management address.
<!-- /only -->

**MTU.** RFC 8950 adds no headers, so the IPv4 MTU across the core is the plain link MTU. Tunneling IPv4 inside IPv6 would instead add at least the 40-byte IPv6 header (RFC 8200 §3) to every packet.

</details>

```quiz
question: "In `h1`'s traceroute, hop 2 shows `10.255.0.2`. Why that address?"
choices:
  - text: "It's `r2`'s address on the `r1–r2` link"
    why: "That link has only IPv6 addresses. `r2` has no IPv4 address there at all."
  - text: "`r2` has no IPv4 address on its links, so it sources ICMP Time Exceeded from its IPv4 loopback"
    correct: true
    why: "An IPv4 ICMP error needs an IPv4 source. Linux borrows one the router owns, the loopback."
  - text: "It's the BGP next hop for `192.168.2.0/24`"
    why: "The next hops are IPv6 addresses. The traceroute shows where each probe expired, not a next hop."
```

```quiz
question: "How much tunnel overhead does an IPv4 packet carry across this IPv6-only core?"
choices:
  - text: "None: each hop sends a plain Ethernet plus IPv4 frame"
    correct: true
    why: "RFC 8950 changes only how the next hop is named and resolved; the packet itself is never encapsulated."
  - text: "40 bytes, for an IPv6 header"
    why: "That would be IPv4-in-IPv6 tunneling, which this design avoids."
  - text: "It depends on the number of hops"
    why: "Nothing is added at any hop, so the number of hops doesn't matter."
```

## Summary

- With RFC 8950 on every core link, IPv4 crosses a core that has no IPv4 subnets on its links and no tunnels.
- Each router looks up the IPv4 destination, finds an IPv6 next hop, resolves its MAC address with Neighbor Discovery and sends a plain IPv4 frame.
<!-- only: srl -->
- Linux accepts IPv4 on an interface with no IPv4 address once forwarding is on. SR Linux needs unnumbered mode, and without it the replies were dropped at r1.
<!-- /only -->
<!-- only: frr -->
- Linux accepts IPv4 on an interface with no IPv4 address once forwarding is on. Not every router does.
<!-- /only -->
- An ICMP error for an IPv4 packet needs an IPv4 source address. A router with none on its links answers from another address it owns, so a loopback on every core router keeps that source predictable.
- A native core adds no header but must hold the IPv4 routes in every router. A tunneled core keeps them out and pays with an extra header on every packet.
- You completed the path on r2 and r3. h1 reached h2 over IPv4, and hops 2 and 3 of the traceroute answered from the routers' loopbacks.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| IPv4-over-IPv6-only core | A core with no IPv4 link subnets that still forwards IPv4 packets | Concepts for this lab |
| Native forwarding | Every router on the path reads the packet's own header; no tunnel | Why build a core this way |
| Tunneled core | The edge wraps each IPv4 packet, so interior routers need no IPv4 routes | Why build a core this way |
| Time Exceeded | The ICMP error sent when a packet's TTL runs out; traceroute relies on it | Who answers with an ICMP error? |
<!-- only: srl -->
| Fragmentation Needed | The ICMP error sent when a packet is too big for the next link | Who answers with an ICMP error? |
<!-- /only -->
<!-- only: frr -->
| Fragmentation Needed | The ICMP error sent when a packet marked Don't Fragment is too big for the next link | Who answers with an ICMP error? |
<!-- /only -->
| Path MTU Discovery (PMTUD) | Learning the largest packet a path can carry from Fragmentation Needed errors | Who answers with an ICMP error? |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-ipv6-mpbgp-ipv4-over-ipv6-core
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-ipv6-mpbgp-ipv4-over-ipv6-core-frr
```
<!-- /only -->

## Security lens

- The risk: when core routers have no IPv4 transit addresses, operators sometimes leave IPv4 Access Control Lists (ACLs) off the IPv6-only core links. But unencapsulated IPv4 packets still cross those links.
<!-- only: srl -->
- Notice it: inspect IPv4 routes resolving over IPv6 next hops with `ip route show 192.168.2.0/24` on `r2` and `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` on `r1`.
<!-- /only -->
<!-- only: frr -->
- Notice it: inspect IPv4 routes resolving over IPv6 next hops with `ip route show 192.168.2.0/24` on `r2` and `show ip route 192.168.2.0/24` on `r1`.
<!-- /only -->
- Stop it: apply IPv4 ingress filters and reverse-path checks on RFC 8950 links, just as on dual-stack links. Keep a dedicated IPv4 loopback for ICMP error sourcing.

## Further consideration

<!-- only: srl -->
1. What would happen to `h1`'s IPv4 `traceroute`, and to MTU feedback via PMTUD, if `r2` did **not** even have an IPv4 loopback `10.255.0.2/32`?
<!-- /only -->
<!-- only: frr -->
1. Without its loopback, `r2` answered traceroute from its management address. Suppose a production core router had no IPv4 address at all. What would `h1`'s traceroute show for that hop, and what would happen to a large packet that needed PMTUD feedback from it?
<!-- /only -->
2. RFC 8950 carries IPv4 over an IPv6-only core without encapsulation. Why does the reverse, carrying **IPv6** over an **IPv4-only** core, require MPLS labels (IPv6 Provider Edge (6PE), RFC 4798) or tunneling instead?

## Reference

- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop; §4 the Extended Next Hop Encoding capability (code 5), §6.1 the IPv4-over-IPv6-core example
- [RFC 4925](https://www.rfc-editor.org/rfc/rfc4925.html): Softwire Problem Statement, July 2007 (Introduction)
- [RFC 5565 §1](https://www.rfc-editor.org/rfc/rfc5565.html#section-1): Softwire Mesh Framework, June 2009; native and tunneled forwarding, and an IPv6-only interior that must tunnel IPv4 (Introduction)
- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545.html#section-3): Global + Link-Local IPv6 next-hop encoding
<!-- only: srl -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop`
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `ipv4 unnumbered`
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop` and IPv6 next hops
<!-- /only -->
- [Linux ip-sysctl: icmp_errors_use_inbound_ifaddr](https://docs.kernel.org/networking/ip-sysctl.html): ICMP error source selection
- [Kernel Newbies: Linux 5.2](https://kernelnewbies.org/Linux_5.2): IPv6 gateway with IPv4 routes
- [RFC 8200 §3](https://www.rfc-editor.org/rfc/rfc8200.html#section-3): IPv6 header format (40 bytes)
- [FRR 10.4 source, zebra/interface.c and zebra/rt_netlink.c](https://github.com/FRRouting/frr/tree/stable/10.4/zebra): the 169.254.0.1 neighbor entry and the RFC 5549 gateway
<!-- only: srl -->
- Live output from this lab (SR Linux 25.10, FRR 10.4, Linux 6.8): r2's BGP table and FIB with a global and a link-local next hop, `ip nexthop show`, `Extended nexthop: advertised and received`, r1's route table, the traceroute, `ip -4 neigh` on r2, and the `ipv4 unnumbered` removal test with its capture
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (FRR 10.4.1, Linux 6.8): the `!N` before Task 1, both next hops with `(used)`, the neighbor tables, the two-frame capture, and the traceroute without `r2`'s loopback
<!-- /only -->
