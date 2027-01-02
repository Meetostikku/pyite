# Overlapping customer prefixes on a shared PE

## Introduction

**What this lab is about.** Two customers of one provider can use exactly the same addresses, here `192.168.1.0/24`, on the same Provider Edge (PE) router. Such overlap is ordinary. Any company may use the private address blocks without asking anyone, and they are unique only inside that company ([Request for Comments (RFC) 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)). A provider can't expect all its customers to renumber, so the network has to cope.

**Where it came from.** Keeping such customers apart was one of the two problems the Layer 3 Virtual Private Network (L3VPN) design set out to solve; `mpls-reading-l3vpn-architecture` tells that story, from RFC 2547 in 1999 to RFC 4364. The private blocks themselves date from RFC 1918, published in February 1996. RFC 4364's answer is to keep each customer's routes in their own table and to make identical prefixes distinct in the Border Gateway Protocol (BGP), without changing how BGP picks its best routes ([RFC 4364 §4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4)).

**Where this lab fits.** This is the first of four labs in the `mpls-l3vpn-topologies` series of the Multiprotocol Label Switching (MPLS) module, after the reading `mpls-reading-vpn-topologies-and-ops`. It starts with the plainest policy, one VPN per customer, with two customers on one address block. The next labs bend the Route Target lists into other shapes: `mpls-l3vpn-topologies-hub-and-spoke`, `mpls-l3vpn-topologies-shared-services` and `mpls-l3vpn-topologies-extranet-overlap`.

## Before you start

- `mpls-l3vpn-as-override-dataplane`: per-customer routing tables, Route Distinguishers, Route Targets and two-label forwarding, with the outer label removed one hop before the edge (penultimate hop popping).

## Scenario

A service provider (**Autonomous System (AS) 65000**) has three Provider Edge (PE) routers: `pe1`, `pe2` and `pe3`. They connect through one core Label Switching Router (LSR), `p1`. `p1` runs no Border Gateway Protocol (BGP) at all: it only switches labels.

Everything below the customer layer already works:

- Level 2 Intermediate System to Intermediate System (IS-IS) routing in the core.
- The Label Distribution Protocol (LDP), with `ordered-control` and `host-routes`.
- A full mesh of Multiprotocol BGP (MP-BGP) sessions between the three PEs, carrying VPN-IPv4 (VPNv4) routes.
- The Linux Virtual Routing and Forwarding (VRF) devices on each PE.

On `pe1`, two tenants use the very same addresses. Tenant **`corp`** (`h1` on `eth2`) and tenant **`cust-b`** (`h3` on `eth3`) both have `192.168.1.0/24`, and both hosts are `192.168.1.10`. In this lab you bring up **`cust-b`** end to end and leave `corp` untouched.

| Node | Role | Loopback (`lo`) | Interfaces (VRF) |
|------|------|-----------------|------------------|
| `h1` | Corp Spoke 1 (overlap) | — | `eth1` `192.168.1.10/24` → `pe1` (`corp`) |
| `h3` | Cust-B Site 1 (overlap) | — | `eth1` `192.168.1.10/24` → `pe1` (`cust-b`) |
| `pe1` | Provider Edge 1 | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1`, `eth2` `192.168.1.1/24` (`corp`), `eth3` `192.168.1.1/24` (`cust-b`) |
| `pe2` | Provider Edge 2 | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth3` `192.168.20.1/24` (`cust-b`) |
| `h4` | Cust-B Site 2 | — | `eth1` `192.168.20.10/24` → `pe2` (`cust-b`) |

## Concepts for this lab

For the full background on multi-tenant Layer 3 Virtual Private Network (L3VPN) isolation, read `mpls-reading-vpn-topologies-and-ops`. Everything you need for this lab is taught here.

### Three layers isolating overlapping prefixes

**The problem.** Two tenants on `pe1` both use `192.168.1.0/24`. One router has to keep them apart in three places: in its own forwarding, in BGP, and when a packet comes back from the core. Each place has its own tool (RFC 4364 §3–§5):

