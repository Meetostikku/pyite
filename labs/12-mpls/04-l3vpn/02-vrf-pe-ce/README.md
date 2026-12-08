# VRF isolation and PE–CE eBGP

## Scenario

`pe1` and `pe2` now share an `Established` Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4) session across BGP-free core router `p1`. Customer A has two sites — `h1` behind Customer Edge (CE) router `ce1` (Autonomous System (AS) `65100`) and `h2` behind `ce2` (`AS 65100`) — already connected to Virtual Routing and Forwarding (VRF) `cust-a` on `pe1` and `pe2`. In this lab you bring up VRF-isolated Provider Edge (PE)–CE external BGP (eBGP) sessions and verify that customer routes stay strictly out of the provider's global routing table.

| Node | Role | Loopback (`lo`) | PE–CE Interface (VRF `cust-a`) |
|------|------|-----------------|-------------------------------|
| `ce1` | Customer A Site 1 CE (AS 65100) | `10.255.0.4/32` | `eth1` `10.0.11.1/31` → `pe1`, `eth2` `192.168.1.1/24` → `h1` |
| `pe1` | PE 1 (AS 65000) | `10.255.0.1/32` | `eth2` `10.0.11.0/31` → `ce1` (table `100`) |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `eth2` `10.0.12.0/31` → `ce2` (table `100`) |
| `ce2` | Customer A Site 2 CE (AS 65100) | `10.255.0.5/32` | `eth1` `10.0.12.1/31` → `pe2`, `eth2` `192.168.2.1/24` → `h2` |

## Concepts for this lab

For the full background on VRF isolation on Linux and FRRouting (FRR), read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Why VRFs exist

One PE router serves dozens of customers at once, and almost every customer uses the same private subnets (`10.0.0.0/8`, `192.168.1.0/24`). If all customer routes landed in one shared routing table, customers would overwrite each other's routes and leak traffic across company boundaries.

A **VRF** instance (Request for Comments (RFC) 4364 §3) gives each customer its own isolated Routing Information Base (RIB) and Forwarding Information Base (FIB) on the PE. Think of an office building where each tenant has a locked mailroom and its own floor directory: two tenants can both have a "Room 101" without mail ever crossing between them.

```show
title: "Two customers, one PE, the same subnet"
text: Simulated. Suppose a second customer, cust-b, also uses 192.168.1.0/24 behind pe1. Each lands in its own VRF.
tables:
  "pe1 routing tables":
    columns: [table, 192.168.1.0/24 via]
    rows:
      - [global (IS-IS), "—"]
simulate:
  - caption: ce1 (cust-a) advertises 192.168.1.0/24 over eBGP on eth2, which belongs to VRF cust-a. The route goes into table 100 only.
    send:
      - {from: ce1, to: pe1, label: "UPDATE 192.168.1.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS path: "65100", next hop: 10.0.11.1, VRF: cust-a}, tag: [NLRI, VRF]}
    tables: {"pe1 routing tables": {set: [[cust-a (table 100), "10.0.11.1 (ce1)"]]}}
  - caption: Another customer's identical prefix would land in its own VRF's table. Neither overwrites the other, and the global table, where IS-IS runs, sees neither.
    tables: {"pe1 routing tables": {set: [[cust-b (another table), "its own CE"]]}}
```

### How Linux and FRR implement VRFs

On Linux, a VRF is a Layer 3 master device tied to its own kernel routing table (`cust-a` uses table `100`), with `net.mpls.conf.cust-a.input=1` enabling Multiprotocol Label Switching (MPLS) label processing on the VRF device:

```mermaid
flowchart TD
  eth2["eth2 (10.0.11.0/31 → ce1)"] --> vrf["VRF cust-a (table 100)<br/>192.168.1.0/24 · unreachable default"]
  eth1["eth1 (10.0.1.0/31 → p1)"] --> main["Global / default table<br/>IS-IS core + loopbacks"]
```

```text
ip link add cust-a type vrf table 100
ip link set eth2 master cust-a
ip route add table 100 unreachable default metric 4278198272
```

How does a packet arriving on `eth2` end up in table `100`? Step by step:

1. `eth2` is **enslaved** to the VRF device `cust-a` (`ip link set eth2 master cust-a`). The kernel now treats any packet received on `eth2` as belonging to `cust-a`.
2. The kernel's policy routing rules (`ip rule`) contain an `l3mdev` rule (priority 1000) that says "if the packet belongs to a VRF, look it up in that VRF's table". A packet from `ce1` for `192.168.2.10` is looked up in table `100`.
3. If table `100` has no matching route, the rule lookup *continues* to the next rules, ending in the global `main` table. That would let customer packets use the provider's routes. To stop it, this lab installs a catch-all `unreachable default` route in table `100` with a very high metric (`4278198272`), so any miss ends there with an Internet Control Message Protocol (ICMP) unreachable.

