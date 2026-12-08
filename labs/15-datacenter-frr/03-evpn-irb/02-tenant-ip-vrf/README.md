# The tenant IP-VRF

## Scenario

`br10` (`192.168.10.1/24`) on `leaf1` and `br20` (`192.168.20.1/24`) on `leaf2` now carry the shared anycast gateway Media Access Control (MAC) address, and both hosts can already ping their gateways. But Linux put both gateway subnets into the **main** routing table, the same table that holds the fabric underlay. In this lab you create Tenant A's private Internet Protocol Virtual Routing and Forwarding (IP-VRF) table and move both gateways into it.

| Node | IP-VRF (Linux VRF device) | Kernel table | Attached Integrated Routing and Bridging (IRB) interface | Host |
|------|--------|--------|--------------|------|
| `leaf1` | `tenant-a` | `1001` | `br10` (`192.168.10.1/24`) | `h1` (`192.168.10.10/24`) |
| `leaf2` | `tenant-a` | `1001` | `br20` (`192.168.20.1/24`) | `h2` (`192.168.20.20/24`) |

## Concepts for this lab

In lab 1 you turned each leaf's bridge into a distributed anycast gateway (`dc-reading-evpn-irb-border` covers the full Ethernet Virtual Private Network (EVPN) routing architecture). Here you give its Layer 3 (L3) face a tenant **IP-VRF**.

### Isolating tenant routing from the underlay

Every leaf's main routing table belongs to the fabric underlay: the `10.0.x.x` links and the `10.255.0.x` VXLAN Tunnel Endpoint (VTEP) loopbacks. Leaving customer gateways there would let tenant servers reach fabric infrastructure addresses, and would stop two tenants from reusing overlapping RFC 1918 subnets on the same leaf.

An **IP-VRF** (Request for Comments (RFC) 9135 §3) gives one tenant its own Routing Information Base (RIB), Forwarding Information Base (FIB), and Address Resolution Protocol (ARP) neighbor table. Tenant A and Tenant B can both deploy `192.168.10.0/24` with gateway `192.168.10.1` on `leaf1` at the same time: each gets its own MAC-VRF bridge, its own gateway, and its own IP-VRF, so their routes and packets never cross unless an operator deliberately leaks routes or sends traffic through a firewall.

### How Linux builds a VRF

Linux has had VRFs since kernel 4.3, and they are built from three ordinary pieces:

1. A **VRF device**, here `tenant-a`, created with `ip link add tenant-a type vrf table 1001`. It is an interface like any other and names the routing table its members use.
2. A **routing table**, here number `1001`. Linux has many numbered tables; the main table is `254`.
3. **Enslaved interfaces.** `ip link set br10 master tenant-a` moves `br10` into the VRF. Its connected and local routes move from the main table to table `1001`; its address stays.

A policy rule that the kernel adds with the first VRF (`1000: from all lookup [l3mdev-table]`) sends every packet that arrived on a VRF member, or that a socket bound to the VRF sends, to that VRF's table. FRR's zebra reads the VRF device from the kernel, so `show vrf` and `show ip route vrf tenant-a` work without any FRR configuration.

```show
title: Enslaving br10 moves its routes, not its address
text: Simulated. ip link set br10 master tenant-a on leaf1.
tables:
  "main table (254)":
    columns: [prefix, via]
    rows:
      - [10.255.0.12/32, "eth1, eth2"]
      - [192.168.10.0/24, br10]
  "table 1001 (tenant-a)":
    columns: [prefix, via]
    rows: []
simulate:
  - caption: Before the move, the tenant's subnet sits in the main table beside the underlay.
  - caption: br10 is enslaved to the VRF device tenant-a. Its connected and local routes move to table 1001; 192.168.10.1 stays on br10.
    tables:
      "main table (254)": {del: [192.168.10.0/24]}
      "table 1001 (tenant-a)": {set: [[192.168.10.0/24, br10]]}
    ports: {leaf1:eth3: {text: "br10 · tenant-a", tone: info}}
  - caption: h1 pings 192.168.10.1. The packet arrives on br10, a VRF member, so rule 1000 (l3mdev) sends the lookup to table 1001, which finds the local address and replies.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
```

### The missing catch-all: why a VRF table needs an `unreachable` default

There is one trap. If the lookup in table `1001` finds *nothing*, the kernel does not stop: it carries on with the next rule, `32766: from all lookup main`. The main table on these leaves has a default route to the management network on `eth0`, so a tenant packet for an unknown destination would leave the leaf through the management port, outside the tenant and outside the fabric. That is a leak from the tenant into the underlay's world, the very thing a VRF is meant to prevent.

The fix, recommended by the kernel's VRF documentation and by every Linux network operating system, is a last-resort route in each VRF table:

```text
ip route add unreachable default metric 4278198272 vrf tenant-a
```

`unreachable` makes the kernel drop the packet and send back an Internet Control Message Protocol (ICMP) "unreachable"; the huge metric (`0xff000000`) makes sure any real default route learned later, from Border Gateway Protocol (BGP) say, wins. FRR shows it as a kernel route, `K>* 0.0.0.0/0 [255/8192] unreachable`.

