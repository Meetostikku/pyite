# The border leaf and VRF-lite handoff

## Introduction

**What a border leaf is.** Tenant servers in a fabric still need to reach networks outside it: a
partner, a branch, the Internet. A **border leaf** is a leaf whose job is that door. It joins the
tenants' routing tables in the fabric to the routers of the Wide Area Network (WAN) outside, and
the spines stay plain underlay switches.

**The problem it solves.** Inside the fabric a tenant's routes travel as Ethernet Virtual Private
Network (EVPN) routes, in the tenant's own Virtual Routing and Forwarding (VRF) table. An outside
router knows nothing of either. The handoff in this lab, **VRF-lite**, gives each tenant its own
interface to the outside router and runs plain IPv4 Border Gateway Protocol (BGP) over it, each side
treating the other as an ordinary customer router
([Request for Comments (RFC) 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)).

**Where it came from.** The idea has a history. RFC 7938, the 2016 description of BGP in large data centers, already suggests a dedicated cluster for WAN connections and gives its "Border Routers" special duties, such as handing the default route to the rest of the data center ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)).

**VRF-lite.** The per-tenant handoff is older. RFC 4364, the standard for provider VPNs that lists it first, dates from 2006.
The reading `dc-reading-evpn-irb-border` covers the border leaf with the rest of EVPN routing.

**Where this lab fits.** This is the first of three labs in the border leaf series of the data
center module, after the EVPN routing series. You build Tenant A's VRF on `border1` and move its WAN
port into it. Next, `dc-border-leaf-external-ebgp-type-5` peers with the WAN router and passes its
routes into the fabric, and `dc-border-leaf-default-route-injection` gives the tenant a default
route.

## Before you start

- `dc-evpn-irb-route-type-5-forwarding-frr`: symmetric Integrated Routing and Bridging (IRB), tenant Virtual Routing and Forwarding (VRF) instances, Layer 3 Virtual Extensible LAN (VXLAN) Network Identifiers (L3 VNIs), and Ethernet Virtual Private Network (EVPN) Route Type 5 on FRRouting (FRR). You should know that a VRF is a separate routing table for one tenant, and how a leaf routes a packet to another leaf through the shared L3 VNI.
- From the underlay and overlay lessons: the spines are Border Gateway Protocol (BGP) route reflectors, and a route target decides which leaves import a route.

## Scenario

Your Tenant A server `h1` (`192.168.10.10/24`) on `leaf1` needs to reach external networks. They sit behind `wan1`, a Wide Area Network (WAN) router in Autonomous System Number (ASN) `65200`.

Inside the fabric, everything is already up across `spine1`, `spine2`, `leaf1` and a dedicated **border leaf**, `border1`: the External Border Gateway Protocol (eBGP) underlay and the Internal Border Gateway Protocol (iBGP) EVPN overlay. `leaf1` already runs Tenant A exactly as you built it in the symmetric IRB series. In this lab you build Tenant A's VRF on `border1`, move its WAN handoff port into it, and let it import `leaf1`'s subnet.

Every router here runs FRR on Linux.

| Node | Role | Loopback | Key interfaces |
|------|------|----------|----------------|
| `leaf1` | Compute leaf, AS `65101` | `10.255.0.11/32` | `br10` `192.168.10.1/24` (VRF `tenant-a`, L3 VNI `50000`) |
| `border1` | Border leaf, AS `65102` | `10.255.0.12/32` | `eth3` `10.0.100.0/31` → `wan1` |
| `wan1` | External WAN router, AS `65200` | `10.255.0.20/32` | `eth1` `10.0.100.1/31`, `eth2` `203.0.113.1/24` → `ext1` |

## Concepts for this lab

For the full background on symmetric IRB, EVPN Route Type 5, and border leaf architecture, read `dc-reading-evpn-irb-border`. Everything you need to build and understand this lab is taught here.

### Why external links attach to a border leaf, never the spines

Spines in a Clos fabric are kept simple on purpose. They forward using only the underlay `/31` links and the leaf loopbacks: no VXLAN tunnels, no tenant VRFs, no external routes to forward by. As the fabric's route reflectors they do keep the tenants' EVPN routes in Border Gateway Protocol (BGP) memory, and pass them on ([Request for Comments (RFC) 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6)). They just never forward a packet with them. Plugging a WAN router straight into a spine would break that separation in three ways:

- **Hardware.** A spine is usually chosen for port count and plain Internet Protocol (IP) forwarding. Whether a given model also has the tunnel and Forwarding Information Base (FIB) resources for VXLAN termination and large external tables depends on that model and its forwarding profile.
- **Blast radius.** External route churn, or a misconfigured peering on a spine, would hit the whole data center.
- **Scaling.** With dedicated **border leaves**, you add external bandwidth by adding another pair (`border1`, `border2`), without touching the spines.

