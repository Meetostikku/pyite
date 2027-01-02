# Putting it together: a multi-protocol incident

## Introduction

**What this lab is.** This final lab puts four things into one incident:

- an Interior Gateway Protocol (IGP) underlay;
- Internal and External Border Gateway Protocol (iBGP and eBGP) routing;
- a Generic Routing Encapsulation (GRE) overlay;
- a core with a small Maximum Transmission Unit (MTU).

Nothing is given away.

**A quick recap.** The module's first lesson, `tshoot-primer`, tells where the troubleshooting
method comes from and sets out its loop: define the problem, gather evidence, test a hypothesis you
could prove wrong, change one thing, and verify against the original complaint. The readings and
labs since then applied it to one kind of fault at a time. Here nothing is split up for you: one
incident, a whole network, and the same loop, run as many times as it takes.

**Where this lab fits.** It is the last lab of the troubleshooting module, after `tshoot-method`,
`tshoot-mtu-blackholes` and `tshoot-asymmetry-ecmp`. It draws on the protocol modules too: each
module's own troubleshooting lab, such as `ospf-troubleshooting` and `bgp-troubleshooting`, practices
the same loop one protocol at a time.

## Before you start

Finish these labs first, along with their reading lessons:

- `tshoot-method`: the troubleshooting loop, and captures on both sides of a device.
- `tshoot-mtu-blackholes`: packet sizes, tunnels, and measuring what a path can carry.
- `tshoot-asymmetry-ecmp`: networks with parallel paths, and checking each direction separately.

## Scenario

After a core maintenance window, headquarters (`site1`) lost connectivity to two places: the
external partner service (`ext`, in Autonomous System (AS) `65002`) and the data center (`site2`).

Every router runs FRRouting (FRR). The enterprise backbone (`AS 65001`) runs Open Shortest Path First (OSPF) area 0. It spans two edge
routers (`pe1` and `pe2`) and two core routers (`p1` and `p2`). `p1` and `p2` also act as iBGP
Route Reflectors (RRs) for `pe1` and `pe2`. `pe2` peers over eBGP with `isp` (`AS 65002`).
Site-to-site traffic from `site1` to `site2` rides a GRE overlay tunnel (`gre1`) between the
loopbacks of `pe1` and `pe2`.

The core links `p1`–`pe2` and `p2`–`pe2` have a **fixed 1420-byte MTU** that you cannot raise.
Everything else in `AS 65001` is yours to inspect and repair. Work from the bottom of the protocol
stack upward. You are done when `site1` reaches `ext` over Hypertext Transfer Protocol (HTTP), and
reaches `site2` with ping and with bulk Transmission Control Protocol (TCP) transfers.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `site1` | Headquarters host | — | eth1 `192.168.1.10/24` (gw `192.168.1.1`) |
| `pe1` | AS 65001 edge (FRR) | `10.255.0.1/32` | eth1 `192.168.1.1/24`; eth2 `10.0.1.0/31` → p1; eth3 `10.0.2.0/31` → p2; gre1 `10.0.10.0/31` → pe2 |
| `p1` | AS 65001 core / RR (FRR) | `10.255.0.2/32` | eth1 `10.0.1.1/31` → pe1; eth2 `10.0.3.0/31` → pe2 (**MTU 1420**) |
| `p2` | AS 65001 core / RR (FRR) | `10.255.0.3/32` | eth1 `10.0.2.1/31` → pe1; eth2 `10.0.4.0/31` → pe2 (**MTU 1420**) |
| `pe2` | AS 65001 border (FRR) | `10.255.0.4/32` | eth1 `10.0.3.1/31` → p1 (**MTU 1420**); eth2 `10.0.4.1/31` → p2 (**MTU 1420**); eth3 `192.168.2.1/24` → site2; eth4 `10.0.5.0/31` → isp; gre1 `10.0.10.1/31` → pe1 |
| `isp` | AS 65002 upstream (FRR) | `10.255.0.5/32` | eth1 `10.0.5.1/31` → pe2; eth2 `192.168.4.1/24` → ext |
| `site2` | Data center host | — | eth1 `192.168.2.10/24` (gw `192.168.2.1`) |
| `ext` | External partner server | — | eth1 `192.168.4.10/24` (gw `192.168.4.1`) |

## Concepts for this lab

### Layered protocol dependencies