```show
title: The fall-through leak, and the catch-all that stops it
text: Simulated. h1 pings 192.168.20.20 while table 1001 knows only 192.168.10.0/24.
tables:
  "Lookup for 192.168.20.20":
    columns: [rule, table, result]
    rows: []
simulate:
  - caption: Rule 1000 sends the lookup to table 1001. Nothing matches 192.168.20.20.
    send: [{from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c"}]
    tables: {"Lookup for 192.168.20.20": {set: [["1000 l3mdev", "1001", "no match"]]}}
  - caption: Without a catch-all, the kernel carries on to rule 32766, the main table, whose default points at the management network on eth0. The tenant packet would leave the leaf through the management port.
    tables: {"Lookup for 192.168.20.20": {set: [["32766 main", "254", "default via eth0!"]]}}
    ports: {leaf1:eth3: {text: leak!, tone: bad}}
  - caption: With unreachable default metric 4278198272 in table 1001, the lookup ends there. leaf1 drops the packet and sends ICMP unreachable back to h1. The main table is never consulted.
    tables: {"Lookup for 192.168.20.20": {del: ["32766 main"], set: [["1000 l3mdev", "1001", "unreachable default"]]}}
    ports: {leaf1:eth3: {text: tenant-a, tone: ok}}
    send: [{from: leaf1, to: h1, label: "ICMP unreachable", color: "#c92a2a"}]
```

### Tracing a packet

Trace what happens when `h1` (`192.168.10.10`) pings `192.168.10.1`. `h1` ARPs for the gateway; `br10` answers with `00:00:5e:00:01:01` from the VRF's neighbor table. The Echo Request arrives on `br10`, a member of `tenant-a`, so the kernel looks it up in table `1001`, finds the local route `192.168.10.1`, and replies.

Now `h1` pings `h2` (`192.168.20.20`). Table `1001` holds only `192.168.10.0/24` and the catch-all, so the catch-all matches and `leaf1` returns ICMP `Destination Host Unreachable`. The packet never touches the underlay or the main table.

### Reading the output in this lab

`ip -d link show br10` now contains `vrf_slave table 1001`: `br10` is a member of the VRF that uses table `1001`.

`show ip route vrf tenant-a` on `leaf1`:

| Code | Route | Meaning |
|---|---|---|
| `K>*` | `0.0.0.0/0 [255/8192] unreachable` | The kernel catch-all (FRR shows the huge metric modulo its display) |
| `C>*` | `192.168.10.0/24 ... br10` | Connected subnet behind the gateway |
| `L>*` | `192.168.10.1/32 ... br10` | The leaf's own gateway address |

`>` means selected, `*` means installed in the kernel's table (the FIB).

<details class="deeper"><summary>Going deeper: how the VRF lookup really works, and how routes cross between VRFs</summary>

On Linux the separation is done by **policy routing**. Every lookup walks the rule list (`ip rule show`): the `l3mdev` rule at priority 1000 sends packets that arrived on a VRF member, or that come from a socket bound to the VRF, to that VRF's table. The kernel's `local` table normally sits at priority 0, before it.

Applications are VRF-unaware by default. A plain `ping 192.168.10.10` on `leaf1` uses the main table and fails; `ip vrf exec tenant-a ping 192.168.10.10`, or `ping -I tenant-a`, binds the socket to the VRF so the lookup happens there. FRR's daemons are VRF-aware and keep one routing table per VRF in `zebra`.

**Crossing between VRFs on purpose.** Sometimes tenants must share something, a Domain Name System (DNS) server or a backup network. There are two clean ways. *Route leaking* imports selected routes from one VRF's table into another, usually with Route Targets: tenant B imports the RT that the shared-services VRF exports, and nothing else. Or the traffic leaves the fabric through the border leaf to a firewall, which routes between the tenants and applies policy. Leaking is faster; the firewall keeps an audit trail. Both are deliberate, which is the point of a VRF.

**What the IP-VRF still lacks after this lab.** It has local routes only. To route to `192.168.20.0/24` on `leaf2`, it needs an L3 VXLAN Network Identifier (VNI) to carry routed packets between leaves, a Router's MAC to address them to, and EVPN Type 5 routes to learn the remote prefixes: the next two labs.

</details>

## Before you start

- `dc-evpn-irb-anycast-gateways-frr`: distributed anycast gateways on `br10` and `br20`.

## Why tenant routing stays out of the main table

