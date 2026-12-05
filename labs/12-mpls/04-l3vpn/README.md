# MPLS L3VPN

## Before you start

Finish `mpls-ldp` and `bgp-ibgp-route-reflection-route-reflection`; you should be comfortable with Label Distribution Protocol (LDP) loopback Label Switched Paths (LSPs), Penultimate Hop Popping (PHP), internal Border Gateway Protocol (iBGP) loopback peerings, and external BGP (eBGP) Autonomous System (AS) path loop prevention.

## Scenario

A service provider (**AS 65000**) runs a three-router Multiprotocol Label Switching (MPLS) backbone (`pe1 — p1 — pe2`) using Level 2 Intermediate System to Intermediate System (IS-IS) and LDP with `ordered-control` and `label local allocate host-routes`. Because LDP only allocates labels for `/32` loopbacks (`10.255.0.1/32`–`10.255.0.3/32`), core Label Switching Router (LSR) **p1** holds just three loopbacks in its Label Forwarding Information Base (LFIB) and runs **no BGP at all** — a true BGP-free core.

Customer A has two remote sites (`h1` behind Customer Edge (CE) router **ce1**, `h2` behind **ce2**) and, like most multi-site enterprises, uses the **same BGP Autonomous System Number (ASN) (`AS 65100`)** at both sites. Virtual Routing and Forwarding (VRF) `cust-a` (Linux routing table `100`) is already created on Provider Edge (PE) routers `pe1` and `pe2` with their CE-facing `eth2` interfaces bound to it, and both CEs already advertise their Local Area Networks (LANs) (`192.168.1.0/24` and `192.168.2.0/24`).

Your job: build the **Request for Comments (RFC) 4364 BGP/MPLS Layer 3 Virtual Private Network (L3VPN)** end to end. You will bring up Multiprotocol BGP (MP-BGP) Virtual Private Network version 4 (VPNv4) between `pe1` and `pe2`, connect PE–CE eBGP in VRF `cust-a`, configure Route Distinguishers, Route Targets, and VPN label export, solve the same-ASN loop block with `as-override`, and watch the **two-label MPLS stack** on the wire.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| h1 | Customer A Site 1 host | — | `eth1` 192.168.1.10/24 → ce1 |
| ce1 | Customer A Site 1 CE (AS 65100) | 10.255.0.4/32 | `eth1` 10.0.11.1/31 → pe1, `eth2` 192.168.1.1/24 → h1 |
| pe1 | Provider Edge 1 (AS 65000) | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → p1 (core), `eth2` 10.0.11.0/31 → ce1 (VRF `cust-a`) |
| p1 | Core LSR (BGP-free) | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → pe1, `eth2` 10.0.2.0/31 → pe2 |
| pe2 | Provider Edge 2 (AS 65000) | 10.255.0.3/32 | `eth1` 10.0.2.1/31 → p1 (core), `eth2` 10.0.12.0/31 → ce2 (VRF `cust-a`) |
| ce2 | Customer A Site 2 CE (AS 65100) | 10.255.0.5/32 | `eth1` 10.0.12.1/31 → pe2, `eth2` 192.168.2.1/24 → h2 |
| h2 | Customer A Site 2 host | — | `eth1` 192.168.2.10/24 → ce2 |

Connect with `labctl connect mpls-l3vpn pe1`, or click any node in the topology.

## Concepts for this lab

If you want the full background on BGP/MPLS L3VPN architecture before touching the routers, read `mpls-reading-l3vpn-architecture`. Everything you need to run and understand this lab is taught here.

### The BGP-free core and MP-BGP VPNv4

In an RFC 4364 **BGP/MPLS L3VPN**, core Label Switching Routers (`p1`) never run Border Gateway Protocol (BGP) and never see customer routes. Intermediate System to Intermediate System (IS-IS) and Label Distribution Protocol (LDP) (`label local allocate host-routes`) build Label Switched Paths (LSPs) strictly between `/32` Provider Edge (PE) loopbacks.

The PEs (`pe1` and `pe2`) open a multi-hop internal BGP (iBGP) session between their loopbacks using **Multiprotocol BGP (MP-BGP)** (Request for Comments (RFC) 4760) with **Address Family Identifier (AFI) 1 (Internet Protocol version 4 (IPv4)) / Subsequent Address Family Identifier (SAFI) 128 (MPLS-labeled VPN)** — known as **VPNv4**. When `pe2` advertises a customer prefix with BGP next hop `10.255.0.3`, `pe1` resolves `10.255.0.3` recursively onto `p1`'s LDP transport label.