In a multi-protocol network, higher layers cannot work while a lower layer is broken. Debugging BGP
or a GRE tunnel before the IGP underlay carries the loopbacks wastes time on knock-on symptoms. So
triage a multi-protocol outage in dependency order, and confirm each layer before you move up:

```mermaid
flowchart TD
  U["1. IGP Underlay (OSPF)<br/>Loopback reachability & ECMP"] --> B["2. BGP Control Plane<br/>iBGP RRs, eBGP & route installation"]
  B --> O["3. Overlay Tunnel (GRE)<br/>Encapsulation & end-to-end reachability"]
  O --> D["4. Data Plane & MTU<br/>PMTUD & bulk TCP transfers"]
```

1. **IGP underlay (OSPF, Request for Comments (RFC) 2328):** carries the router loopbacks
   (`10.255.0.1/32` through `10.255.0.4/32`). It also builds Equal-Cost Multi-Path (ECMP) routes
   across `p1` and `p2`. Two OSPF routers form a `Full` adjacency only when both ends of a link
   send and receive Hellos, so neither end may be passive. A Hello is accepted only if several
   things agree:
   - authentication and area ID (RFC 2328 §8.2);
   - Hello and Dead intervals, the subnet mask (except on point-to-point links) and the stub flag
     (§10.5).

   Interface MTU is compared later, in the Database Description exchange (§10.6). Network type isn't
   checked, but a mismatch still breaks the adjacency or the routes it produces.
2. **BGP control plane (RFC 4271, RFC 4456):** `pe1` and `pe2` peer over iBGP with the route
   reflectors `p1` and `p2`, using their loopbacks. `pe2` also peers over eBGP with `isp`. A
   BGP-learned prefix enters a router's Routing Information Base (RIB) and Forwarding Information
   Base (FIB) only if every one of these holds:
   - the route's `NEXT_HOP` attribute is **recursively reachable**: a lookup in the local routing
     table finds a route to it (RFC 4271 §9.1.2.1). If it is not, the route stays in the BGP table
     marked `inaccessible` and is never selected as best (`*>`);
   - the `AS_PATH` holds no loop: a router discards a route whose path already contains its own AS;
   - the session is `Established`;
   - a route learned over iBGP reaches other iBGP peers only if a route reflector reflects it
     (RFC 4456). A reflector passes on only the route it selected as best;
   - policy accepts the prefix. Under RFC 8212, an eBGP session with no policy accepts nothing.
3. **GRE overlay (RFC 2784):** wraps inner Internet Protocol version 4 (IPv4) packets inside outer
   IPv4 + GRE headers (IP protocol `47`). Standard GRE adds 24 bytes. GRE has no built-in keepalive
   handshake, so a Linux GRE interface reports `UP` even when traffic is lost. The cause could be a
   missing underlay route, a packet filter blocking protocol `47`, a missing inner route, or tunnel
   parameters that don't match.
4. **Data plane and Path MTU Discovery (PMTUD, RFC 1191):** small Internet Control Message
   Protocol (ICMP) pings may cross the overlay, while bulk TCP transfers send full-sized segments
   with the Don't Fragment (DF) bit set. Encapsulation overhead makes the room for the inner packet
   smaller than the smallest underlay MTU on the path. Senders then rely on ICMP Type 3 Code 4
   (Fragmentation Needed) reaching them, unless the path MTU or the TCP Maximum Segment Size (MSS)
   is already sized to fit.

### Why each layer was built this way

Each layer answers a different problem, and each answer has a cost:

- **OSPF** was written by a working group of the Internet Engineering Task Force to react quickly
  when the topology changes while sending little routing traffic. Every router in an area holds the
  same map and works out its own routes from it
  ([RFC 2328 §1 and §1.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-1)). The cost, by the
  lesson's own reasoning, is the work of computing routes from the whole map and keeping every copy
  of it in step.