1. **On the PE: one VRF per customer.** Each customer interface belongs to its own Linux VRF device, with its own routing table: `corp` is table `100`, `cust-b` is table `200`. Each table ends in an `unreachable default` route with a high metric. A lookup that finds nothing hits that route, so it never falls through into the main table.
2. **In BGP: a Route Distinguisher (RD) per VRF.** All VRFs export into one shared BGP table of VPN routes. BGP would see two identical `192.168.1.0/24`s there, so each VRF puts its own 8-byte RD in front: `10.255.0.1:100` for `corp`, `10.255.0.1:200` for `cust-b`. The result is two different 12-byte VPN-Internet Protocol version 4 (VPN-IPv4) prefixes, and BGP keeps both.
3. **On the way back: a Virtual Private Network (VPN) label per VRF.** FRRouting (FRR) gives each VRF its own 20-bit Multiprotocol Label Switching (MPLS) label when you configure `label vpn export auto`. Packets from the core arrive carrying that label, and the label alone picks the VRF on `pe1`. The numbers are chosen at run time: in our runs `cust-b` got `144`.

One more tag travels with each route in BGP, the **Route Target (RT)**. It says which VRFs may import the route ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)).

Why not leave BGP alone and let it carry the plain prefixes? Because BGP's job is to pick one best route per prefix. It could install only one of the two, and the other customer's network would become unreachable ([RFC 4364 §4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4)). The RD avoids that without changing how BGP decides. The VPN-IPv4 routes are a separate address family, and with different RDs BGP never compares the two customers' routes at all.

The cost is one more number that must be right. An RD carries no meaning of its own. It doesn't say who owns the route or who may receive it ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)), and BGP compares RDs only as part of the prefix, so it can't warn you when two VRFs share one by mistake. The what-if at the end of this lab shows how quiet that failure is.

The label has a trade-off too. One label per VRF is FRR's default ([FRR user guide](https://docs.frrouting.org/en/latest/bgp.html#clicmd-label-vpn-export-allocation-mode-per-vrf-per-nexthop)) and uses few labels. In exchange, the egress PE must look up the packet's destination address in that VRF to find the outgoing circuit ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)).

In this lab only `cust-b` gets a BGP instance; `corp` gets its own (RD `10.255.0.1:100`) in the next lab of the series.

Follow a reply from `h4` to `192.168.1.10` to see all three layers at work:

1. `pe2` looks up `192.168.1.10` in its `cust-b` table. The only `192.168.1.0/24` there is the one imported with RT `65000:200`, from RD `10.255.0.1:200`: `cust-b`'s, never `corp`'s, because `pe2`'s `cust-b` doesn't import `corp`'s RT.
2. `pe2` pushes the VPN label that came with that route (`cust-b`'s label on `pe1`) and the LDP label towards `pe1`.
3. `p1` pops the LDP label (penultimate hop popping); `pe1` receives only the VPN label.
4. `pe1`'s kernel MPLS table maps that label to the VRF device `cust-b`, so the IPv4 lookup happens in table `200`, which sends the packet out of `eth3` to `h3`. `h1` on `eth2` never sees it.

Each tool did one job. The RD let both routes exist in BGP. The RT chose which one `pe2` imported (step 1). The label chose the VRF (step 4). The split is deliberate: a route can have only one RD but several RTs, and the RFC says BGP scales better with one route carrying several attributes than with several routes ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). The next labs in the series use exactly that.

Once both VRFs export (from the next lab on), the shared BGP table holds two routes for the same customer prefix:

```mermaid
flowchart LR
  c1["pe1 VRF corp<br/>192.168.1.0/24"] -->|"RD 10.255.0.1:100<br/>RT 65000:101 · corp's label"| bgp["MP-BGP<br/>VPNv4 table"]
  c2["pe1 VRF cust-b<br/>192.168.1.0/24"] -->|"RD 10.255.0.1:200<br/>RT 65000:200 · cust-b's label"| bgp
```

The RD is the first 8 bytes of every VPN-IPv4 address BGP carries. `10.255.0.1:200` is a Type 1 RD,
an IP address and a 2-byte number:

```figure
type: header
title: "VPN-IPv4 address: cust-b's 192.168.1.0 from pe1"
note: "Layout from RFC 4364 §4.2."
fields:
  - {name: RD Type, bits: 16, value: 1, about: "Type 1: an IPv4 address and a 2-byte number follow"}
  - {name: Administrator, bits: 32, value: 10.255.0.1, about: "pe1's loopback"}
  - {name: Assigned Number, short: Number, bits: 16, value: 200, highlight: true, about: "Chosen per VRF on pe1: 200 for cust-b, 100 for corp"}
  - {name: IPv4 prefix, bits: 32, value: 192.168.1.0, about: "The customer's own address, identical in both VRFs"}
```

Why give an RD a structure if BGP ignores it? So that each provider can hand out its own RDs without clashing with another provider's: the administrator part is a number that provider already owns ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)). Using the PE's loopback, as here, also makes it easy to see where a route came from (a convention, not a requirement). The RFC strongly discourages private addresses in that field ([RFC 4364 §4.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2)). This lab uses a private loopback anyway, so a real provider would use an address it owns instead.

```show
title: "Two 192.168.1.0/24s on one PE, kept apart three ways"
text: "Simulated, with this series' values. corp's export (RD 10.255.0.1:100) starts in the next lab; in this lab only cust-b exports."
simulate:
  - caption: "Local: h1 (corp) and h3 (cust-b) both use 192.168.1.10. They arrive on eth2 and eth3, which belong to different VRFs, so each lookup happens in its own table (100 or 200)."
    send:
      - {from: h1, to: pe1, label: "192.168.1.10 (corp)", color: "#e8590c", pdu: {proto: IPv4, source address: 192.168.1.10, ingress: "eth2 (VRF corp)"}}
      - {from: h3, to: pe1, label: "192.168.1.10 (cust-b)", color: "#c2255c", pdu: {proto: IPv4, source address: 192.168.1.10, ingress: "eth3 (VRF cust-b)"}}
  - caption: "In BGP: both VRFs export 192.168.1.0/24, with RDs 10.255.0.1:100 and 10.255.0.1:200. They are two different VPNv4 prefixes, so neither replaces the other."
    send:
      - {path: [pe1, p1, pe2], label: "VPNv4 :200:192.168.1.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:200", NLRI: 192.168.1.0/24, RT: "65000:200", label: "cust-b's"}, tag: [RD, RT]}
  - caption: "On the way back: pe2's cust-b sends h4's reply with pe1's cust-b VPN label. pe1 pops it into VRF cust-b, never into corp, although the destination address exists in both."
    send:
      - {path: [pe2, p1, pe1], label: "[cust-b label] reply", color: "#c2255c", pdu: {proto: MPLS + IPv4, VPN label: "pe1's cust-b label", destination: 192.168.1.10}}
      - {from: pe1, to: h3, label: "reply", color: "#c2255c"}
```

<details class="deeper"><summary>Going deeper: Linux multi-VRF identical IP support</summary>

How can one Linux router hold `192.168.1.1/24` on two interfaces at once? Every piece of state that would clash is scoped by the VRF:

- **Addresses** belong to devices, and each device's connected route goes into its VRF's table (`100` or `200`), not the main table.
- **Neighbor entries** (learned by the Address Resolution Protocol (ARP)) are kept per device: `192.168.1.10` on `eth2` (`h1`'s Media Access Control (MAC) address) and `192.168.1.10` on `eth3` (`h3`'s) are two separate entries.
- **Sockets** can be bound to a VRF. That's why a command run on `pe1` itself must say which VRF it means (`ip vrf exec cust-b ping …`): a plain `ping 192.168.1.10` from `pe1` uses the main table, which has no such route.

`ip -f mpls route` shows one MPLS entry per VRF label, each pointing at its VRF device (`dev corp`, `dev cust-b`).