### VRF isolation on Linux and FRR

A **Virtual Routing and Forwarding (VRF)** instance (RFC 4364 §3) gives each customer its own isolated Routing Information Base (RIB) and Forwarding Information Base (FIB) on the PE. On Linux, a VRF is a Layer 3 master device bound to a separate kernel routing table (here, `cust-a` uses table `100`) with `net.mpls.conf.cust-a.input=1` enabling MPLS label processing on the VRF device.

Because Linux's policy routing rules (`ip rule`) normally fall through to the global `main` table on a VRF lookup miss, every Linux VRF installs a high-metric `unreachable default` route (`metric 4278198272`) in its table to guarantee strict tenant isolation.

### Route Distinguishers, Route Targets, and VPN service labels

RFC 4364 separates **prefix uniqueness** from **import/export policy**, and adds a per-service MPLS label inside every VPNv4 `MP_REACH_NLRI` entry (RFC 4760 §4, RFC 8277 §2):

```figure
type: header
title: "VPNv4 route in MP_REACH_NLRI (RFC 4364 §4.3.4, RFC 8277 §2), as pe2 sends 192.168.2.0/24"
fields:
  - {name: "Length", bits: 8, value: 112, about: "length of everything after this byte, in bits: 24 label + 64 RD + prefix length"}
  - {name: "Label", bits: 20, value: 80, highlight: true, about: "VPN service label the egress PE uses to pick the VRF"}
  - {name: "Reserved", bits: 3, value: 0, short: Rsv, about: "reserved bits, sent as zero (the Traffic Class field in RFC 3107)"}
  - {name: "Bottom of Stack", bits: 1, value: 1, short: S, about: "1 because this is the last label"}
  - {name: "RD Type", bits: 16, value: 1, short: Type, about: "Route Distinguisher format; 1 means IPv4 address plus number"}
  - {name: "RD Value", bits: 48, value: "10.255.0.3:100", highlight: true, about: "Route Distinguisher: makes identical customer prefixes unique in BGP"}
  - {name: "IPv4 Prefix", bits: "0-32", value: "192.168.2.0/24", about: "customer prefix; only as many bits as the prefix length"}
```

- **Route Distinguisher (RD) (RFC 4364 §4.2):** An 8-byte value prepended to the 4-byte IPv4 prefix to create a **12-byte VPN-IPv4 Network Layer Reachability Information (NLRI)** prefix. RFC 4364 defines Type 0 (`2B-ASN:4B-num`), Type 1 (`4B-IPv4:2B-num`, best practice `<PE-loopback>:<vrf-id>` so a Route Reflector (RR) never hides dual-homed paths), and Type 2 (`4B-ASN:2B-num`). An RD only makes prefixes unique; it never controls which VRF imports a route.
- **Route Target (RT) (RFC 4360 §4, RFC 4364 §4.3.1):** An 8-byte BGP Extended Community (type `0x0002` for Two-Octet AS-Specific RT) attached to the route. A VRF stamps outgoing routes with its **export** RT list and imports any VPNv4 route carrying at least one RT on its **import** list.
- **VPN service label (RFC 8277 §2):** A 20-bit MPLS label advertised with the VPNv4 route. FRRouting (FRR)'s `label vpn export auto` allocates one **per-VRF** inbound label (such as `80`) and installs `80 dev cust-a proto bgp` in the egress PE's LFIB.

### The two-label stack and same-ASN customer sites

An L3VPN packet crossing the PE–P link carries **two** 4-byte MPLS headers (+8 bytes overhead): an **outer LDP transport label** (`S=0`) swapped/popped across the core, and an **inner VPN service label** (`S=1`) read only by the egress PE. Penultimate Hop Popping (PHP) on `p1` removes only the outer label, leaving the inner VPN label intact so `pe2` demultiplexes the packet directly into VRF `cust-a`.

When two customer sites share the same Autonomous System Number (ASN) (`AS 65100`), standard external BGP (eBGP) loop prevention (RFC 4271 §9) causes `ce1` to drop routes containing `65100` in `AS_PATH`. Providers resolve this on the PE with **`as-override`** (RFC 4364 §7), rewriting the customer's ASN to the provider's ASN (`65000 65100 → 65000 65000`) — paired with the **Site of Origin (SoO)** Route Origin Extended Community (RFC 4364 §7, RFC 4360 §5) when a site is dual-homed.

### Reading the `show` output in this lab