- **BGP route reflection** answers a scaling problem. Without it, every iBGP router in an AS needs a
  session with every other one, and the number of sessions grows with the square of the number of
  routers ([RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456.html#section-1)). The cost is that a
  client sees only the routes its reflector chose, because a reflector selects the best path and then
  reflects only that ([RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6)).

- **GRE** replaced a growing set of one-off ways to carry one protocol inside another with a single
  general one. Its authors accepted that it may fit a particular pair less well than a method made
  for it ([RFC 2784 §1](https://www.rfc-editor.org/rfc/rfc2784.html#section-1)). The other cost, by
  the lesson's own reasoning, is the extra header on every packet.

- **PMTUD** ended a wasteful habit. Hosts used to send packets of at most 576 bytes to distant
  networks, often far smaller than the path allowed. The new method needed only one change in
  routers: reporting the MTU of the link that was too small
  ([RFC 1191 §1 and §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)). The cost, by the
  lesson's own reasoning, is a few lost packets whenever the sender has to learn a smaller size.

### Key diagnostic commands across the stack

Know what each tool tells you at every layer, on FRR and on Linux.

- **Underlay:** `show ip ospf neighbor` (State `Full/-` means converged). `show ip ospf interface
  [<name>]` shows area, network type, state, cost, MTU and neighbor counts per interface. `show ip
  route <prefix>` shows whether several `*` ECMP next hops are installed in the kernel FIB.
- **BGP:** `show bgp ipv4 unicast summary` (a number in `State/PfxRcd` means `Established`). `show
  bgp ipv4 unicast <prefix>` shows the `AS_PATH`, the `NEXT_HOP`, and whether the prefix is marked
  `valid`/`best` or `inaccessible`.
- **Overlay:** `ip tunnel show` lists the tunnel mode, local and remote endpoints, and Time to Live
  (TTL). `ip link show` shows interface state and MTU. `tcpdump -lni <iface> "proto 47"` captures
  GRE packets on the underlay.
- **MTU and data plane:** `ip route flush cache && ping -M do -s <size> -c3 -W1 <dst>` probes the
  Path MTU with DF set. `ip route get <dst>` shows any cached PMTU. `nft list ruleset` shows the
  active firewall tables, hooks and counters. `tcpdump -lni <iface> "icmp"` shows the ICMP errors.

<details class="deeper"><summary>Going deeper: what a GRE interface can and can't tell you</summary>

A GRE header is only 4 bytes: a flags field saying whether optional checksum, key and sequence
fields follow, a version (always 0), and the protocol type of the inner packet, `0x0800` for IPv4
(RFC 2784 §2, with the key and sequence fields from RFC 2890). Nothing in it carries state, so
neither end knows whether the other exists. That's why the interface stays up whatever happens to
the path.

Some vendors add **GRE keepalives**: the router sends a GRE packet whose inner packet is addressed
back to itself, so the far end decapsulates it and routes it home. If enough of them go missing,
the tunnel is marked down. Linux's own GRE code (net/ipv4/ip_gre.c) has none
([Cisco, Understand GRE Tunnel Keepalives](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/118370-technote-gre-00.html)
describes the vendor feature). Use a routing protocol or Bidirectional
Forwarding Detection (BFD) inside the tunnel instead.

Counters still help. `ip -s link show <tunnel>` shows packets and errors in each direction. The
outer route to the far endpoint may point back into the tunnel itself (**recursive routing**).
Linux then refuses to send, and counts the drops as transmit errors (and collisions) instead of
looping the packet.

</details>

```on:pe1
show ip ospf neighbor
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html#ai9j784lwf
```

```on:pe1
show ip route
```

```vendors
ios-xe:
  cmd: show ip route
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
```

## Part 1 — HQ can reach neither the partner nor the data center

### Why you start at the underlay

Both iBGP and `gre1` depend on `pe1` (`10.255.0.1/32`) and `pe2` (`10.255.0.4/32`) reaching each
other across the OSPF core (`p1` and `p2`). When the underlay is healthy, OSPF reaches `Full` on all
four core links. It then installs two equal-cost next hops on `pe1` for `10.255.0.4/32`.

```show
title: Healthy OSPF underlay with ECMP across p1 and p2
text: "Simulated. OSPF adjacencies on all four core links give pe1 two equal-cost paths to pe2's loopback."
simulate:
  - {from: pe1, to: p1, label: "OSPF Full", color: "#1c7ed6"}
  - {from: pe1, to: p2, label: "OSPF Full", color: "#1c7ed6", at: 0.4}
  - {from: p1, to: pe2, label: "OSPF Full", color: "#2b8a3e", at: 1.0}
  - {from: p2, to: pe2, label: "OSPF Full", color: "#2b8a3e", at: 1.4}
```

Reproduce the outage symptoms with **Symptom 1: site1 → ext (ICMP + HTTP)** and **Underlay check:
pe1 OSPF route to pe2 loopback** in **Tests**. Or run this on `pe1`:

```on:pe1
show ip ospf neighbor
show ip route 10.255.0.4/32
```

**Predict:** Suppose `pe1` forms OSPF adjacencies with `p1` and `p2`, yet has no route to
`10.255.0.4/32`. Which links in the core must be missing OSPF adjacencies? Which commands let you
compare OSPF interface parameters on both ends of each link?

Inspect OSPF neighbors, interfaces and running configuration across `p1`, `p2` and `pe2`. Find
whatever stops the underlay from converging with both ECMP paths. Change one thing at a time, and
check the result again after each change.

**Task 1.** Restore OSPF across the core so `pe1` has two equal-cost OSPF paths (`p1` and `p2`) to
`pe2`'s loopback (`10.255.0.4/32`).

Verify on `pe1` with `show ip route 10.255.0.4/32` (two OSPF next hops) and `ping 10.255.0.4` from
the Linux shell.

### What happened

Checking the underlay first meant you didn't chase BGP and GRE alarms that could never clear
without loopback reachability. For each core link without a `Full` adjacency, comparing the OSPF
interface state on both ends showed what the two ends disagreed on. In your close-out, record that
evidence for each link you changed, and the two next hops you saw afterwards.

## Part 2 — HQ still can't reach the partner server

### Why BGP sessions can be Established while routes stay unusable

Once `pe1` and `pe2` reach each other's loopbacks, the iBGP sessions to the route reflectors `p1`
and `p2` come up on their own. But an `Established` session only means the two routers talk. The
prefix itself must still pass every condition in the Concepts list on every router along the way.
If one of them fails, `site1` still cannot reach `ext` (`192.168.4.10`).

```show
title: BGP route propagation from AS 65002 to pe1
text: "Simulated. isp advertises 192.168.4.0/24 to pe2, which propagates it through RRs p1 and p2 to pe1."
simulate:
  - {from: isp, to: pe2, label: "eBGP UPDATE 192.168.4.0/24", color: "#1c7ed6"}
  - {path: [pe2, p1, pe1], label: "iBGP UPDATE (via RR p1)", color: "#2b8a3e", at: 1.2}
  - {path: [pe2, p2, pe1], label: "iBGP UPDATE (via RR p2)", color: "#2b8a3e", at: 1.5}
```

Test `site1` → `ext` with **Symptom 1: site1 → ext (ICMP + HTTP)** and **BGP check: pe1 BGP table**
in **Tests**. Or inspect the prefix on `pe1`:

```on:pe1
show bgp ipv4 unicast 192.168.4.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.4.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 192.168.4.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

**Predict:** `pe1` receives a BGP prefix from a route reflector. Which conditions must that prefix
meet in `show bgp ipv4 unicast 192.168.4.0/24` before FRR marks it best (`*>`) and installs it in
`show ip route`? And what if `pe1` has no entry for it at all?

Inspect the BGP tables on `pe1`, `p1`, `p2` and `pe2`, following the prefix from the edge inward.
Check both directions (`site1` → `ext` and `ext` → `site1`). Find why `192.168.4.0/24` is not usable
across `AS 65001`.

**Task 2.** Resolve the BGP routing fault so `site1` can reach `ext` (`192.168.4.10`) over both
ICMP and HTTP (`200`), without redistributing external transit links into OSPF.

Verify on `pe1` with `show bgp ipv4 unicast 192.168.4.0/24`: it should now be marked `best` and
appear in `show ip route`. Then verify on `site1` with `ping -c3 -W1 192.168.4.10` and
`curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.4.10/`.

### What happened

`show bgp ipv4 unicast summary` only tells you the sessions are up. Following the prefix itself,
router by router from the edge that learned it, shows where it stops being usable. BGP tells you
why in the same output. In your close-out, name the first router where the prefix fell short, the
condition it failed, and the fix you chose. Further consideration question 2 asks you to compare
that fix with the others you could have made.

## Part 3 — HQ still can't ping the data center

### Why an overlay can fail over a healthy underlay

With OSPF and BGP healthy, `pe1` and `pe2` can ping each other's loopbacks cleanly. Yet `site1`
still cannot ping `site2` (`192.168.2.10`) across the `gre1` overlay.

GRE keeps no state on the wire. So `ip -br link` shows `gre1` in state `UNKNOWN`, with the `UP` and
`LOWER_UP` flags set, whether or not encapsulated packets reach the far end and are decapsulated
there.

```show
title: Healthy GRE encapsulation between pe1 and pe2
text: "Simulated. pe1 wraps site1→site2 packets in GRE (10.255.0.1 → 10.255.0.4) and pe2 decapsulates them."
simulate:
  - {from: site1, to: pe1, label: "ICMP to 192.168.2.10", color: "#e8590c"}
  - {path: [pe1, p1, pe2], label: "GRE (10.255.0.1 → 10.255.0.4)", color: "#1c7ed6", at: 0.9}
  - {from: pe2, to: site2, label: "decapsulated ICMP", color: "#2b8a3e", at: 2.3}
```

Test `site1` → `site2` with a ping from `site1`:

```bash on:site1
ping -c2 -W1 192.168.2.10
```

**Predict:** You capture GRE (`proto 47`) on the core links, and inspect the tunnel configuration
and routing tables on both `pe1` and `pe2`. How do you tell these apart: packets never
encapsulated, packets dropped in transit, and packets rejected on arrival at the far tunnel
endpoint? Remember the tunnel carries two directions.

Compare `ip tunnel show`, `ip route` and `tcpdump -lni <iface> "proto 47"` across `pe1` and `pe2`,
to find where the encapsulated packets stop.

**Task 3.** Repair the `gre1` overlay tunnel so `site1` (`192.168.1.10`) can ping `site2`
(`192.168.2.10`) with 0% packet loss.

Verify on `site1` with `ping -c3 -W1 192.168.2.10`.

### What happened

GRE has no keepalive or session handshake, so an overlay interface can look `UP` while traffic is
silently lost. The interface state proves nothing. The evidence is in the `proto 47` captures:
which outer addresses each packet carries, and on which links it appears, in each direction. In
your close-out, name the capture that showed where the overlay broke, and the change that fixed
it.

## Part 4 — Pings to the data center work, but bulk transfers stall

### Why ping works while bulk transfers still stall

Even after `site1` pings `site2` with 0% loss, a bulk TCP transfer across `gre1` stalls
completely. The core links `p1`–`pe2` and `p2`–`pe2` have a fixed **1420-byte MTU**, and GRE adds
24 bytes of outer IPv4 + GRE header. An inner packet too large for what is left cannot cross the
core unfragmented when `DF = 1`.

```show
title: Healthy overlay PMTUD across the 1420-byte core
text: "Simulated. In a healthy overlay, TCP shrinks its segments to fit the overlay, so the packets cross the core unfragmented."
simulate:
  - {path: [site1, pe1, p1, pe2, site2], label: "Sized GRE (<=1420 B)", color: "#2b8a3e"}
```

Reproduce the remaining symptom with **Symptom 2: site1 → site2 (ping + bulk transfer)** in
**Tests**. Or send a DF ping from `site1`:

```bash on:site1
ip route flush cache
ping -M do -s 1450 -c3 -W1 192.168.2.10
```

**Predict:** `site1` sends a 1478-byte DF packet toward `site2` over `gre1`. For `site1` to discover
the true overlay Path MTU, what must happen at each hop of the forward and return paths? Which
router should notice first that the packet is too big, and what number should its error carry?

Trace the DF ping and the ICMP errors hop by hop with `tcpdump`. Check interface MTUs along the
path, including `gre1`, and inspect the `nftables` rules and routes on each router the error should
cross.

**Task 4.** Restore bulk TCP transfers from `site1` to `site2` over `gre1` (`iperf3 -c 192.168.2.10
-t 3 -b 5M`) while keeping the core links `p1`–`pe2` and `p2`–`pe2` at MTU `1420`.

Verify on `site1` with `ip route flush cache && iperf3 -c 192.168.2.10 -t 3 -b 5M`. Then confirm
that `ip route get 192.168.2.10` caches the smaller Path MTU.

### What happened

With the underlay, BGP and the GRE tunnel all up, the last layer is Path MTU Discovery. `site1`
can only size its segments for the overlay if two things are true. Some router must know the real
budget across the 1420-byte core, and its ICMP error must get all the way back. Your Predict answer
says which router and which number. The captures say where reality differed.

Write a full six-part post-incident report covering all four layers: symptom, timeline, root
causes, evidence, fixes and prevention.

## Implementation notes

- **Recursive BGP next-hop resolution in FRR:** a BGP route's next hop may resolve to an internal
  loopback that OSPF reaches over ECMP. FRR then installs all the equal-cost underlay next hops into
  the Linux kernel Forwarding Information Base (FIB).
- **Stateless GRE interfaces in Linux:** `ip tunnel` GRE interfaces report `UNKNOWN`/`UP` state
  whether or not the remote peer is reachable or configured to match. To check end-to-end overlay
  health, send data-plane traffic, or run a routing protocol or BFD inside the tunnel.
- **Router-originated versus forwarded traffic in `nftables`:** on a Linux router, packets addressed
  to the router itself go through the `input` hook. ICMP errors forwarded from another router go
  through the `forward` hook. ICMP errors the router itself sends go through the `output` hook.

## Summary

- In a network of stacked protocols, a higher layer can't work while a lower one is broken. Triage in
  dependency order: underlay, BGP, overlay, then packet sizes.
- Confirm each layer before you move up, so you don't chase symptoms that belong to the layer below.
- A healthy-looking state is not proof that traffic flows. Follow the prefix or the packet itself,
  router by router, in both directions.
- Each layer has its own evidence: neighbor and route tables, the BGP entry for one prefix, captures
  of the encapsulated packets, and Don't Fragment probes.
- Each layer was built to solve one problem and has a cost. Knowing both tells you what it can and
  can't report about itself.
- Change one thing at a time, and check the result again after each change.
- You brought one network back from the bottom layer up, and finished with a report that gives the
  evidence for every layer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dependency order | checking the layer that others rely on before the ones that rely on it | Layered protocol dependencies |
| Underlay | the OSPF network that carries the router loopbacks | Layered protocol dependencies |
| Overlay | the GRE tunnel that carries site-to-site traffic across the underlay | Layered protocol dependencies |
| Route reflector (RR) | an iBGP router that passes on routes learned from one iBGP peer to others | Layered protocol dependencies |
| Generic Routing Encapsulation (GRE) | a stateless way to carry one packet inside another, with 24 bytes of overhead over IPv4 | Layered protocol dependencies |
| Path MTU Discovery (PMTUD) | how a sender learns the largest packet a path can carry, from ICMP errors | Layered protocol dependencies |
| Full mesh | an iBGP session between every pair of routers, which route reflection avoids | Why each layer was built this way |
| GRE keepalive | a vendor feature that tests a tunnel by sending a packet that comes back; Linux has none | Key diagnostic commands across the stack |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tshoot-capstone
```

The **Baseline** check must remain green alongside Tasks 1–4.

## Further consideration

1. For each fault you found, what automated pre-change and post-change verification check would
   have caught it before the maintenance window closed?
2. The fault in Part 2 had more than one possible fix. Which fixes did you consider, and why is the
   one you chose generally preferred in a production AS?
3. If `pe1` and `pe2` ran an IGP or BFD inside `gre1`, how would that change both fault detection
   and the risk of recursive routing loops?
4. When a post-incident review finds four independent mistakes from one maintenance window, what
   operational changes prevent the same class of multi-layer outage from happening again?

## Reference

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): Internet Control Message Protocol (ICMP)
- [RFC 1191 §3–§4](https://www.rfc-editor.org/rfc/rfc1191.html#section-3): Path MTU Discovery (IPv4)
- [RFC 2328 §8.2, §10.5, §10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): OSPF Version 2 neighbor state machine, and the Hello and Database Description checks
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784.html#section-2): Generic Routing Encapsulation (GRE) and the GRE header
- [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890.html): key and sequence number extensions to GRE
- [RFC 4271 §9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.1): BGP-4 route resolvability condition
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html): BGP Route Reflection
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): BGP route reflection and next-hop resolution
- [FRR OSPF documentation](https://docs.frrouting.org/en/latest/ospfd.html): OSPF neighbor and interface diagnostics
- [Linux ip_tunnel.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/ip_tunnel.c): a tunnel route that points into itself is dropped and counted
- [RFC 2328 §1 and §1.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-1): the goals of OSPF and the shared link-state database
- [RFC 4456 §1 and §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-1): the full-mesh scaling problem behind route reflection, and a reflector passing on only its best path
- [RFC 2784 §1](https://www.rfc-editor.org/rfc/rfc2784.html#section-1): why GRE is general, and what that gives up
- [RFC 1191 §1 and §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-1): practice before Path MTU Discovery, and the one change it asked of routers
- [Cisco, Understand GRE Tunnel Keepalives](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/118370-technote-gre-00.html): how the vendor keepalive builds the reply inside the request
- [Linux net/ipv4/ip_gre.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/ip_gre.c): no keepalive code