The design has a price, too. The border leaf becomes the one door for all **north-south** traffic, the traffic between the data center and the outside world. This lab has a single one, so if it fails, every tenant loses the outside world. The framework for overlay networks therefore speaks of two or more gateways ([RFC 7365 §3.2](https://www.rfc-editor.org/rfc/rfc7365.html#section-3.2)).

A **border leaf** connects to the spines exactly like a compute leaf. It terminates the tenant's IP-VRF (`tenant-a`, L3 VNI `50000`). Toward `wan1` it hands off plain Internet Protocol version 4 (IPv4) routing over a dedicated link (`eth3`, `10.0.100.0/31`). This design is called **VRF-lite**: one ordinary interface per tenant VRF, with no tunnels or labels on the handoff. With many tenants, the border leaf uses one 802.1Q Virtual LAN (VLAN) subinterface per tenant VRF on the WAN trunk (`eth3.100`, `eth3.101`, each enslaved to its own VRF), so every tenant stays isolated end to end.

Because `border1` removes the VXLAN headers and routes inside `tenant-a`, `wan1` sees an ordinary IPv4 eBGP peer. It never needs VXLAN, EVPN, or Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN) signaling.

Compare MPLS Inter-AS Option B, where the WAN router itself must speak EVPN or VPNv4 and share route targets with the data center. VRF-lite instead draws a clean administrative boundary at the border leaf. Any external router, carrier handoff, or firewall that speaks plain IPv4 eBGP can connect to `border1` without seeing the fabric's EVPN attributes.

VRF-lite is the plainest of these handoffs. The standard for provider VPNs lists it first, says it "just works", and adds that it doesn't scale as well as the others ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). With one tenant, as here, you only see the good side. With 200 tenants you would have 200 subinterfaces and 200 BGP sessions, and the router at the other end would need the same.

### What "VRF" means on a Linux border leaf

The kernel's own documentation calls its VRFs "VRF-lite to be specific" ([kernel VRF documentation](https://docs.kernel.org/networking/vrf.html)). The name fits this lab: separate routing tables, with no MPLS behind them. On Linux a VRF is a network device (`tenant-a`, type `vrf`) bound to its own routing table (`1001` here). An interface joins the VRF by being *enslaved* to it (`ip link set eth3 master tenant-a`). From that moment:

- the interface's connected routes (`10.0.100.0/31`, `10.0.100.0/32`) move from the main table into table `1001`;
- packets arriving on `eth3` are looked up in table `1001` instead of going straight to the main table (two exceptions follow below);
- FRR (zebra) reads the change over netlink and shows the routes under `show ip route vrf tenant-a`.

The interface keeps its address. FRR configured `10.0.100.0/31` on `eth3` before the move. The kernel takes the interface down and up again as it joins, keeps the IPv4 address, and moves its routes to the new table ([kernel VRF documentation](https://docs.kernel.org/networking/vrf.html)). zebra follows the change (read in the [Linux](https://github.com/torvalds/linux/blob/v6.12/drivers/net/vrf.c) and [FRR](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/interface.c) source, not tested), so you do not touch the FRR `interface eth3` block at all.

The first exception is a miss. As on `leaf1` in the IRB series, a lookup that misses table `1001` would fall through to the main table, and the packet could leak out of the management port. One extra route closes that hole: `ip route replace unreachable default metric 4278198272 vrf tenant-a` puts a last-resort "unreachable" default at the very end of the VRF table. FRR shows it as `K>* 0.0.0.0/0 [255/8192] unreachable`.

In lab 3 a real default route from the WAN will sit in front of it. That is what the odd number is for. FRR reads a kernel metric as two values: the top byte is the distance and the rest is the priority. This one means distance 255, so any routing protocol beats it ([kernel VRF documentation](https://docs.kernel.org/networking/vrf.html)).

The second exception is the leaf itself. The kernel's local table holds the leaf's own addresses outside any VRF, its loopback among them, and it is checked before the VRF's table ([ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html)).

So a packet from the WAN to border1's own loopback, 10.255.0.12, isn't stopped by the catch-all. Every other loopback in the fabric is out of reach. To close that last gap you need a packet filter on the leaf. (This follows from the rule order and the [Linux source](https://github.com/torvalds/linux/blob/v6.12/net/ipv4/fib_rules.c); it wasn't tested in this lab.)

```show
title: Enslaving eth3 moves its routes into table 1001
text: Simulated. What the Linux kernel and zebra do on border1 when eth3 joins VRF tenant-a.
tables:
  "border1: main table":
    columns: [prefix, via]
    rows:
      - [10.0.100.0/31, eth3]
      - [10.255.0.11/32, "eth1, eth2"]
  "border1: table 1001 (tenant-a)":
    columns: [prefix, via]
    rows: []
simulate:
  - caption: ip link set eth3 master tenant-a. eth3 keeps 10.0.100.0, but its connected /31 leaves the main table and lands in table 1001.
    ports: {border1:eth3: {text: tenant-a, tone: info}}
    tables:
      "border1: main table": {del: [10.0.100.0/31]}
      "border1: table 1001 (tenant-a)": {set: [[10.0.100.0/31, eth3]]}
  - caption: Without a catch-all, a lookup that misses table 1001 falls through to the main table and could leave by the management port. The unreachable default at metric 4278198272 stops it.
    tables: {"border1: table 1001 (tenant-a)": {set: [[0.0.0.0/0, unreachable]]}}
  - caption: A packet arriving on ingress interface eth3 with destination 10.255.0.11 is first checked against the local table, which holds border1's own and broadcast addresses, and then looked up in table 1001. It hits the unreachable default, so the underlay stays out of the tenant's reach.
    send: [{from: wan1, to: border1, label: "dst 10.255.0.11", color: "#c92a2a", drop: "table 1001 has no route, unreachable default"}]
```

### How `border1` joins `tenant-a`

`border1` joins Tenant A's routed domain (Request for Comments (RFC) 9136 §4.4.1, interface-less IP-VRF-to-IP-VRF) with the same three pieces `leaf1` already has:

| Piece | Linux / FRR on `border1` | What it does |
|---|---|---|
| The VRF | `tenant-a` device, table `1001`, with `eth3` enslaved | Holds the tenant's routes and the WAN handoff |
| The L3 VNI | `vxlan50000` (local `10.255.0.12`) in bridge `br50000`, bridge enslaved to `tenant-a`; FRR `vrf tenant-a` / `vni 50000` | The routed tunnel shared with every leaf in the tenant; `br50000`'s Media Access Control (MAC) address is `border1`'s Router's MAC (RMAC) |
| The VRF's BGP instance | `router bgp 65102 vrf tenant-a` with `advertise ipv4 unicast` and route target `65500:50000` under `address-family l2vpn evpn` | Imports Type 5 routes carrying that route target into the VRF, and exports the VRF's own routes as Type 5 |

`border1` hosts no `br10`, no anycast gateway, and no servers in `tenant-a`: it takes part purely at Layer 3, over L3 VNI `50000`.

`border1`'s overlay sessions to `spine1` and `spine2` are already up, so `border1` *already receives* `leaf1`'s Type 5 route for `192.168.10.0/24`. It carries route target `65500:50000`, `leaf1`'s RMAC and next hop `10.255.0.11`. `border1` just has nowhere to put it yet. The moment a VRF imports `65500:50000`, FRR installs `192.168.10.0/24` into `tenant-a` as a BGP route via `10.255.0.11` on `br50000`.

We checked this on the lab. Before Task 1, `show bgp l2vpn evpn route type prefix` on `border1` already lists `[5]:[0]:[24]:[192.168.10.0]` twice, one path per spine. Each has `RT:65500:50000` and `Rmac:02:00:0a:ff:00:0b`. No VRF on `border1` imports that route target yet, but FRR kept the route in its global EVPN table anyway.

After Task 1 the route was in `tenant-a` within seconds. On both overlay sessions, the count of route refresh requests sent stayed at `0`, and the count of update messages received stayed at `4` (`routeRefreshSent` and `updatesRecv` under `messageStats` in `show bgp neighbor 10.255.0.1 json`). So FRR imported from the copy it already held. Not every implementation keeps routes that no local VRF wants: SR Linux, in this lab's SR Linux version, behaves differently.

Both ways have a price. FRR's copy costs memory for routes that nobody uses yet, but a new VRF fills at once and without asking anyone. Dropping them saves that memory, but the leaf must ask its neighbors to send everything again. The standard for provider VPNs describes the second way ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)).

The route targets are explicit for the same reason as in the IRB series: FRR's automatic route target is *own ASN*:*VNI*, so `leaf1` (AS `65101`) would export `65101:50000` and `border1` (AS `65102`) would import only `65102:50000`.

### The north-south data path

Once external routing comes up in lab 2, every north-south packet takes this path:

1. `leaf1` routes `h1`'s packet in VRF `tenant-a` and finds the external prefix via `10.255.0.12`. It puts the packet in VXLAN with VNI `50000`. The outer destination is `10.255.0.12`; the inner destination MAC is `border1`'s RMAC.
2. The spines route the outer IPv4 packet to `border1`, like any underlay packet.
3. `border1` strips the VXLAN header, sees its own RMAC, routes the inner packet in `tenant-a`, and sends a plain Ethernet/IPv4 packet out `eth3` to `wan1`.

```show
title: North-south in two stages, VXLAN inside, plain IPv4 outside
text: Simulated, as it will work once lab 2 brings up the eBGP session with wan1.
simulate:
  - caption: h1 sends a packet with destination 203.0.113.10 (ext1) to its gateway on leaf1.
    send: [{from: h1, to: leaf1, label: "dst 203.0.113.10", color: "#e8590c"}]
  - caption: leaf1 routes in VRF tenant-a and encapsulates in L3 VNI 50000, outer destination 10.255.0.12, inner destination MAC border1's RMAC (br50000's MAC).
    send:
      - path: [leaf1, spine1, border1]
        label: "VNI 50000 · dst .12"
        color: "#e8590c"
        pdu: {proto: VXLAN, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, VNI: 50000, Inner dst MAC: border1 RMAC, Inner dst IP: 203.0.113.10}
        tag: [VNI, Outer dst]
  - caption: The spines route the outer packet like any underlay packet. border1 strips VXLAN, sees its own RMAC, routes in table 1001 and sends a plain Ethernet and IPv4 packet out egress interface eth3. wan1 never sees VXLAN or EVPN.
    send: [{path: [border1, wan1, ext1], label: "plain IPv4", color: "#e8590c"}]
    ports: {border1:eth3: {text: "VRF-lite · tenant-a", tone: info}}
```

The same packet, header by header. The VXLAN layers exist only between the two VXLAN Tunnel Endpoints (VTEPs); `wan1` never sees them (VXLAN encapsulation from RFC 7348 §5):

```figure
type: stack
title: h1's packet for ext1, from leaf1 to wan1
note: "Encapsulation from RFC 7348 §5; the routed L3 VNI and Router's MAC from RFC 9136."
layers:
  - {name: Outer Ethernet, bytes: 14}
  - {name: Outer IPv4, bytes: 20}
  - {name: UDP, bytes: 8}
  - {name: VXLAN, bytes: 8}
  - {name: Inner Ethernet, bytes: 14}
  - {name: Inner IPv4, bytes: 20}
hops:
  - {at: "leaf1 → spine", values: {Outer IPv4: "10.255.0.11 → 10.255.0.12", UDP: "dst port 4789", VXLAN: "VNI 50000", Inner Ethernet: "dst border1's RMAC", Inner IPv4: "192.168.10.10 → 203.0.113.10"}}
  - {at: "spine → border1", values: {Outer IPv4: "10.255.0.11 → 10.255.0.12, TTL − 1", UDP: "dst port 4789", VXLAN: "VNI 50000", Inner Ethernet: "dst border1's RMAC", Inner IPv4: "192.168.10.10 → 203.0.113.10"}}
  - {at: "border1 → wan1", values: {Inner Ethernet: "dst wan1's MAC", Inner IPv4: "192.168.10.10 → 203.0.113.10, TTL − 1"}, drop: [Outer Ethernet, Outer IPv4, UDP, VXLAN]}
```

The spine reads only the outer IPv4 header: it routes `10.255.0.12` like any underlay address and needs no tenant state at all. `border1` uses the VNI to pick `tenant-a`, removes the 50 bytes of outer headers, routes the inner packet in that VRF, and sends it out as an ordinary Ethernet frame. On the last hop, the frame's Ethernet header is a new one that `border1` builds for its WAN link.

The same pattern repeats for every tenant. Each tenant gets its own VRF and its own L3 VNI and route target (for example `65500:50000` for `tenant-a` and `65500:50001` for `tenant-b`). It also gets its own VLAN subinterface toward `wan1` or a firewall.

<details class="deeper"><summary>Going deeper: VRF-lite is Inter-AS Option A, and what it costs</summary>

Connecting a VPN to another network always comes down to one question: what does the other side have to understand? RFC 4364 §10 lists three answers for MPLS VPNs, "in order of increasing scalability"; this lesson borrows the same three names for an EVPN border. The more the other side understands, the less you configure per tenant. The RFC adds that the labeled options need trust and agreement between the two networks:

| Option | What crosses the boundary | The other side must run | Cost |
|---|---|---|---|
| A, VRF-to-VRF connections (often called back-to-back VRFs) | Plain IP packets on one subinterface per VRF, one routing session per VRF, no labels | Ordinary IP routing, one VRF per tenant | Configuration grows with the number of tenants; RFC 4364 calls it the least scalable option |
| B | Labeled VPN routes, redistributed by eBGP between the border routers of the two networks; labeled packets | MPLS and VPN address families | Routes and route targets are shared across the boundary |
| C | Labeled `/32` routes for the provider edge loopbacks; VPN routes exchanged by multihop eBGP between the provider edges or their route reflectors | MPLS end to end | Like B, it needs a label-switched path from the ingress to the egress edge router across both networks |

VRF-lite is Option A. Each tenant's border VRF meets a matching VRF (or a separate router, or a firewall zone) on the WAN side over its own 802.1Q subinterface, and each pair runs its own eBGP session. Nothing about EVPN leaks out: route targets, Route Distinguishers (RDs), the RMAC and the VNI all stop at `border1`.

**What the border leaf does to each packet.** Inbound from the fabric it removes the outer Ethernet, IP, User Datagram Protocol (UDP) and VXLAN headers (50 bytes for an IPv4 underlay without a VLAN tag), routes the inner packet and sends it untagged or with the tenant's 802.1Q tag. Outbound it does the reverse. So the WAN link only has to carry the tenant's packet size, while the fabric links must carry that size plus the 50 bytes.

If the tenant-facing Maximum Transmission Unit (MTU) is larger than the fabric can carry once the 50 bytes are added, the largest packets cannot be relied on to cross the fabric. RFC 7348 forbids the tunnel endpoint to fragment a VXLAN packet. A router in between may do it, but the receiving endpoint may then silently drop the pieces ([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)).

**Things that go wrong.**
- The handoff interface ends up in the default VRF (see Security lens): the WAN can now reach underlay loopbacks.
- Two tenants use overlapping addresses. That is fine inside the fabric (separate VRFs) and on the handoff (separate subinterfaces), but anything beyond the WAN router that merges them needs its own separation or address translation.
- The filter toward the WAN is too loose. RFC 8212 says an eBGP session should pass no routes in either direction until a policy allows them ([RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3)). FRR turns this on by default in its traditional profile but not in its datacenter profile ([FRR 10.4 BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html)); lab 2 sets those policies.

  In this design that is the only gate. Once the VRF advertises its IPv4 routes into EVPN, as Task 1 sets up, every route that wins in the VRF's BGP table can go into the fabric, those from the WAN included; that is how the [FRR 10.4 user guide](https://docs.frrouting.org/en/stable-10.4/evpn.html) describes it. Routes that came out of the fabric aren't sent back (read in the [FRR source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c), not tested).

</details>

### Reading the output in this lab

`show ip route vrf tenant-a` on `border1`, after the task:

| Line | Meaning |
|---|---|
| `K>* 0.0.0.0/0 [255/8192] unreachable` | The last-resort default you added; FRR shows kernel routes as `K` |
| `C>* 10.0.100.0/31 is directly connected, eth3` | The VRF-lite handoff link, now in `tenant-a` and gone from the main table |
| `B>* 192.168.10.0/24 [200/0] via 10.255.0.11, br50000 onlink` | Tenant A's subnet from `leaf1`'s Type 5 route: distance `200` (iBGP), next hop `leaf1`'s VTEP, out through the L3 VNI |

The route shows two `via` lines because `border1` receives the same Type 5 route from both spine route reflectors.

## Part 1 — Terminate tenant-a on border1

Look at `border1` as it stands. It has no VRF and no L3 VNI, and `eth3` sits in the main table:

```on:border1
show vrf
show evpn vni
show ip route 10.0.100.0/31
```

```text
VNI        Type VxLAN IF              # MACs   # ARPs   # Remote VTEPs  Tenant VRF
Routing entry for 10.0.100.0/31
  Known via "connected", distance 0, metric 0, best
  Last update 00:00:12 ago
  * directly connected, eth3, weight 1
```

(`show vrf` prints nothing at all: there is no VRF yet.)

Yet `leaf1`'s Type 5 route is already in `border1`'s EVPN table, received once from each spine:

```on:border1
show bgp l2vpn evpn route type prefix
```

```text
   Network          Next Hop            Metric LocPrf Weight Path
                    Extended Community
Route Distinguisher: 10.255.0.11:3
 *>  [5]:[0]:[24]:[192.168.10.0]
                    10.255.0.11              0    100      0 ?
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0b
 *=  [5]:[0]:[24]:[192.168.10.0]
                    10.255.0.11              0    100      0 ?
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0b
```

`border1` sits at the edge of the EVPN fabric. It translates between VXLAN L3 VNI `50000` inside the data center and plain IPv4 VRF-lite on `eth3` toward `wan1`:

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>VRF tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>(EVPN Type 5)"| B1["border1<br/>VRF tenant-a"]
  B1 -->|"VRF-lite eBGP<br/>10.0.100.0/31"| W1["wan1<br/>AS 65200"]
  W1 --> E1["ext1<br/>203.0.113.10"]
```

**Predict.** Task 1 makes `border1`'s `tenant-a` import route target `65500:50000`, so `border1` will learn `leaf1`'s subnet. Does it work the other way too? Will `border1` announce its WAN link `10.0.100.0/31` to `leaf1`? Look at the FRR configuration in the task before you answer.

**Task 1.** On `border1`, create VRF `tenant-a` (table `1001`) with an unreachable default, and move `eth3` into it. Build L3 VNI `50000`: `vxlan50000`, local `10.255.0.12`, in bridge `br50000` inside the VRF. Then, in FRR, map VNI `50000` to the VRF. Start a BGP instance for `tenant-a` that advertises its IPv4 routes into EVPN with route target `65500:50000`.

The VRF and the handoff port, in `border1`'s Linux shell:

```bash on:border1
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip route replace unreachable default metric 4278198272 vrf tenant-a
ip link set eth3 master tenant-a
```

The L3 VNI, exactly as on `leaf1` but with `border1`'s VTEP address and its own fixed Router MAC. That MAC is `02:00:0a:ff:00:0c` (its loopback `10.255.0.12` in hex). It is set before any port joins, so the MAC FRR advertises never changes:

```bash on:border1
ip link add br50000 type bridge
ip link set br50000 address 02:00:0a:ff:00:0c
ip link set br50000 addrgenmode none
ip link add vxlan50000 type vxlan id 50000 local 10.255.0.12 dstport 4789 nolearning
ip link set vxlan50000 master br50000 addrgenmode none
bridge link set dev vxlan50000 learning off
ip link set br50000 master tenant-a
ip link set vxlan50000 up
ip link set br50000 up
```

Then FRR:

```on:border1
configure terminal
vrf tenant-a
 vni 50000
exit-vrf
router bgp 65102 vrf tenant-a
 bgp router-id 10.255.0.12
 address-family l2vpn evpn
  advertise ipv4 unicast
  route-target import 65500:50000
  route-target export 65500:50000
 exit-address-family
exit
end
```

Unlike `leaf1`, `border1` has no `redistribute connected` under `address-family ipv4 unicast`: it has no tenant subnet of its own to announce, and you do not want the `/31` WAN link advertised into the fabric. FRR leaves that choice to you: it exports to EVPN only what is in the VRF's BGP table, and a connected route isn't there until you redistribute it ([FRR 10.4 user guide, EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html)). The price is that h1 can't reach border1's WAN address, because leaf1 never hears of that link.

Check the VRF's members and its L3 VNI:

```bash on:border1
ip -br link show master tenant-a
```

```text
br50000          UP             02:00:0a:ff:00:0c <BROADCAST,MULTICAST,UP,LOWER_UP>
eth3@if24006     UP             aa:c1:ab:60:75:fd <BROADCAST,MULTICAST,UP,LOWER_UP>
```

```on:border1
show evpn vni 50000
```

```text
VNI: 50000
  Type: L3
  Tenant VRF: tenant-a
  Vlan: 1
  Bridge: br50000
  Local Vtep Ip: 10.255.0.12
  Vxlan-Intf: vxlan50000
  SVI-If: br50000
  State: Up
  VNI Filter: none
  System MAC: 02:00:0a:ff:00:0c
  Router MAC: 02:00:0a:ff:00:0c
  L2 VNIs:
```

`L2 VNIs` is empty: `border1` routes for the tenant but bridges for none of its VLANs.

Now the tenant table:

```on:border1
show ip route vrf tenant-a
```

```vendors
eos:
  cmd: show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
junos:
  cmd: show route table tenant-a.inet.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/evpn/topics/example/evpn-vxlan-irb-within-data-center.html
ios-xe:
  cmd: show ip route vrf tenant-a
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/26-x/configuration_guide/vxlan/26x-bgp-evpn-vxlan-9300-cg/configuring_evpn_vxlan_integrated_routing_and_bridging.html
```

```text
IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:10
C>* 10.0.100.0/31 is directly connected, eth3, weight 1, 00:00:10
L>* 10.0.100.0/32 is directly connected, eth3, weight 1, 00:00:10
B>* 192.168.10.0/24 [200/0] via 10.255.0.11, br50000 onlink, weight 1, 00:00:09
                            via 10.255.0.11, br50000 onlink, weight 1, 00:00:09
```

Run `show ip route 10.0.100.0/31` again: the main table no longer has it, and FRR answers `% Network not in table`.

### What happened

Enslaving `eth3` moved the handoff link's connected routes into table `1001`. The WAN link now lives only in `tenant-a`, isolated from the underlay in the main table. FRR mapped L3 VNI `50000` to the VRF, and the new `router bgp 65102 vrf tenant-a` instance imports route target `65500:50000`.

So `leaf1`'s Type 5 route for `192.168.10.0/24`, which `border1` had been holding all along, was installed as `B>*` via `10.255.0.11` out `br50000`. Nothing reaches `wan1` yet: there is no BGP session on `eth3`. That is the next lab.

```show
title: border1 joins tenant-a and imports leaf1's subnet
text: Simulated. What Task 1 set in motion on border1.
tables:
  "border1: show ip route vrf tenant-a":
    columns: [prefix, code, via]
    rows:
      - [0.0.0.0/0, "K>*", unreachable]
      - [10.0.100.0/31, "C>*", eth3]
simulate:
  - caption: border1's EVPN sessions to the spines were up before Task 1, so leaf1's Type 5 route was already in its EVPN table, with nowhere to go.
    send:
      - path: [leaf1, spine2, border1]
        label: "type 5 · 192.168.10.0/24"
        color: "#1c7ed6"
        pdu: {proto: EVPN Type 5 (IP prefix), Prefix: 192.168.10.0/24, L3 VNI: 50000, Route target: "65500:50000", RMAC: leaf1 br50000, Next hop: 10.255.0.11}
        tag: [Prefix, Route target]
  - caption: router bgp 65102 vrf tenant-a imports route target 65500:50000 and copies the route into the VRF. zebra installs it in table 1001 via 10.255.0.11 out br50000.
    tables: {"border1: show ip route vrf tenant-a": {set: [[192.168.10.0/24, "B>*", "10.255.0.11, br50000 onlink"]]}}
  - caption: Nothing reaches wan1 yet. There's no BGP session on eth3, so wan1 doesn't know 192.168.10.0/24.
    ports: {wan1:eth1: {text: no BGP yet, tone: muted}}
```

<details class="deeper"><summary>Going deeper: one BGP process, several BGP instances</summary>

FRR runs one `bgpd`, but each `router bgp ... vrf NAME` block is a separate BGP instance with its own table, its own neighbors and its own router ID. The default instance (`router bgp 65102`) carries the underlay and the EVPN sessions; the `tenant-a` instance never talks to the spines.

The two meet in one place: `advertise ipv4 unicast` and the route targets under the VRF instance's `address-family l2vpn evpn`. These copy routes between the VRF's IPv4 table and the default instance's EVPN table. `show bgp vrf tenant-a ipv4 unicast` shows the VRF instance's view. `leaf1`'s route appears there with next hop `10.255.0.11<`. The `<` means "announce next hop self" when this route is later sent to a VRF neighbor.

</details>

```quiz
question: "After Task 1, why does 192.168.10.0/24 appear in border1's tenant-a table even though border1 has no br10?"
choices:
  - text: "The tenant-a BGP instance imports route target 65500:50000, so leaf1's Type 5 route is installed over L3 VNI 50000"
    correct: true
    why: "Type 5 carries the whole prefix; border1 only needs the VRF and the L3 VNI, not the subnet's bridge."
  - text: "border1 learns it from wan1"
    why: "There's no session to wan1 yet; the route came from leaf1 through EVPN."
  - text: "The spines advertise it in the underlay"
    why: "The underlay carries no tenant routes; this one arrived in an EVPN session that the spines only reflect."
```

```quiz
question: "Why did leaving out the explicit route target break the import on FRR?"
choices:
  - text: "The automatic route target is own ASN:VNI, so leaf1 exports 65101:50000 while border1 would import 65102:50000"
    correct: true
    why: "Each leaf has its own AS in this eBGP fabric, so the automatic values never match; setting 65500:50000 on both makes them agree."
  - text: "FRR doesn't advertise Type 5 routes without a route target"
    why: "It would advertise them with the automatic route target; the problem is that the other side imports a different one."
  - text: "The route target must equal the route distinguisher"
    why: "The route distinguisher only keeps routes unique; import is decided by the route target alone."
```

```quiz
question: "After eth3 is enslaved to tenant-a, can wan1 reach leaf1's loopback 10.255.0.11 through border1?"
choices:
  - text: "No; packets with ingress interface eth3 are looked up in table 1001, which has no underlay routes and ends in an unreachable default"
    correct: true
    why: "That isolation is the point of VRF-lite: the WAN sees only the tenant's routes."
  - text: "Yes; border1 still has 10.255.0.11 in its main table"
    why: "It does, but eth3's traffic never consults the main table once the unreachable default catches the misses."
  - text: "Yes, as soon as the eBGP session to wan1 comes up"
    why: "The session will carry tenant-a's routes, and the loopback isn't one of them."
```

## Summary

- External links go to a border leaf. The spines hold tenant routes only to pass them on, and they never forward a packet with them.
- The border leaf takes off the VXLAN headers and hands plain IPv4 to the outside router, so that router never sees VXLAN or EVPN.
- This handoff is VRF-lite: one interface or VLAN subinterface per tenant. It is simple, but the configuration grows with every tenant.
- You put the WAN port into the tenant's own routing table. The link now lives only there, apart from the fabric underlay.
- The border leaf hosts no tenant servers. It joins the tenant at Layer 3 through the shared L3 VNI and the route target.
- FRR had already kept the other leaf's Type 5 route. Once a VRF imported its route target, the route was installed without asking the spines again.
- The unreachable default closes the VRF. Without it, a lookup that finds nothing would fall through to the main table.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Border leaf | A leaf that connects to the spines like any other and hands the tenants' traffic to external routers | Why external links attach to a border leaf, never the spines |
| VRF-lite | Handing plain IPv4 to an external router over one interface or subinterface per tenant, with no tunnels or labels | Why external links attach to a border leaf, never the spines |
| North-south traffic | Traffic between the data center and the outside world | Why external links attach to a border leaf, never the spines |
| L3 VNI | The VXLAN number that all leaves of one tenant share for routed traffic | How border1 joins tenant-a |
| Route Type 5 | The EVPN route that carries an IP prefix; here the tenant's subnet | How border1 joins tenant-a |
| Route target | The tag on a route that decides which VRFs import it | How border1 joins tenant-a |
| Router's MAC (RMAC) | The MAC address a leaf uses for routed traffic | How border1 joins tenant-a |
| Enslaving | Making an interface a member of a Linux VRF, which moves its routes into the VRF's table | What "VRF" means on a Linux border leaf |
| Unreachable default | A last-resort route at the end of the VRF's table that stops a miss from falling through to the main table | What "VRF" means on a Linux border leaf |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-vrf-lite-handoff-frr
```

## Security lens

- Leaving the WAN handoff `eth3` in the main table instead of VRF `tenant-a` would put external traffic in the same table as the fabric underlay. That exposes the spine and leaf loopbacks (the VTEPs) to the outside world.
- Notice it: `show ip route 10.0.100.0/31` (the main table) still lists `eth3`, or `ip -br link show master tenant-a` does not include `eth3`.
- Stop it: enslave every external handoff to its tenant VRF, keep the unreachable default in every tenant VRF, and verify the main table holds only fabric links and loopbacks. Add a packet filter if the WAN must not reach the border leaf's own loopback.

## Further consideration

1. Some small fabrics put the border role on the spines ("border spine"). Why might a larger fabric keep dedicated border leaves instead? Think about forwarding table size, VXLAN termination, and the blast radius of WAN route churn.
2. How would you share a common Domain Name System (DNS) subnet from a `shared-services` VRF into both `tenant-a` and `tenant-b` using route targets, without letting `tenant-a` talk directly to `tenant-b`?

## Reference

- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): BGP/MPLS IP VPNs, the per-VPN interface handoff between two networks (Introduction)
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): Virtual eXtensible Local Area Network (VXLAN). §5 the frame format and UDP destination port 4789 (the packet figure); §4.3 no fragmentation of VXLAN packets (Going deeper fold)
- Live output from this lab (FRR 10.4.1): `show bgp l2vpn evpn route type prefix` on `border1` before Task 1, and `messageStats` from `show bgp neighbor … json` for both overlay sessions before and after it
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): IP Prefix Advertisement in EVPN; §4.4.1 interface-less IP-VRF-to-IP-VRF forwarding
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): L3 VNIs, `vrf` / `vni`, and `advertise ipv4 unicast`
- [Linux kernel documentation: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, enslaving interfaces, and table lookups
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): BGP/MPLS IP Virtual Private Networks (VPNs), the three Inter-AS options (Going deeper fold)
- [RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6): BGP Route Reflection, what a route reflector receives and passes on
- [RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4): Use of BGP for Routing in Large-Scale Data Centers (August 2016), the dedicated cluster and border routers for WAN connections
- [RFC 7365 §3.2](https://www.rfc-editor.org/rfc/rfc7365.html#section-3.2): Framework for Data Center Network Virtualization (October 2014), two or more gateways to the outside
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): one subinterface and one eBGP session per VPN, what the standard says for and against it; [§4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): discarding routes that no VRF imports, and getting them back later
- [RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3): who may fragment a VXLAN packet, and what the receiver may do with the pieces
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default External BGP Route Propagation Behavior without Policies, no routes in or out of an eBGP session without a policy
- [FRR 10.4 BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html): the eBGP policy requirement and which profile enables it
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): which routes of a VRF are exported as Type 5
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): the default rules, with the local table at priority 0
- Linux 6.12 source: [drivers/net/vrf.c](https://github.com/torvalds/linux/blob/v6.12/drivers/net/vrf.c) (the interface goes down and up when it joins a VRF) and [net/ipv4/fib_rules.c](https://github.com/torvalds/linux/blob/v6.12/net/ipv4/fib_rules.c) (the order of the lookups)
- FRR 10.4.1 source: [zebra/interface.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/interface.c) (zebra moves an interface's connected routes when its VRF changes) and [bgpd/bgp_evpn.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c) (which VRF routes may be exported)