In FRR, `router bgp 65000 vrf cust-a` runs a separate BGP instance inside that VRF, so PE–CE external BGP (eBGP) routes install only into table `100`. The instance uses the same AS number (`65000`) as the global instance but has its own neighbors, its own table and its own best paths.

### Reading `show ip route vrf cust-a`

Each line starts with codes: the protocol (`K` kernel, `C` connected, `B` BGP), `>` for the selected route and `*` for "installed in the kernel". The brackets hold `[administrative distance/metric]`. `[20/0]` is a route from eBGP (distance 20) with a Multi-Exit Discriminator (MED) of 0. The odd `[255/8192]` on the unreachable default is the same `4278198272` you configured: FRR reads a kernel route metric as `distance × 2^24 + metric` (`zebra/rt_netlink.c`), and `4278198272 = 255 × 2^24 + 8192`. Distance 255 means "use only if nothing else matches", which is exactly the intent.

### Why `no bgp ebgp-requires-policy`

FRR follows RFC 8212: by default an eBGP session neither accepts nor advertises any route until an inbound and an outbound policy (a route-map) are attached. The session comes up, but `show bgp vrf cust-a summary` shows `(Policy)` instead of a prefix count. The lab turns the safeguard off to keep the configuration short. In production you leave it on and write the route-maps, which is also where the prefix filters and `maximum-prefix` limits from the Security lens belong.

```show
title: "A lookup miss inside the VRF stays inside the VRF"
text: Simulated, after Task 1. A packet from site 1 for an address the VRF has no route for.
simulate:
  - caption: h1 sends a packet for 192.168.2.10. It enters pe1 on eth2, so pe1 looks it up in table 100, VRF cust-a.
    send:
      - {path: [h1, ce1, pe1], label: "to 192.168.2.10", color: "#e8590c", pdu: {proto: IPv4, source address: 192.168.1.10, destination: 192.168.2.10, ingress: "eth2 (VRF cust-a)"}}
  - caption: Table 100 has no route for 192.168.2.0/24 yet. The unreachable default matches, so the packet is dropped instead of falling through to the global table, which might route it somewhere it must never go.
    send:
      - {from: pe1, to: p1, label: "to 192.168.2.10", color: "#c92a2a", drop: "unreachable default", pdu: {proto: IPv4, matched: "unreachable default, table 100"}}
```

## Before you start

- `mpls-l3vpn-bgp-free-core`: MP-BGP VPNv4 peering established between `pe1` and `pe2`.

## VRF isolation and PE–CE eBGP

Both `ce1` and `ce2` are already configured to peer with `AS 65000` and advertise their Local Area Networks (LANs) (`192.168.1.0/24` and `192.168.2.0/24`) plus their `/32` loopbacks. Bringing up `router bgp 65000 vrf cust-a` on `pe1` and `pe2` accepts those sessions inside VRF `cust-a` without exporting them into VPNv4 yet.

```show
title: PE–CE eBGP installs customer routes into VRF cust-a only
text: Step through what Task 1 brings up. ce1 and ce2 advertise their LANs into each PE's VRF cust-a, but the routes don't cross the core yet, because VPNv4 export and import aren't enabled.
simulate:
  - caption: ce1, in AS 65100, sends its LAN 192.168.1.0/24 to pe1. The session arrives on eth2, which belongs to VRF cust-a, so the route lands in cust-a's table, not pe1's global one.
    send:
      - {from: ce1, to: pe1, label: "eBGP UPDATE 192.168.1.0/24 (VRF cust-a)", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS path: "65100", VRF on pe1: cust-a}, tag: [NLRI, VRF on pe1]}
    ports: {pe1:eth2: {text: VRF cust-a, tone: info}}
  - caption: The same happens on the other side. ce2's 192.168.2.0/24 lands in VRF cust-a on pe2.
    send:
      - {from: ce2, to: pe2, label: "eBGP UPDATE 192.168.2.0/24 (VRF cust-a)", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS path: "65100", VRF on pe2: cust-a}, tag: [NLRI, VRF on pe2]}
    ports: {pe2:eth2: {text: VRF cust-a, tone: info}}
  - caption: Nothing more is sent. Each VRF knows only its own site, because nothing exports the routes into VPNv4 yet. pe2's cust-a has no route to 192.168.1.0/24.
    ports: {pe1:eth1: {text: no VPNv4 yet, tone: muted}}
```

**Predict:** After Task 1 brings up PE–CE eBGP in `cust-a` on both PEs, will `192.168.1.0/24` appear in `pe1`'s global table (`show ip route`), in `pe1`'s VRF table (`show ip route vrf cust-a`), or in `pe2`'s VRF table?

**Task 1.** Configure PE–CE eBGP inside `router bgp 65000 vrf cust-a` on `pe1` (neighbor `10.0.11.1`, AS 65100) and `pe2` (neighbor `10.0.12.1`, AS 65100):

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 bgp router-id 10.255.0.1
 no bgp ebgp-requires-policy
 neighbor 10.0.11.1 remote-as 65100
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 vrf cust-a
      neighbor 10.0.11.1 remote-as 65100
      neighbor 10.0.11.1 activate
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 bgp router-id 10.255.0.3
 no bgp ebgp-requires-policy
 neighbor 10.0.12.1 remote-as 65100