Moving `br10` into VRF `tenant-a` keeps the main table for the fabric alone:

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --- M1["br10 = MAC-VRF vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["br10 gateway<br/>192.168.10.1<br/>anycast MAC"]
  IRB --- VRF["VRF tenant-a<br/>table 1001"]
```

First see the problem. The gateway route sits in the main table on `leaf1`:

```bash on:leaf1
ip route | grep 192.168
```

```text
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
```

**Predict.** Once `br10` is in VRF `tenant-a` with no other routes there yet, where would `leaf1` send a packet from `h1` to `192.168.20.20`: back to `h1` as unreachable, or somewhere else? What changes when you add the `unreachable` default?

**Task 1.** On `leaf1`, create VRF `tenant-a` (table `1001`), move `br10` into it, and give the VRF table its `unreachable` default. Do the same on `leaf2` with `br20`.

```bash on:leaf1
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip link set br10 master tenant-a
ip route replace unreachable default metric 4278198272 vrf tenant-a
```

```bash on:leaf2
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip link set br20 master tenant-a
ip route replace unreachable default metric 4278198272 vrf tenant-a
```

Look at the VRF on `leaf1` from both sides, the kernel and FRR:

```bash on:leaf1
ip -d link show br10 | grep -o "vrf_slave table [0-9]*"
ip route show vrf tenant-a
ip route get 192.168.20.20 vrf tenant-a
```

```text
vrf_slave table 1001
unreachable default metric 4278198272
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
RTNETLINK answers: Host is unreachable
```

```on:leaf1
show vrf
show ip route vrf tenant-a
```

```vendors
eos:
  cmd: show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
vrf tenant-a id 10 table 1001

IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:05
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:00:43
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:00:43
```

Test from `h1`: the gateway still answers, and `h2` is now refused cleanly:

```bash on:h1
ping -c 2 -W 1 192.168.10.1
ping -c 2 -W 1 192.168.20.20
```

```text
2 packets transmitted, 2 received, 0% packet loss
From 192.168.10.1 icmp_seq=1 Destination Host Unreachable
From 192.168.10.1 icmp_seq=2 Destination Host Unreachable
```

> **Try the leak (optional).** On `leaf1`, delete the catch-all with `ip route del unreachable default metric 4278198272 vrf tenant-a`, then run `ip route get 192.168.20.20 vrf tenant-a`. The answer is `via 172.20.20.1 dev eth0`: the tenant packet would leave through the management network. Put the route back before you go on.

### What happened

`ip link set br10 master tenant-a` moved the gateway's connected and local routes from the main table to table `1001`, and its address stayed. The gateway still works because `h1`'s packets arrive on `br10`, a VRF member, so the kernel looks them up in the tenant table. The catch-all turns every miss into an ICMP unreachable at the tenant's own gateway instead of a lookup in the main table. Still, `leaf1`'s tenant table knows nothing about `192.168.20.0/24` on `leaf2`: that takes an L3 VXLAN Network Identifier (VNI) and EVPN, the next two labs.

```quiz
question: "br10 is in VRF tenant-a but table 1001 has no catch-all. Where does leaf1 send h1's packet for 192.168.20.20?"
choices:
  - text: "Out the management network on eth0, via the main table's default route"
    correct: true
    why: "A miss in the VRF table falls through to the next rule, the main table, whose default points at eth0."
  - text: "Back to h1 as ICMP unreachable"
    why: "That needs the `unreachable` default in table 1001; without it the kernel keeps looking."
  - text: "Into the fabric toward leaf2"
    why: "Nothing in any table points 192.168.20.0/24 at leaf2 yet; that takes EVPN Type 5 routes."
```

```quiz
question: "Why does the catch-all use the huge metric 4278198272?"
choices:
  - text: "So any real default route learned later, from BGP say, is preferred over it"
    correct: true
    why: "A lower metric wins; the catch-all must only apply when nothing else matches."
  - text: "Because the kernel rejects unreachable routes with a small metric"
    why: "Any metric is accepted; the large one keeps it last in line."
  - text: "So FRR doesn't see the route"
    why: "FRR does see it, as a kernel route `K>* 0.0.0.0/0 ... unreachable`."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-tenant-ip-vrf-frr
```

## Security lens

- A tenant gateway left in the main table, or a VRF table without a catch-all, lets tenant packets reach the underlay and the management network (here, out of `eth0`).
- Notice it: `ip route | grep 192.168` shows a tenant subnet in the main table, or `ip route get <unknown address> vrf tenant-a` answers with a next hop instead of `unreachable`.
- Stop it: build every tenant gateway inside its VRF, give every VRF table an `unreachable default metric 4278198272`, and check both with automation.

## Further consideration

1. Two tenants, Tenant A and Tenant B, both want to use `192.168.10.0/24` on the same leaf. What three Linux objects keep their routing tables and packets completely separate?
2. The catch-all uses metric `4278198272`. What would go wrong in the border-leaf labs, where a default route arrives from BGP, if it used metric `0` instead?

## Reference

- [RFC 9135 §3](https://www.rfc-editor.org/rfc/rfc9135#section-3): IP-VRF architecture for EVPN IRB
- [Linux kernel documentation: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, the l3mdev rule, and the unreachable default
- [FRR 10.4 user guide: zebra VRF support](https://docs.frrouting.org/en/latest/zebra.html): how FRR reads Linux VRFs
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): Address Allocation for Private Internets