The kernel documentation names multi-tenancy, where each tenant has its own routing table and default gateway, as a use case for VRF devices. It also explains the odd-looking default route that ends each table. The metric is set very high so that any default route from a routing daemon wins over it. FRR reads that kernel metric as administrative distance 255 with metric 8192 ([Linux kernel, VRF](https://docs.kernel.org/networking/vrf.html)). So the "unreachable" entry is a safety net: it matters only when nothing better exists.

</details>

## Bring up cust-b next to corp

On `pe1`, both `eth2` (`corp`) and `eth3` (`cust-b`) already carry `192.168.1.1/24`. You give `vrf cust-b` a BGP instance with RD `10.255.0.1:200` and one RT, `65000:200`, for both import and export (a *symmetric* RT). That connects `h3` to `h4` across the backbone without touching `h1`, the other `192.168.1.10`, in `corp`.

```show
title: Overlapping 192.168.1.0/24 isolated by RD and RT
text: Step through Task 1. pe1 exports cust-b's 192.168.1.0/24 with RD 10.255.0.1:200 and RT 65000:200, so only cust-b's VRF on pe2 imports it.
simulate:
  - caption: pe1 has two 192.168.1.0/24s, one in corp and one in cust-b. cust-b's gets the RD 10.255.0.1:200, so in BGP it is a different route from corp's, and the RT 65000:200, which only cust-b's VRFs import.
    send:
      - {path: [pe1, p1, pe2], label: "VPNv4 10.255.0.1:200:192.168.1.0/24 RT:65000:200", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:200", NLRI: 192.168.1.0/24, RT: "65000:200"}, tag: [RD, RT]}
  - caption: pe2 exports cust-b's site 2, 192.168.20.0/24, with RD 10.255.0.3:200 and the same RT. pe1 imports it into cust-b only; corp never sees it.
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 10.255.0.3:200:192.168.20.0/24 RT:65000:200", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:200", NLRI: 192.168.20.0/24, RT: "65000:200"}, tag: [RD, RT]}
  - caption: h3 pings h4. It arrives on pe1's eth3, so pe1 looks it up in cust-b, finds 192.168.20.0/24 and sends it across the core with cust-b's VPN label.
    send:
      - {path: [h3, pe1, p1, pe2, h4], label: "Cust-B ICMP 192.168.1.10 → 192.168.20.10", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.20.10, VRF on pe1: cust-b}, tag: [VRF on pe1]}
```

**Predict:** On `pe1`, check `ip -br addr` (`eth2` and `eth3` both have `192.168.1.1/24`). After Task 1 enables `cust-b` with `RT 65000:200`, will `h1` (`192.168.1.10` in `corp`) be able to ping `h4` (`192.168.20.10` in `cust-b`), or only `h3`?

**Task 1.** Configure any-to-any L3VPN export/import for **`cust-b`** (`RT 65000:200`) on `pe1` (RD `10.255.0.1:200`) and `pe2` (RD `10.255.0.3:200`):

```on:pe1
configure terminal
router bgp 65000 vrf cust-b
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.1:200
  rt vpn both 65000:200
  export vpn
  import vpn
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition cust-b
     rd 10.255.0.1:200
     address-family ipv4
      route-target export 65000:200
      route-target import 65000:200
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-b
 bgp router-id 10.255.0.3
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.3:200
  rt vpn both 65000:200
  export vpn
  import vpn
 exit-address-family
exit
end
```

Verify `cust-b`'s VPNv4 route on `pe1` and ping `h4` from `h3` (or run **Ping Cust-B S1 → S2** in **Tests**):

```on:pe1
show bgp ipv4 vpn 192.168.1.0/24
show ip route vrf cust-b
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all 192.168.1.0/24
    show ip route vrf cust-b
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 192.168.1.0/24
    show router 200 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```bash on:h3
ping -c 3 192.168.20.10
```

### What happened

`pe1` exported `192.168.1.0/24` from VRF `cust-b` with three things attached: RD `10.255.0.1:200`, RT `65000:200`, and a per-VRF label of its own (`144 BGP cust-b` in `show mpls table` on `pe1`). `corp` has no BGP instance yet, so nothing of `corp`'s reaches the VPNv4 table. `pe2`'s `vrf cust-b` matched `RT:65000:200` and installed `192.168.1.0/24` with a two-label stack that ends in `pe1`'s `cust-b` label. Meanwhile `pe1`'s `vrf corp` (`h1`, also `192.168.1.10`) stayed completely isolated.

Here is that route on `pe1`, and the label that goes with it:

```on:pe1
show bgp ipv4 vpn 192.168.1.0/24
show mpls table
```

```text
BGP routing table entry for 10.255.0.1:200:192.168.1.0/24, version 1
Paths: (1 available, best #1)
  Advertised to peers:
  10.255.0.3 10.255.0.4
  Local
    0.0.0.0 from 0.0.0.0 (10.255.0.1) vrf cust-b(3) announce-nh-self
      Origin incomplete, metric 0, weight 32768, valid, sourced, local, best (First path received)
      Extended Community: RT:65000:200
      Remote label: 144
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
 16             LDP   10.0.1.1  implicit-null
 17             LDP   10.0.1.1  17
 18             LDP   10.0.1.1  18
 144            BGP   cust-b    -
```

(Some lines cut.) The entry's key is the whole VPN-IPv4 prefix, RD first: `10.255.0.1:200:192.168.1.0/24`.
`vrf cust-b(3)` says which VRF it came from, `RT:65000:200` is what `pe2` and `pe3` import on, and
`Remote label: 144` is the label `pe1` asks everyone to put on packets for it.

In `pe1`'s MPLS
table, inbound label `144` has no outbound label: it points at the VRF `cust-b` itself. The kernel
holds the same as `144 dev cust-b proto bgp` in `ip -f mpls route`. Label values are allocated
per run and per router. In our run `pe2` also picked `144` for its own `cust-b`. That is a
coincidence: each PE's labels mean something only to that PE.

`pe2` installs the route with both labels, the LDP label towards `pe1` outside the VPN label:

```on:pe2
show ip route vrf cust-b
```

```text
B>  192.168.1.0/24 [200/0] via 10.255.0.1 (vrf default) (recursive), label 144, weight 1, 00:00:16
  *                          via 10.0.2.0, eth1 (vrf default), label 16/144, weight 1, 00:00:16
C>* 192.168.20.0/24 is directly connected, eth3, weight 1, 00:00:55
```

A capture on the core links during `h3`'s ping shows the stack shrink on the way:

```text
pe1 eth1 → p1 (request):  MPLS (label 17, tc 0, ttl 63) (label 144, tc 0, [S], ttl 63) 192.168.1.10 > 192.168.20.10: ICMP echo request
p1 → pe2 eth1 (request):  MPLS (label 144, tc 0, [S], ttl 63) 192.168.1.10 > 192.168.20.10: ICMP echo request
pe2 eth1 → p1 (reply):    MPLS (label 16, tc 0, ttl 63) (label 144, tc 0, [S], ttl 63) 192.168.20.10 > 192.168.1.10: ICMP echo reply
p1 → pe1 eth1 (reply):    MPLS (label 144, tc 0, [S], ttl 63) 192.168.20.10 > 192.168.1.10: ICMP echo reply
```

`[S]` marks the bottom of the stack. `p1` popped the outer LDP label (penultimate hop popping), so
each PE received only its own VPN label, `144`, and its MPLS table sent the packet into `cust-b`.

```figure
type: stack
title: h4's reply to 192.168.1.10, hop by hop
layers:
  - {name: LDP label, bytes: 4}
  - {name: VPN label, bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "h4 → pe2", values: {IPv4: "→ 192.168.1.10"}, drop: [LDP label, VPN label]}
  - {at: "pe2 → p1", values: {LDP label: "16", VPN label: "144 (pe1 cust-b)", IPv4: "→ 192.168.1.10"}}
  - {at: "p1 → pe1", values: {VPN label: "144 (pe1 cust-b)", IPv4: "→ 192.168.1.10"}, drop: [LDP label]}
  - {at: "pe1 → h3", values: {IPv4: "→ 192.168.1.10"}, drop: [LDP label, VPN label]}
```

`h1`, the other `192.168.1.10`, gets nowhere: `ping 192.168.20.10` from `h1` prints
`From 192.168.1.1 icmp_seq=1 Destination Host Unreachable`. `corp` has no route to
`192.168.20.0/24`, so the lookup in table `100` falls to its `unreachable default`. `pe1`
answers with an Internet Control Message Protocol (ICMP) error instead of leaking the packet into the main table.

```show
title: h3's ping on the pe1–p1 link
text: Live. Ping h4 from h3 while the card is active; requests leave with two labels, replies arrive with one.
live:
  link: pe1:eth1
  filter: mpls
  label: "MPLS · VPN 144"
  color: "#e8590c"
```

**What if both VRFs used the same RD?** Give `corp` a BGP instance on `pe1` with `cust-b`'s RD
but its own RT, as an operator copying a config block might:

```on:pe1
configure terminal
router bgp 65000 vrf corp
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.1:200
  rt vpn both 65000:101
  export vpn
  import vpn
 exit-address-family
end
show bgp ipv4 vpn 192.168.1.0/24
```

```text
BGP routing table entry for 10.255.0.1:200:192.168.1.0/24, version 2
Paths: (2 available, best #1)
  Advertised to peers:
  10.255.0.3 10.255.0.4
  Local
    0.0.0.0 from 0.0.0.0 (10.255.0.1) vrf cust-b(3) announce-nh-self
      Origin incomplete, metric 0, weight 32768, valid, sourced, local, multipath, best (Locally configured route)
      Extended Community: RT:65000:200
      Remote label: 144
  Local
    0.0.0.0 from 0.0.0.0 (10.255.0.1) vrf corp(2) announce-nh-self
      Origin incomplete, metric 0, weight 32768, valid, sourced, local, multipath
      Extended Community: RT:65000:101
      Remote label: 145
```

If the `show` still lists `1 available`, `corp`'s export hadn't happened yet when it ran; run it again a second later. The VRF ids in brackets vary per run.

One prefix, two paths. `corp`'s route now has the same 12-byte key as `cust-b`'s, so BGP treats
them as two ways to reach one destination and picks a best. Only the best is advertised (RFC 4271
§9.1.3). So `pe2` and `pe3` hear `cust-b`'s path and nothing of `corp`'s: `show bgp ipv4 vpn
192.168.1.0/24` on `pe2` lists `1 available`, with `RT:65000:200` and label `144`. `corp` got its
own label (`145`) and a different RT, but neither helps: its route never leaves `pe1`.

Which path
wins is down to the tie-break; in our run it was `cust-b`'s. Remove the instance again
(`no router bgp 65000 vrf corp` in `configure terminal`) before you check the lab.

```quiz
question: "What would happen if corp and cust-b on pe1 exported 192.168.1.0/24 with the same RD?"
choices:
  - text: "Nothing; the RTs still keep them apart"
    why: "RTs act on import. With one RD, BGP sees one prefix and keeps only one best path, so one customer's route disappears."
  - text: "BGP would treat them as the same VPNv4 prefix, and one route would hide the other"
    correct: true
    why: "The RD is what makes overlapping prefixes unique in BGP; with the same RD, best-path selection picks one."
  - text: "The VRFs would merge"
    why: "The VRFs stay separate on pe1; the problem is only in the shared VPNv4 table."
```

```quiz
question: "When a reply arrives at pe1 for 192.168.1.10, what tells pe1 which VRF to use?"
choices:
  - text: "The destination IP address"
    why: "192.168.1.10 exists in both VRFs; the address alone can't decide."
  - text: "The VPN label, which pe1 allocated per VRF"
    correct: true
    why: "pe1 advertised a different label for each VRF; the label on the packet picks the table."
  - text: "The RD in the packet"
    why: "RDs exist only in BGP; packets carry labels, not RDs."
```

## Summary

- Private addresses are unique only inside one company, so a provider must expect customers whose prefixes overlap.
- Overlap is handled in three places: a VRF per customer on the PE, a Route Distinguisher (RD) per VRF in BGP, and a VPN label per VRF for packets coming back from the core.
- Without an RD, BGP would keep one best route for the shared prefix, and the other customer's network would become unreachable.
- The RD keeps routes distinct, the Route Target (RT) chooses who imports them, and the label chooses the VRF on arrival.
- An RD carries no meaning, so BGP can't warn you when two VRFs share one by mistake.
- You brought up one tenant next to another with the same prefix and the same host address. Its two sites reached each other, and the other tenant's host got an error from its own gateway.
- When you gave both VRFs the same RD, BGP saw one prefix with two paths and advertised only the best, so one tenant's route never left the PE.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Overlapping prefixes | The same customer prefix used by two tenants on one provider network | Three layers isolating overlapping prefixes |
| VRF | A routing table per customer on the PE, chosen by the incoming interface | Three layers isolating overlapping prefixes |
| Route Distinguisher (RD) | Eight bytes in front of the prefix that make it unique in BGP | Three layers isolating overlapping prefixes |
| Type 1 RD | An RD made of an IPv4 address and a 2-byte number | Three layers isolating overlapping prefixes |
| Route Target (RT) | The tag that says which VRFs may import a route | Three layers isolating overlapping prefixes |
| VPN label | The label that alone picks the VRF when a packet comes back from the core | Three layers isolating overlapping prefixes |
| Unreachable default | The route that ends each VRF table, so a failed lookup never reaches the main table | Three layers isolating overlapping prefixes |
| Symmetric RT | One RT used for both import and export, which gives an any-to-any VPN | Bring up cust-b next to corp |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-topologies-overlapping-prefixes
```

## Security lens

- Assigning the same RD to two VRFs on the same PE causes BGP to treat their overlapping `192.168.1.0/24` prefixes as the same VPNv4 key: only one tenant's route is advertised, and the other tenant's site silently drops off the VPN.
- A misconfigured `rt vpn import 65000:200` inside VRF `corp` would let `h1` reach `cust-b`'s `h4` across tenant boundaries even though both tenants sit on separate interfaces.
- Notice it: `show bgp ipv4 vpn 192.168.1.0/24` shows each RD, RT, and remote label side by side, and `show ip route vrf cust-b` verifies which prefixes entered the VRF.
- Stop it: enforce unique `<PE-loopback>:<vrf-id>` RDs and unique per-tenant RTs through automated configuration validation.

## Further consideration

1. **RD collision across PEs vs on one PE:** Sharing an RD between two *different* customers on the *same* PE breaks at once. Why does sharing an RD between two PEs of the *same* customer only cause trouble once a route reflector is added?
2. **Symmetric RT scaling:** In an any-to-any VPN, every VRF imports and exports the same single RT (`65000:200`). What changes when a customer wants all branch-to-branch traffic forced through a central firewall (the next lab)?

## Reference

- [RFC 4364 §4.1–§4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): Overlapping address spaces, Route Distinguishers, and Route Targets
- [RFC 4364 §4.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2): RD Type 0, 1 and 2 encodings (the figure)
- [RFC 4364 §4, §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4): why BGP must not compare two customers' routes, and what an RD does and doesn't mean
- [RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): one RD but several RTs per route
- [RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3): private addresses need no coordination and are unique only within an enterprise; February 1996
- [Linux kernel documentation, Virtual Routing and Forwarding](https://docs.kernel.org/networking/vrf.html): VRF devices for multi-tenancy, the unreachable default route and its metric
- [RFC 4271 §9.1.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.3): only the selected best route is advertised (the same-RD what-if)
- Live output from this lab (FRR 10.4, Linux 6.8 MPLS): `show bgp ipv4 vpn`, `show mpls table`, `ip -f mpls route`, `pe2`'s VRF route, the label captures on the core links, and the same-RD what-if
- [RFC 4360 §4](https://www.rfc-editor.org/rfc/rfc4360.html#section-4): Route Target Extended Community (`0x0002`)
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): Multi-VRF `rd vpn export` and `rt vpn`, and one label per VRF as the default