- **`show bgp ipv4 vpn summary`:** `State/PfxRcd` shows a state word (`Connect`, `Active`) while down, or a number (`0`, `2`, `4`) once `Established` (the count of received VPNv4 prefixes).
- **`show bgp ipv4 vpn detail`:** Displays the 12-byte VPNv4 prefix (`<RD>:<IPv4>`), `Extended Community: RT:65000:100`, `Remote label: 80` (the VPN service label allocated by the originating PE), and `Next Hop` (the far PE's `/32` loopback).
- **`show ip route vrf cust-a`:** `K>* 0.0.0.0/0 [255/8192] unreachable` is the Linux VRF fallback guard. A remote VPN route prints two lines: the recursive BGP next hop (`via 10.255.0.3 (vrf default) (recursive), label 80`) and the resolved FIB line (`via 10.0.1.1, eth1 (vrf default), label 17/80`, showing `[outer LDP / inner VPN]`).
- **`show mpls table` on `pe2`:** `80 BGP cust-a -` means inbound label `80` pops and delivers straight into VRF `cust-a`'s routing table.

## Part 1 — BGP-free core and MP-BGP VPNv4 peering

### The idea

Before BGP/MPLS L3VPNs (RFC 4364), connecting private enterprise sites meant building a full mesh of Layer 2 circuits (Frame Relay or Asynchronous Transfer Mode (ATM) Permanent Virtual Circuits (PVCs)) or Generic Routing Encapsulation (GRE) tunnels between every pair of sites. Adding a new site meant touching every existing site.

RFC 4364 replaces that mesh with a **peer-to-peer Virtual Private Network (VPN)**. Think of a shipping carrier: highway trucks (`p1`) only read the destination depot label (`pe2`), never the street address inside each customer's box; only the edge depots (`pe1` and `pe2`) know who lives behind them. The analogy stops at routing: edge routers still dynamically exchange customer prefixes with each other, while core routers never see them.

To exchange customer routes directly across the core, `pe1` and `pe2` open an iBGP session between their `/32` loopbacks (`10.255.0.1 ↔ 10.255.0.3`) using **MP-BGP** (RFC 4760) with **Address Family Identifier (AFI) 1 (Internet Protocol version 4 (IPv4)) / Subsequent Address Family Identifier (SAFI) 128 (MPLS-labeled VPN)**. Core router `p1` never runs BGP; it only label-switches packets between PE loopbacks using LDP.

```mermaid
flowchart LR
  pe1["pe1 (PE)<br/>MP-BGP VPNv4"] <-->|"LDP LSP (outer label)"| p1["p1 (Core LSR)<br/>No BGP · 3 loopbacks"]
  p1 <-->|"LDP LSP"| pe2["pe2 (PE)<br/>MP-BGP VPNv4"]
```

When `pe1` learns a VPNv4 route with BGP next hop `10.255.0.3`, it recurses `10.255.0.3` onto `p1`'s LDP transport label (`17`). Notice `no bgp default ipv4-unicast`: we turn off plain IPv4 unicast so this PE-to-PE session carries **only** `ipv4 vpn` routes.

```show
title: MP-BGP VPNv4 peering rides over the LDP loopback LSP
text: After Task 1, Live mode on pe1–p1 captures the BGP session (carried inside LDP transport label 17 across BGP-free p1).
live: {link: "pe1:eth1", filter: "mpls", label: "MPLS (BGP/VPNv4)", color: "#1c7ed6"}
simulate:
  - {path: [pe1, p1, pe2], label: "BGP Open (AFI 1 / SAFI 128)", at: 0, color: "#1c7ed6"}
  - {path: [pe2, p1, pe1], label: "BGP Open (AFI 1 / SAFI 128)", at: 1.2, color: "#1c7ed6"}
  - {path: [pe1, p1, pe2], label: "KEEPALIVE (Established)", at: 2.5, color: "#2b8a3e"}
```

**Predict:** Inspect `show mpls ldp ipv4 binding` on `pe1` and `show ip route` on `p1` before starting. How many prefixes does `p1` hold in its LFIB with `label local allocate host-routes` enabled, and will `p1` ever learn `192.168.1.0/24` or `192.168.2.0/24`?

**Task 1.** Configure iBGP AS 65000 on `pe1` and `pe2` with loopback peerings (`update-source lo`) and activate `address-family ipv4 vpn`:

```on:pe1
configure terminal
router bgp 65000
 bgp router-id 10.255.0.1
 no bgp default ipv4-unicast
 neighbor 10.255.0.3 remote-as 65000
 neighbor 10.255.0.3 update-source lo
 address-family ipv4 vpn
  neighbor 10.255.0.3 activate
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp router-id 10.255.0.1
     no bgp default ipv4-unicast
     neighbor 10.255.0.3 remote-as 65000
     neighbor 10.255.0.3 update-source Loopback0
     address-family vpnv4
      neighbor 10.255.0.3 activate
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
```

```on:pe2
configure terminal
router bgp 65000
 bgp router-id 10.255.0.3
 no bgp default ipv4-unicast
 neighbor 10.255.0.1 remote-as 65000
 neighbor 10.255.0.1 update-source lo
 address-family ipv4 vpn
  neighbor 10.255.0.1 activate
 exit-address-family
exit
end
```

Verify the MP-BGP VPNv4 session and negotiated capabilities on `pe1`:

```on:pe1
show bgp ipv4 vpn summary
show bgp neighbors 10.255.0.3
```

```vendors
ios-xe:
  cmd: show bgp vpnv4 unicast all summary
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: show router bgp summary family vpn-ipv4
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

In `show bgp ipv4 vpn summary`, `10.255.0.3` should show `State/PfxRcd` of `0` (Established, zero VPN prefixes exported yet), and `show bgp neighbors 10.255.0.3` confirms `IPv4 VPN: advertised and received` while `IPv4 Unicast` is not negotiated. Check `show ip route` on `p1` to confirm it holds only the core `/31` links and `/32` loopbacks.

### What happened

`pe1` and `pe2` brought up a multi-hop iBGP session between their `/32` loopbacks that crosses `p1` transparently inside LDP transport labels `17` and `16`. Because `no bgp default ipv4-unicast` was set, only AFI 1 / SAFI 128 (`ipv4 vpn`) was negotiated in the BGP Open Multiprotocol Extensions capability (RFC 4760 §8). `p1` knows nothing about BGP or customer networks.

> **Think about it:** In a real service provider with 200 PE routers, why wouldn't you build a full mesh of VPNv4 iBGP sessions between every pair of PEs? When you add a VPNv4 **Route Reflector (RR)** (like in `bgp-ibgp-route-reflection-route-reflection`), does the RR need to be in the MPLS data path or run LDP?

## Part 2 — VRF isolation and PE–CE eBGP

### The problem

One PE router serves dozens of customers at once, and almost every customer uses the same private subnets (`10.0.0.0/8`, `192.168.1.0/24`). If all customer routes landed in one shared routing table, customers would overwrite each other's routes and leak traffic across company boundaries.

### The fix: VRF tables

**VRF** (RFC 4364 §3) gives each customer its own isolated Routing Information Base (RIB) and Forwarding Information Base (FIB) on the PE. Think of an office building where each tenant has a locked mailroom and its own floor directory: two tenants can both have a "Room 101" without mail ever crossing between them.

On Linux and FRRouting (FRR), a VRF is a lightweight Layer 3 master device tied to its own kernel routing table (table `100` here):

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

That high-metric `unreachable default` route is a critical safety net: without it, a lookup miss in a Linux VRF falls through to the global routing table. On FRR, `router bgp 65000 vrf cust-a` runs a separate BGP instance inside that VRF so PE–CE eBGP routes install only into table `100` and never touch the provider's global table.

```show
title: PE–CE eBGP installs customer routes into VRF cust-a only
text: After Task 2, ce1 and ce2 advertise their LANs into each PE's local VRF cust-a, but routes do not cross the core yet because VPNv4 export/import is not enabled.
simulate:
  - {from: ce1, to: pe1, label: "eBGP UPDATE 192.168.1.0/24 (VRF cust-a)", at: 0, color: "#1c7ed6"}
  - {from: ce2, to: pe2, label: "eBGP UPDATE 192.168.2.0/24 (VRF cust-a)", at: 0.4, color: "#1c7ed6"}
```

**Predict:** After Task 2 brings up PE–CE eBGP in `cust-a` on both PEs, will `192.168.1.0/24` appear in `pe1`'s global table (`show ip route`), in `pe1`'s VRF table (`show ip route vrf cust-a`), or in `pe2`'s VRF table?

**Task 2.** Configure PE–CE eBGP inside `router bgp 65000 vrf cust-a` on `pe1` (neighbor `10.0.11.1`, AS 65100) and `pe2` (neighbor `10.0.12.1`, AS 65100):

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 bgp router-id 10.255.0.1
 no bgp ebgp-requires-policy
 neighbor 10.0.11.1 remote-as 65100
exit
end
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

> **Think about it:** Why did we add `ip route add table 100 unreachable default metric 4278198272` when creating the Linux VRF? What happens in the Linux IPv4 routing rule chain (`ip rule show`) if a VRF table has no matching route and no fallback unreachable entry?

## Part 3 — Route Distinguishers, Route Targets, and VPNv4 label export

### The idea

Once `pe1` and `pe2` learn customer routes locally, they need to send them across one shared MP-BGP session without colliding — and without leaking Customer A's routes into Customer B's VRF. RFC 4364 splits that into **two separate tools** that engineers often confuse:

- **Route Distinguisher (RD) — uniqueness only (RFC 4364 §4.1–§4.2):** An 8-byte value prepended to the 4-byte IPv4 prefix to form a **12-byte VPN-IPv4 Network Layer Reachability Information (NLRI)** prefix (for example, `10.255.0.3:100:192.168.2.0/24`). Even if two customers both use `192.168.1.0/24`, different RDs make them distinct keys in BGP so a Route Reflector never hides one behind the other. Best practice: **unique per PE per VRF** (`<loopback>:<vrf-id>`).
- **Route Target (RT) — import/export policy (RFC 4360, RFC 4364 §4.3):** An 8-byte BGP Extended Community (for example, `RT:65000:100`) attached to the route. Export RTs stamp outgoing routes; import RTs decide which remote routes enter a local VRF. Because a route can carry multiple RTs, you can build hub-and-spoke and shared-services topologies (`mpls-l3vpn-topologies`).

```mermaid
block-beta
  columns 3
  a["RD (8 bytes)<br/>10.255.0.3:100"] b["IPv4 Prefix (4 bytes)<br/>192.168.2.0/24"] c["VPN Label (20 bits)<br/>Label 80"]
  d["Extended Community: RT 65000:100 (controls VRF import)"]:3
```

| Field | Wire encoding | Job | In this lab |
|---|---|---|---|
| **RD** | 8-byte prefix + 4-byte IPv4 → 12-byte VPNv4 NLRI | Keeps overlapping prefixes unique in BGP | `10.255.0.1:100` (`pe1`), `10.255.0.3:100` (`pe2`) |
| **RT** | 8-byte BGP Extended Community (`0x0002`) | Controls which VRFs import/export a route | `65000:100` (both PEs) |

Each exported VPNv4 route also carries a **20-bit MPLS VPN service label** (RFC 8277 §2). In FRR, `label vpn export auto` allocates one **per-VRF** inbound MPLS label (such as `80`) and installs `80 dev cust-a proto bgp` in the egress PE's LFIB. When a packet arrives carrying label `80`, the egress PE pops `80` and does a single Internet Protocol (IP) lookup inside VRF `cust-a`.

```show
title: VRF export → MP-BGP VPNv4 UPDATE → remote VRF import
text: pe2 exports 192.168.2.0/24 with RD 10.255.0.3:100, RT 65000:100, and VPN label 80. pe1 matches RT 65000:100 and imports it into VRF cust-a, recursing onto LDP label 17.
simulate:
  - {path: [pe2, p1, pe1], label: "VPNv4 10.255.0.3:100:192.168.2.0/24 RT:65000:100 L80", at: 0, color: "#2b8a3e"}
  - {path: [pe1, p1, pe2], label: "VPNv4 10.255.0.1:100:192.168.1.0/24 RT:65000:100 L80", at: 1.4, color: "#2b8a3e"}
  - {from: pe1, to: ce1, label: "eBGP 192.168.2.0/24 AS_PATH [65000 65100] (DROPPED!)", at: 3.0, color: "#c92a2a"}
```

**Predict:** Once `pe1` and `pe2` exchange VPNv4 routes and install them in `vrf cust-a`, `pe1` will advertise `192.168.2.0/24` to `ce1` with `AS_PATH: 65000 65100`. Will `ce1` accept it, and will `h1` be able to ping `h2` yet? Why or why not?

**Task 3.** Under `router bgp 65000 vrf cust-a` `address-family ipv4 unicast`, configure unique per-PE RDs (`10.255.0.1:100` on `pe1`, `10.255.0.3:100` on `pe2`), shared Route Target `65000:100` (`rt vpn both 65000:100`), `label vpn export auto`, `export vpn`, and `import vpn`:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.255.0.1:100
  rt vpn both 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition cust-a
     rd 10.255.0.1:100
     address-family ipv4
      route-target export 65000:100
      route-target import 65000:100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.255.0.3:100
  rt vpn both 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

Inspect the VPNv4 BGP table, VRF `cust-a` RIB, and LFIB on `pe1` and `pe2`, then check `ce1`:

```on:pe1
show bgp ipv4 vpn detail
show ip route vrf cust-a
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show ip route vrf cust-a
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 detail
    show router 100 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:ce1
show bgp ipv4 unicast
```

On `pe1`, `show bgp ipv4 vpn detail` displays the 12-byte VPNv4 prefix (`10.255.0.3:100:192.168.2.0/24`), `Extended Community: RT:65000:100`, `Remote label: 80`, and `Next Hop 10.255.0.3`. Even better, `show ip route vrf cust-a` shows FRR recursing `10.255.0.3` onto LDP transport label `17` to build the **two-label stack `17/80`**:

```text
B>  192.168.2.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 80, weight 1
  *                          via 10.0.1.1, eth1 (vrf default), label 17/80, weight 1
```

On `pe2`, `show mpls table` confirms the inbound per-VRF label (`80 BGP cust-a`). Yet on `ce1`, `show bgp ipv4 unicast` **still does not contain `192.168.2.0/24`**!

### What happened

The VPNv4 control plane and PE MPLS label stack are completely up: `pe2` exported `192.168.2.0/24` with RD `10.255.0.3:100`, RT `65000:100`, and VPN label `80`; `pe1` matched `RT:65000:100`, imported it into VRF `cust-a`, and programmed `encap mpls 17/80` into Linux routing table `100`.

However, when `pe1` advertised `192.168.2.0/24` over eBGP to `ce1`, the `AS_PATH` was `65000 65100`. Because `ce1` itself is **AS 65100**, RFC 4271 §9 eBGP loop prevention rejected the Update immediately.

> **Think about it:** Suppose `pe1` and `pe2` had been configured with the *same* RD `65000:100` instead of unique per-PE RDs. Everything would still work in this two-PE lab — so when does sharing an RD across two PEs break? (Hint: imagine Site 1 is dual-homed to `pe1` and `pe3`, both peering with a Route Reflector.)

## Part 4 — Same-ASN sites (`as-override`) and the two-label data plane

### The problem and the fix

Enterprises almost always assign one private ASN (`AS 65100`) to every branch CE router. To stop eBGP from dropping routes that crossed the provider backbone, operators use one of two tools (RFC 4364 §7):

- **`as-override` (PE-side, provider-managed):** Before sending an eBGP Update to a CE in ASN `X`, the PE replaces every `X` in `AS_PATH` with the provider's own ASN (`65000`), turning `65000 65100` into `65000 65000`. The CE needs zero changes.
- **`allowas-in` (CE-side, customer-managed):** The CE relaxes loop detection to accept its own ASN up to `N` times. Providers prefer `as-override` because they control the PE (paired with BGP **Site of Origin (SoO)** when a site is dual-homed).

### The two-label MPLS data plane

Once both CEs accept each other's routes, trace a packet from `h1` to `h2` across the core (RFC 3032 §2.1, RFC 4364 §5):

```mermaid
block-beta
  columns 4
  a["pe1 → p1 (106 B):"] b["LDP 17 (S=0)"] c["VPN 80 (S=1)"] d["IPv4 192.168.2.10"]
  e["p1 → pe2 (102 B):"] f["(PHP popped 17)"] g["VPN 80 (S=1)"] h["IPv4 192.168.2.10"]
```

1. **`pe1` (Ingress PE):** Looks up `192.168.2.10` in VRF `cust-a`, pushes **inner VPN label `80` (`S=1`)** and **outer LDP transport label `17` (`S=0`)**, and sends a **106-byte** frame (`+8 bytes` of MPLS headers) to `p1`.
2. **`p1` (BGP-free P router):** Reads **only** top label `17`. Its LFIB maps `17 → implicit-null`, so `p1` pops only the outer label (PHP) and sends a **102-byte** single-label frame (`Label: 80, S=1`) to `pe2`. PHP never exposes the customer IP before VRF demultiplexing — VPN label `80` stays intact.
3. **`pe2` (Egress PE):** Pops label `80` (`80 dev cust-a proto bgp`), does one IPv4 lookup inside VRF `cust-a`, and sends plain IPv4 out `eth2` to `ce2` → `h2`.

```show
title: Two-label push at PE, outer-label PHP at P, and VRF demux at egress PE
text: "After Task 4, run Steady ping h1 → h2 in Tests and watch Live mode on p1–pe2: forward packets carry 1 label (80, after PHP) while return packets carry 2 labels (16/80)."
live: {link: "p1:eth2", filter: "mpls", label: "L3VPN MPLS", color: "#e8590c"}
simulate:
  - {from: h1, to: ce1, label: "IPv4 192.168.2.10", at: 0, color: "#e8590c"}
  - {from: ce1, to: pe1, label: "IPv4 192.168.2.10", at: 0.7, color: "#e8590c"}
  - {from: pe1, to: p1, label: "MPLS [17 (S=0) | 80 (S=1)]", at: 1.4, color: "#e8590c"}
  - {from: p1, to: pe2, label: "PHP pop 17 → MPLS [80 (S=1)]", at: 2.2, color: "#2b8a3e"}
  - {from: pe2, to: ce2, label: "Pop 80 → VRF cust-a IPv4", at: 3.0, color: "#2b8a3e"}
  - {from: ce2, to: h2, label: "IPv4 192.168.2.10", at: 3.7, color: "#2b8a3e"}
```

**Predict:** On the `p1–pe2` link during a ping from `h1` to `h2`, how many MPLS labels will appear on the Internet Control Message Protocol (ICMP) echo **request** (`p1 → pe2`) versus the ICMP echo **reply** (`pe2 → p1`), and what will the `S` (Bottom of Stack) bit be on each label?

**Task 4.** Enable `as-override` toward `ce1` on `pe1` and toward `ce2` on `pe2` inside `router bgp 65000 vrf cust-a`:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  neighbor 10.0.11.1 as-override
 exit-address-family
exit
end
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  neighbor 10.0.12.1 as-override
 exit-address-family
exit
end
```

Verify on `ce1` that `192.168.2.0/24` is now accepted with `AS_PATH` rewritten to `65000 65000`, and test connectivity from `h1`:

```on:ce1
show bgp ipv4 unicast
```

```bash on:h1
ping -c 4 192.168.2.10
```

Start **Steady ping h1 → h2 (30 s)** in **Tests** and open **Capture** on `p1–pe2` with the **MPLS** preset (`mpls`). Both directions appear side by side in a single capture:

```text
# Forward (p1 → pe2): 102 bytes — p1 popped outer LDP label 17 (PHP), leaving VPN label 80
Frame 1: 102 bytes on wire on interface eth2
MultiProtocol Label Switching Header, Label: 80, Exp: 0, S: 1, TTL: 61
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 192.168.2.10

# Return (pe2 → p1): 106 bytes — pe2 pushed outer LDP label 16 (S=0) + inner VPN label 80 (S=1)
Frame 2: 106 bytes on wire on interface eth2
MultiProtocol Label Switching Header, Label: 16, Exp: 0, S: 0, TTL: 62
MultiProtocol Label Switching Header, Label: 80, Exp: 0, S: 1, TTL: 62
Internet Protocol Version 4, Src: 192.168.2.10, Dst: 192.168.1.10
```

### What if an RT doesn't match?

Try it (exploration, not a graded task): change `pe1`'s import RT to a mismatched value (`65000:999`) and see how RD and RT behave differently:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  no rt vpn both 65000:100
  rt vpn export 65000:100
  rt vpn import 65000:999
 exit-address-family
exit
end
show bgp ipv4 vpn
show ip route vrf cust-a
```

`192.168.2.0/24` still sits in `show bgp ipv4 vpn`, yet it vanishes from `show ip route vrf cust-a` because its RT (`65000:100`) no longer matches `pe1`'s import RT. Restore `rt vpn both 65000:100` before running checks:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  no rt vpn import 65000:999
  rt vpn both 65000:100
 exit-address-family
exit
end
```

### What happened

Adding `as-override` caused `pe1` and `pe2` to rewrite `65100` → `65000` before advertising to each CE, so both CEs accepted the remote LAN with `AS_PATH 65000 65000`. In the data plane, `pe1` pushed `[17 | 80]`, `p1` popped outer label `17` via PHP without reading the inner IP header, and `pe2` popped VPN label `80` straight into Linux VRF `cust-a`.

Meanwhile `p1` still has zero customer routes and zero BGP configuration.

> **Think about it:** Suppose Customer A connects Site 1 (`ce1`) to **two** PEs (`pe1` and `pe3`) for redundancy, and both PEs run `as-override`. Trace what happens when `pe1` advertises `192.168.1.0/24` to `pe3`, and `pe3` rewrites `65100` to `65000` and advertises it back to `ce1`! How does the **SoO** extended community (RFC 4364 §7, RFC 4360 §5) stop that loop?

## Implementation notes

- **FRR per-VRF label allocation:** By default, `label vpn export auto` in FRR 10.4 allocates one inbound MPLS label **per VRF** (`80 dev cust-a proto bgp`), so `pe2` pops label `80` and performs an IP lookup in VRF `cust-a`'s kernel table (`100`). Commercial routers also support **per-CE** (per-next-hop) or **per-prefix** label allocation, which avoids the egress IP lookup at the cost of burning far more LFIB entries.
- **Linux VRF fallback trap:** Unlike dedicated router operating systems where a VRF is strictly isolated by default, Linux falls through to the `main` routing table on a VRF lookup miss unless a high-metric `unreachable default` route is installed in the VRF's table (as done here in table `100`).
- **FRR `frr.conf` block termination (`exit`):** In FRR 10.4, `router isis core` accepts an `mpls ldp-sync` subcommand; omitting `exit` before a top-level `mpls ldp` stanza causes FRR to interpret `mpls ldp` as `mpls ldp-sync` inside IS-IS. Always close FRR stanzas with explicit `exit`.
- **Two-label Maximum Transmission Unit (MTU) overhead:** Every L3VPN packet grows by **8 bytes** (two 4-byte MPLS shims) on PE–P links (`106 bytes` vs `98 bytes` for standard ICMP). If core links run a strict 1500-byte MTU without MPLS headroom, full-sized 1500-byte customer Transmission Control Protocol (TCP) segments with the Don't Fragment (DF) bit set (`DF=1`) will be dropped silently — a classic failure mode explored in `mpls-troubleshooting`.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn
```

## Further consideration

1. **Per-PE unique RD vs shared RD with Route Reflectors:** Why does sharing the same RD (`65000:100`) across two PEs serving a dual-homed customer site break BGP path diversity at a VPNv4 Route Reflector, and how does unique-RD-per-PE (`<loopback>:<vrf>`) interact with BGP Add-Path (RFC 7911) and BGP Prefix Independent Convergence (PIC) Edge?
2. **Per-VRF vs Per-CE vs Per-Prefix VPN label allocation:** FRR allocated one label (`80`) for all prefixes in VRF `cust-a`. When is per-VRF label allocation dangerous (e.g., an egress PE with an aggregate route or a backup path pointing back into the core), and why do large carriers often prefer per-CE (per-next-hop) label allocation?
3. **Route Target Constrain (RFC 4684):** In a 500-PE network with 2,000 VRFs, a Route Reflector normally reflects *every* VPNv4 route to *every* PE, and each PE discards 99% of them because their RTs don't match any local VRF. How does Route Target Constrain (AFI 1 / SAFI 132) push RT import filtering back to the Route Reflectors?
4. **Control-plane vs data-plane isolation:** An L3VPN isolates customer traffic in the control plane (VRFs + RTs) and data plane (unique VPN labels), yet all customers share the same core links and LDP transport labels. What happens if a misconfigured PE leaks a VPN label or a customer saturates a shared `pe1–p1` link, and what mechanisms mitigate blast radius?

## Reference

- [RFC 4364 §3–§5 & §7](https://www.rfc-editor.org/rfc/rfc4364#section-3): BGP/MPLS IP Virtual Private Networks — VRFs, VPN-IPv4 address family, RD encoding, Route Target import/export, MPLS two-label packet forwarding, and same-ASN PE–CE handling / Site of Origin (Parts 1–4)
- [RFC 4360 §4–§5](https://www.rfc-editor.org/rfc/rfc4360#section-4): BGP Extended Communities Attribute — Two-Octet AS-Specific Route Target (`0x0002`) and Route Origin / SoO (`0x0003`) (Parts 3–4)
- [RFC 4760 §3 & §8](https://www.rfc-editor.org/rfc/rfc4760#section-3): Multiprotocol Extensions for BGP-4 — `MP_REACH_NLRI` and capability negotiation (Part 1)
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277#section-2): Using BGP to Bind MPLS Labels to Address Prefixes — 24-bit label field encoding (obsoletes RFC 3107) (Part 3)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): MPLS Label Stack Encoding — Bottom-of-Stack (`S`) bit in multi-label stacks (Part 4)
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `address-family ipv4 vpn`, `rd vpn export`, `rt vpn`, `label vpn export auto`, `import vpn`/`export vpn`, and `as-override` (Parts 1–4)