exit
end
```

Verify the VRF BGP sessions and compare the global RIB against the VRF RIB on `pe1`:

```on:pe1
show bgp vrf cust-a summary
show ip route vrf cust-a
show ip route
```

`show ip route vrf cust-a` shows `192.168.1.0/24` and `10.255.0.4/32` learned via `10.0.11.1` on `eth2`, while `show ip route` (VRF `default`) contains zero customer routes:

```text
IPv4 unicast VRF cust-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1
C>* 10.0.11.0/31 is directly connected, eth2, weight 1
B>* 10.255.0.4/32 [20/0] via 10.0.11.1, eth2, weight 1
B>* 192.168.1.0/24 [20/0] via 10.0.11.1, eth2, weight 1
```

### What happened

FRR bound `router bgp 65000 vrf cust-a` to Linux VRF device `cust-a` (table `100`), accepted `ce1`'s eBGP session over `eth2`, and installed `192.168.1.0/24` strictly into table `100`. Meanwhile `pe1`'s `ipv4 vpn` table is still empty because we have not yet told FRR how to tag and export VRF `cust-a` routes into MP-BGP VPNv4.

> **Think about it:** Why did we add `ip route add table 100 unreachable default metric 4278198272` when creating the Linux VRF? What happens in the Linux Internet Protocol version 4 (IPv4) routing rule chain (`ip rule show`) if a VRF table has no matching route and no fallback unreachable entry?

```quiz
question: "Why does each Linux VRF table get an `unreachable default` route?"
choices:
  - text: "To make the VRF show up in `ip vrf`"
    why: "The VRF device exists without it; the route is about lookups."
  - text: "So that a lookup miss in the VRF ends there, instead of falling through the `ip rule` chain to the main table"
    correct: true
    why: "Without it, a customer packet with no VRF route could be routed by the provider's global table."
  - text: "To give the customer Internet access"
    why: "It does the opposite: it drops anything the VRF has no route for."
```

```quiz
question: "After Task 1, why is pe1's `ipv4 vpn` table still empty?"
choices:
  - text: "Because the eBGP session to ce1 is down"
    why: "The session is up and 192.168.1.0/24 is in table 100."
  - text: "Because VRF cust-a has no RD, RT or export to VPNv4 configured yet"
    correct: true
    why: "Routes only leave a VRF into VPNv4 once the VRF is told how to label and tag them; that is the next lab."
  - text: "Because p1 filters VPN routes"
    why: "p1 has no BGP; it can't filter anything BGP carries."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-vrf-pe-ce
```

## Security lens

- Without `maximum-prefix` limits on PE–CE eBGP sessions, a misconfigured or compromised CE (`ce1`) can flood a huge number of prefixes (a leaked full Internet table, say) into VRF `cust-a`, exhausting PE memory and impacting every other tenant sharing the PE.
- On Linux, omitting the `unreachable default` fallback route in table `100` lets a lookup miss in VRF `cust-a` fall through into the global `main` table — leaking customer traffic onto core infrastructure links.
- Notice it: `show bgp vrf cust-a summary` tracks received prefix counts (`PfxRcd`), and `ip route show table 100` confirms the `unreachable default` guard is present.
- Stop it: enforce `neighbor <ce> maximum-prefix`, inbound prefix-list filters (RFC 8212), BGP Transmission Control Protocol (TCP) authentication, and always install the VRF unreachable default route on Linux.

## Further consideration

1. **VRF vs Virtual LAN (VLAN) isolation:** How does a Layer 3 VRF differ from a Layer 2 VLAN on a switch, and why do multi-tenant PEs often pair a customer 802.1Q subinterface with a VRF?
2. **PE–CE protocol choices:** Here Customer A runs eBGP with `pe1` and `pe2`. What changes operationally when a customer asks to run Open Shortest Path First (OSPF) on the PE–CE link instead (which you will build in `mpls-l3vpn-pe-ce-ospf`)?

## Reference

- [RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364#section-3): Virtual Routing and Forwarding (VRF) tables and PE–CE routing
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): default eBGP route propagation behaviour without policies
- [Linux kernel VRF documentation](https://www.kernel.org/doc/html/latest/networking/vrf.html): Linux VRF master devices, `l3mdev`, and the `unreachable default` fallback rule
- [FRR 10.4 BGP VRF documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `router bgp <asn> vrf <name>`
- [Linux VRF documentation](https://docs.kernel.org/networking/vrf.html): `unreachable default metric 4278198272`, the l3mdev rule
- [Linux net/core/fib_rules.c](https://github.com/torvalds/linux/blob/v6.8/net/core/fib_rules.c): a miss in one table moves on to the next rule
- [FRR source zebra/rt_netlink.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.c): distance = metric >> 24, metric = low 24 bits