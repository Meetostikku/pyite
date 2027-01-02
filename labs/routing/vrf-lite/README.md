# VRF-lite: several routing tables in one router

## Introduction

**What a VRF is.** Virtual Routing and Forwarding (VRF) gives one router several separate routing tables, one per tenant, and ties each interface to one of them.

**The problem.** A normal router has one routing table, so every subnet in it must be unique. Private address ranges (Request for Comments (RFC) 1918) are free for anyone to use, and nothing stops two tenants, customers who share one router, from picking the same one. If two tenants both use `192.168.1.0/24`, one table can't say which port `192.168.1.10` lives behind.

**Where the idea came from.** Separate tables for customers who reuse the same addresses appear in a service-provider design for Virtual Private Networks (VPNs) built on the Border Gateway Protocol (BGP) and Multiprotocol Label Switching (MPLS); the reading `routing-reading-isolation-tunnels-and-policy` tells that story. In short: RFC 2547, published in March 1999 by E. Rosen and Y. Rekhter of Cisco Systems, gave each provider edge router "per-site forwarding tables" ([RFC 2547 §1.3, §3](https://www.rfc-editor.org/rfc/rfc2547.html#section-3)), and its successor, RFC 4364 of February 2006, named them "VPN Routing and Forwarding tables", or VRFs ([RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3)). This lab keeps the table and the per-interface rule, without the BGP and MPLS machinery around it.

**VRFs in Linux.** The VRF driver's source file carries 2015 copyright lines for Cumulus Networks, Shrijeet Mukherjee and David Ahern ([Linux vrf.c](https://github.com/torvalds/linux/blob/master/drivers/net/vrf.c)). The kernel's VRF documentation names the use case it serves: "the multi-tenancy problem", where each tenant needs its own routing table and at least its own default gateway ([Linux kernel: VRF](https://docs.kernel.org/networking/vrf.html)).

**Where this lab fits.** This is the first of the module's three labs on isolation, tunnels and policy, after the reading `routing-reading-isolation-tunnels-and-policy`. You give two companies that use the same addresses a VRF each on two routers, carry both across one link with a Virtual LAN (VLAN) per company (that is VRF-lite), keep your own management traffic apart, and then leak a route between tables. The next labs, `routing-tunnels` and `routing-pbr`, bend forwarding in the other two ways.

## Before you start

This lab assumes two earlier labs:

<!-- only: srl -->
- `routing-static`: route tables, static routes and next hops on Nokia SR Linux and FRRouting (FRR), and the rule that the longest matching prefix wins.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: route tables, static routes and next hops on FRRouting (FRR), and the rule that the longest matching prefix wins.
<!-- /only -->
- `switching-vlans`: how Institute of Electrical and Electronics Engineers (IEEE) 802.1Q tags let one link carry several Virtual LANs (VLANs).

No earlier contact with VRFs is needed.

## Scenario

You run the network for a shared office building. Two companies rent floors, **Red** and
**Blue**, and both also rent racks in your data center across town. Your building router `r1`
<!-- only: srl -->
(SR Linux) connects to your data-center router `r2` (FRR) over one link, split
into one VLAN per company.
<!-- /only -->
<!-- only: frr -->
connects to your data-center router `r2` over one link; both run FRR on Linux. The link
is split into one VLAN per company.
<!-- /only -->

Red has worked for months. Blue moved in this week, and their IT contractor used the same
address template as Red's: `192.168.1.0/24` in the building and `192.168.2.0/24` in the data
center. Blue won't renumber, and the two companies must never see each other's traffic. There's
also a shared update server, `srv`, that Red has paid to use.

Your job: give Blue its own routing table on `r1`, carry it to `r2` over the same link, then let
Red (and only Red) reach `srv`.

| Node | Role | Addresses |
|---|---|---|
| `red1` | Red host, building | eth1 `192.168.1.10/24`, gateway `.1` |
| `blue1` | Blue host, building | eth1 `192.168.1.10/24`, gateway `.1` (same as Red!) |
<!-- only: srl -->
| `r1` | building router, SR Linux | e1-1 `192.168.1.1/24` (Red), e1-2 `192.168.1.1/24` (Blue), e1-3 to r2: VLAN 10 `10.0.1.0/31` (Red), VLAN 20 `10.0.2.0/31` (Blue, Task 2), system0 `10.255.0.1/32` |
<!-- /only -->
<!-- only: frr -->
| `r1` | building router, FRR | eth1 `192.168.1.1/24` (Red), eth2 `192.168.1.1/24` (Blue, Task 1), eth3 to r2: eth3.10 `10.0.1.0/31` (Red), eth3.20 `10.0.2.0/31` (Blue, Task 2), lo `10.255.0.1/32` |
<!-- /only -->
| `r2` | data-center router, FRR | eth1.10 `10.0.1.1/31` (Red), eth1.20 `10.0.2.1/31` (Blue), eth2 `192.168.2.1/24` (Red), eth3 `192.168.2.1/24` (Blue), eth4 `192.168.3.1/24` (shared), lo `10.255.0.2/32` |
| `red2` | Red server, data center | eth1 `192.168.2.10/24` |
| `blue2` | Blue server, data center | eth1 `192.168.2.10/24` (same as Red!) |
| `srv` | shared update server | eth1 `192.168.3.10/24` |

Every host runs a tiny web server whose page says who it is (`hello from red2`), so you can always
tell which of two identical addresses answered.

## Concepts for this lab

For the wider background on VRFs, tunnels and Policy-Based Routing (PBR), read `routing-reading-isolation-tunnels-and-policy`. This lab teaches everything it uses.

### One router, several routing tables

**The fix.** A **VRF** gives each tenant its own table inside the same router. Each VRF has its own:

| Part of a VRF | What it holds |
|---|---|
| Routing Information Base (RIB) | every route the router knows for this VRF |
| Forwarding Information Base (FIB) | the best routes, the ones packets actually use |
| Address Resolution Protocol (ARP) / Neighbor Discovery (ND) cache | which neighbor answers for which address |
| Interfaces | the ports that belong to this VRF |

**How a packet is handled.** A packet arrives on an interface. The router finds which VRF owns that interface. It looks up the destination Internet Protocol (IP) address **only** in that VRF's FIB. It sends the packet out an interface of the same VRF. The ingress interface, the one the packet arrived on, picks the VRF; nothing in the packet does.

<!-- only: srl -->
### How each router in this lab builds a VRF
<!-- /only -->
<!-- only: frr -->
### How FRR builds a VRF on Linux
<!-- /only -->

<!-- only: srl -->
- **Nokia SR Linux (`r1`):** each VRF is a `network-instance` of `type ip-vrf`. It sits next to two built-in instances: `default`, and `mgmt` for the out-of-band management port. Part 1 shows what SR Linux does when you put two ports with the same subnet into one instance.
- **FRR on Linux (`r2`):** each VRF is a Linux kernel VRF device (`ip link add blue type vrf table 20`), tied to its own kernel routing table. A kernel policy rule (`l3mdev`) picks that table for packets that arrive on the VRF's interfaces.
<!-- /only -->
<!-- only: frr -->
On FRR, the VRF lives in the Linux kernel underneath:
<!-- /only -->

<!-- only: srl -->
**The Linux fall-through trap.** When a Linux VRF table has no matching route, the kernel goes on and looks in the `main` routing table. So the kernel documentation advises adding a low-priority `unreachable default` route to every VRF. Unrouted tenant traffic is then dropped cleanly, instead of leaking into `main`. The kernel metric of that route is 4278198272, which FRR shows as `[255/8192]`. The fold below explains both.
<!-- /only -->
<!-- only: frr -->
- **The kernel VRF device.** Each VRF is a Linux VRF device (`ip link add blue type vrf table 20`), tied to its own kernel routing table, number `20` here. Interfaces join it as members (`ip link set eth2 master blue`). A kernel policy rule (`l3mdev`) sends every packet that arrives on a member to that table.
- **FRR on top.** `zebra` notices the new device. From then on `interface eth2 vrf blue`, `show ip route vrf blue` and `ip route ... vrf blue` all work on that table.

**The fall-through trap.** When a Linux VRF table has no matching route, the kernel goes on to the next policy rule and looks in the `main` table. So the kernel documentation advises adding a low-priority `unreachable default` route to every VRF. Unrouted tenant traffic is then dropped cleanly, instead of leaking into `main`. The kernel metric of that route is 4278198272, which FRR shows as `[255/8192]`. The fold below explains both.

Other platforms build the same thing differently: Nokia SR Linux calls each VRF a `network-instance` of `type ip-vrf`, and Cisco a `vrf definition`. The idea, one table per tenant with its own interfaces, is the same everywhere.
<!-- /only -->

<details class="deeper"><summary>Going deeper: how the Linux kernel picks a VRF's table for each packet</summary>

On the FRR router, a VRF is three kernel pieces working together:

1. **A VRF device** (`ip link add blue type vrf table 20`) that owns routing table 20. Interfaces are *enslaved* to it, the kernel's word for made members of it (`ip link set eth3 master blue`). That moves their connected and local routes from `main` into table 20.
2. **One policy rule**, added automatically the first time a VRF is created: `1000: from all lookup [l3mdev-table]`. "l3mdev" stands for layer 3 master device. For each packet it asks "is the ingress interface enslaved to a VRF?" If so, it looks up that VRF's table.
3. **The unreachable default**, which the kernel doesn't create: it has to be added for each VRF. Without it, if table 20 has no route for a destination, the kernel carries on down the rule list and tries `main` (priority 32766). Blue's packets could then use the router's global routes. A route `unreachable default` with a very high metric catches them inside the VRF. The value 4278198272 is the one the kernel's VRF documentation suggests. It is high enough not to override any real default route the tenant has.

FRR splits a kernel route metric in two: the top 8 bits become the distance and the low 24 bits the metric. 4278198272 is hexadecimal `FF002000`, so FRR shows it as `[255/8192]`.

Local processes need telling too. A program uses the VRF only if its socket is bound to the VRF device. `ip vrf exec blue ping …` does that for one command. Neighbor (ARP and ND) entries are kept per interface, so they are naturally separate per VRF. `red`'s `192.168.1.10` and `blue`'s `192.168.1.10` sit on different interfaces, with different Media Access Control (MAC) addresses.

</details>

### VRF-lite: carrying VRFs across a link

**The problem.** A VRF exists only inside one router, and IP headers have no field that names a VRF. When `r1` sends a packet for `192.168.2.10` across the link to `r2`, the IP header can't tell `r2` whether it's Red's or Blue's.

**The fix.** **VRF-lite** gives each VRF its own subinterface, and its own small point-to-point subnet, on every link between routers. One cable is split with IEEE 802.1Q VLAN tags. The tag is 4 bytes; it holds a Tag Protocol Identifier `0x8100` and a 12-bit VLAN ID. On `r1–r2` the plan is:

| VLAN | VRF | Subnet |
|---|---|---|
| 10 | `red` | `10.0.1.0/31` |
| 20 | `blue` | `10.0.2.0/31` |

When `r2` receives a frame tagged VLAN 20, it lands on `eth1.20`. That subinterface belongs to VRF `blue`, so the lookup uses only Blue's FIB.

```figure
type: header
title: 802.1Q tagged Ethernet frame on the r1-r2 trunk, carrying VLAN 20 (blue)
note: "Layout from IEEE 802.1Q."
fields:
  - {name: Destination MAC, short: Dst MAC, bits: 48, about: "MAC address of the next-hop receiver"}
  - {name: Source MAC, short: Src MAC, bits: 48, about: "MAC address of the sender"}
  - {name: TPID, bits: 16, value: "0x8100", about: "Tag Protocol Identifier: where the EtherType would be"}
  - {name: PCP, bits: 3, about: "Priority Code Point"}
  - {name: DEI, bits: 1, about: "Drop Eligible Indicator"}
  - {name: VID, bits: 12, value: 20, highlight: true, about: "VLAN Identifier: the only thing that tells r2 which VRF to use"}
  - {name: EtherType, bits: 16, value: "0x0800", about: "Payload protocol: 0x0800 is IPv4"}
  - {name: IPv4 packet, short: IPv4, bits: var, about: "The original IPv4 packet"}
  - {name: Frame Check Sequence, short: FCS, bits: 32, about: "CRC-32 that detects corrupted frames"}
```

**The trade-off.** VRF-lite needs no extra signaling protocol. Its weakness is scale. $N$ tenants across $L$ links need $N \times L$ per-tenant links, each with its own VLAN subinterface at both ends, its own subnet and its own routing. For example, 10 tenants across 4 core links need 40 of them, and 40 peering sessions if each runs a routing protocol.

Service providers instead use Border Gateway Protocol / Multiprotocol Label Switching (BGP/MPLS) Layer 3 Virtual Private Networks (L3VPN, RFC 4364). There, MPLS labels identify the VRF, and the core routers never configure tenant VRFs at all.

### The management VRF

<!-- only: srl -->
A router's out-of-band management port can get a VRF of its own, the **management VRF** (`mgmt` on SR Linux). It keeps your Secure Shell (SSH) access, and the default route that Dynamic Host Configuration Protocol (DHCP) gives the management port, apart from tenant tables. Two things follow:
<!-- /only -->
<!-- only: frr -->
A router's out-of-band management port can get a VRF of its own, the **management VRF**. It is built in as `mgmt` on Nokia SR Linux; on Linux you create one like any other VRF. It keeps your Secure Shell (SSH) access, and the default route that Dynamic Host Configuration Protocol (DHCP) gives the management port, apart from tenant tables. Two things follow:
<!-- /only -->

- A tenant packet with an unknown destination can never follow the management default route.
- A bad tenant route can never cut off your access to the router.

### Leaking routes between VRFs

Sometimes a tenant must reach a shared service that lives in another VRF. **Inter-VRF route leaking** does that: you install a route in one VRF whose next hop is in another VRF's table. In FRR it's a static route with `nexthop-vrf` (`ip route ... nexthop-vrf`).

A conversation goes both ways, so every leak needs two halves:

1. The tenant VRF needs a route into the shared VRF, for the requests.
2. The shared VRF needs a route back into the tenant VRF, for the replies.

Overlapping addresses make leaking harder. In Part 4's "What if" you leak two identical tenant subnets into one shared VRF and see what goes wrong.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
<!-- only: srl -->
| `Type: ip-vrf` (SR Linux `show network-instance summary`) | Confirms an isolated Layer 3 VRF instance |
<!-- /only -->
| `vrf blue id ... table 20` (FRR `show vrf`) | Maps the FRR VRF name to its Linux kernel routing table ID |
| `K>* 0.0.0.0/0 [255/8192] unreachable` (`show ip route vrf`) | The kernel's unreachable default route, which stops unrouted VRF packets from leaking to `main` |
| `eth1.10 (vrf red)` (`show ip route vrf shared`) | Leaked route whose egress next hop resolves inside another VRF |
| `vlan 10` / `vlan 20` (`tcpdump -eni eth1`) | 802.1Q tag distinguishing Red and Blue packets sharing identical IP headers |

## Part 1 — One table can't hold two of the same address

### The idea

A router has one routing table by default, and a table is a list of "to reach this prefix, go
<!-- only: srl -->
there". It can't say "`192.168.1.0/24` is out of e1-1, and also out of e1-2": a destination has to
<!-- /only -->
<!-- only: frr -->
there". It can't say "`192.168.1.0/24` is out of eth1, and also out of eth2": a destination has to
<!-- /only -->
mean one place. Private addresses (RFC 1918) get reused everywhere, so the moment you serve two
customers, or merge two companies, you meet the same prefix twice.

The fix is to give each customer its own table. A **VRF**
instance is a separate routing table plus the interfaces that use it. A packet arriving on an
interface is looked up only in that interface's VRF. It's like two companies sharing a mail room
with separate pigeonholes: the same flat number can exist in each, and post never crosses over.

<!-- only: srl -->
On SR Linux a VRF is a **network-instance** of type `ip-vrf`. `r1` already has one for Red:
<!-- /only -->
<!-- only: frr -->
On Linux a VRF is a **VRF device**: a special interface tied to its own routing table. You put
an interface in the VRF by making the VRF its *master*, and FRR follows what the kernel does. `r1`
already has one for Red, table 10:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance summary
show network-instance red route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show vrf
show ip route vrf red
```

```bash on:r1
ip -d link show type vrf
ip route show vrf red
```
<!-- /only -->

```vendors
ios-xe:
  cmd: show ip route vrf red
  doc: https://www.cisco.com/c/en/us/td/docs/routers/secure-routers/cloud-mgmt/vrf.html
sros:
  cmd: |
    # on SR OS a VRF is a VPRN service; here service 10
    show router 10 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

<!-- only: srl -->
Red's table holds Red's Local Area Network (LAN) (`192.168.1.0/24` on ethernet-1/1.0), its link to `r2`, and a default
route to `r2`. Blue's port, ethernet-1/2.0, already has `192.168.1.1/24`, but it isn't in any
network-instance yet, so it routes nothing.
<!-- /only -->
<!-- only: frr -->
Red's table holds Red's Local Area Network (LAN) (`192.168.1.0/24` on eth1), its link to `r2` (eth3.10), and a default
route to `r2`. Blue's port, eth2, has no address and no VRF yet, so it routes nothing.
<!-- /only -->

### See it happen

<!-- only: srl -->
**Predict:** the quick fix would be to put Blue's port into Red's VRF too. What will SR Linux say?
<!-- /only -->
<!-- only: frr -->
**Predict:** the quick fix would be to put Blue's port into Red's VRF too, with the same gateway
address. Some routers refuse two interfaces with the same subnet in one table. Will Linux?
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance red interface ethernet-1/2.0
commit now
discard now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ip link set eth2 master red
ip address add 192.168.1.1/24 dev eth2
ip route show vrf red 192.168.1.0/24
```
<!-- /only -->

<!-- only: srl -->
### What happened

The commit fails: `subnet overlaps with ... ethernet-1/1 ... in .network-instance{.name=="red"}`.
SR Linux refuses to put two interfaces with the same subnet in one table, because it couldn't
decide where `192.168.1.10` lives. `discard now` throws the change away and leaves candidate mode.
Always discard a failed change: SR Linux's candidate is shared, so a leftover edit would ride
along with the next commit.

```mermaid
flowchart TD
  A["packet arrives on ethernet-1/2.0"] --> B{"which network-instance owns the interface?"}
  B -->|blue| C["look up the destination in blue's table only"]
  B -->|red| D["look up the destination in red's table only"]
```

**Task 1.** Create a VRF for Blue and give it Blue's port:

```on:r1
enter candidate
set / network-instance blue type ip-vrf
set / network-instance blue admin-state enable
set / network-instance blue description "Blue tenant"
set / network-instance blue interface ethernet-1/2.0
commit now
show network-instance summary
```

```vendors
ios-xe:
  cmd: |
    vrf definition blue
     address-family ipv4
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
```

Give the port a few seconds to join, then ping the gateway from both hosts:
<!-- /only -->
<!-- only: frr -->
Now ping the gateway from both hosts:
<!-- /only -->

```bash on:blue1
ping -c3 -W1 192.168.1.1
```

```bash on:red1
ping -c3 -W1 192.168.1.1
```

### What happened

<!-- only: srl -->
The commit works this time, and both hosts get replies from `192.168.1.1`. `r1` now owns that
address twice, once per VRF, and the replies are correct because each Echo Request is answered
inside the VRF it arrived in. The overlap check is per network-instance: inside `blue`,
`192.168.1.0/24` is unique.
<!-- /only -->
<!-- only: frr -->
Linux accepts it without a word. VRF red now has **two** connected routes for `192.168.1.0/24`,
one out of eth1 and one out of eth2:
<!-- /only -->

<!-- only: srl -->
```show
title: The same gateway address, answered twice
text: After Task 1. ethernet-1/1.0 is in VRF red, ethernet-1/2.0 in VRF blue; both are 192.168.1.1/24.
tables:
  "r1: VRF red":
    columns: [prefix, egress]
    rows: [["192.168.1.0/24", ethernet-1/1.0], ["0.0.0.0/0", "r2 (VLAN 10)"]]
  "r1: VRF blue":
    columns: [prefix, egress]
    rows: [["192.168.1.0/24", ethernet-1/2.0]]
simulate:
  - caption: red1's Echo Request for 192.168.1.1 arrives on e1-1, so r1 answers inside VRF red.
    send:
      - {from: red1, to: r1, label: "dst 192.168.1.1", color: "#c92a2a", pdu: {proto: ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "192.168.1.1", Ingress: ethernet-1/1.0, VRF: red}, tag: [Ingress, VRF]}
      - {from: r1, to: red1, label: reply, color: "#c2255c", at: 0.7}
  - caption: blue1's identical request arrives on e1-2, so r1 answers inside VRF blue. The overlap check is per VRF, so both work.
    send:
      - {from: blue1, to: r1, label: "dst 192.168.1.1", color: "#1c7ed6", pdu: {proto: ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "192.168.1.1", Ingress: ethernet-1/2.0, VRF: blue}, tag: [Ingress, VRF]}
      - {from: r1, to: blue1, label: reply, color: "#c2255c", at: 0.7}
  - caption: blue1 tries 192.168.2.10. VRF blue has no route for it yet, so the packet is dropped. Red's default route is in another table and can't be used.
    send: [{from: blue1, to: r1, label: "dst 192.168.2.10", color: "#c92a2a", drop: "VRF blue: no route"}]
```
<!-- /only -->
<!-- only: frr -->
```text
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.1
192.168.1.0/24 dev eth2 proto kernel scope link src 192.168.1.1
```

`red1` still gets its replies, but `blue1` gets none. Blue's Echo Requests do arrive, and `r1`
answers them, but the answer is a packet *to* `192.168.1.10`, and the kernel sends it by the first
matching route: out of eth1, onto Red's LAN, to `red1`. A destination has to mean one place, and
here it means Red's. Some routers (Nokia SR Linux, for one) refuse this change when you commit it;
Linux and FRR leave the address plan to you. Undo it:

```bash on:r1
ip address del 192.168.1.1/24 dev eth2
ip link set eth2 nomaster
```

```mermaid
flowchart TD
  A["packet arrives on eth2"] --> B{"which VRF is eth2's master?"}
  B -->|blue| C["look up the destination in blue's table only"]
  B -->|red| D["look up the destination in red's table only"]
```

**Task 1.** Create a VRF for Blue (table 20) and give it Blue's port. The VRF device is made in
`r1`'s Linux shell; FRR picks it up, and the address goes in through FRR:

```bash on:r1
ip link add blue type vrf table 20
ip link set blue up
ip route add table 20 unreachable default metric 4278198272
ip link set eth2 master blue
vtysh -c 'configure terminal' -c 'interface eth2 vrf blue' -c 'ip address 192.168.1.1/24' -c 'end'
vtysh -c 'show vrf'
```

```vendors
ios-xe:
  cmd: |
    vrf definition blue
     address-family ipv4
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
```

The `unreachable default` line is explained in the Implementation notes: it stops an empty VRF
from falling through to the main table. Ping the gateway from both hosts again:

```bash on:blue1
ping -c3 -W1 192.168.1.1
```

```bash on:red1
ping -c3 -W1 192.168.1.1
```

### What happened

Both hosts get replies from `192.168.1.1`. `r1` now owns that address twice, once per VRF, and
this time nothing is ambiguous: inside `blue`, `192.168.1.0/24` is unique, and so it is inside
`red`. Each Echo Request is answered inside the VRF it arrived in.

```show
title: The same gateway address, answered twice
text: After Task 1. eth1 is in VRF red, eth2 in VRF blue; both are 192.168.1.1/24.
tables:
  "r1: VRF red":
    columns: [prefix, egress]
    rows: [["192.168.1.0/24", eth1], ["0.0.0.0/0", "r2 (eth3.10)"]]
  "r1: VRF blue":
    columns: [prefix, egress]
    rows: [["192.168.1.0/24", eth2]]
simulate:
  - caption: red1's Echo Request for 192.168.1.1 arrives on eth1, so r1 answers inside VRF red.
    send:
      - {from: red1, to: r1, label: "dst 192.168.1.1", color: "#c92a2a", pdu: {proto: ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "192.168.1.1", Ingress: eth1, VRF: red}, tag: [Ingress, VRF]}
      - {from: r1, to: red1, label: reply, color: "#c2255c", at: 0.7}
  - caption: blue1's identical request arrives on eth2, so r1 answers inside VRF blue. Each copy of the subnet is unique inside its own VRF, so both work.
    send:
      - {from: blue1, to: r1, label: "dst 192.168.1.1", color: "#1c7ed6", pdu: {proto: ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "192.168.1.1", Ingress: eth2, VRF: blue}, tag: [Ingress, VRF]}
      - {from: r1, to: blue1, label: reply, color: "#c2255c", at: 0.7}
  - caption: blue1 tries 192.168.2.10. VRF blue has no route for it yet, so the packet is dropped. Red's default route is in another table and can't be used.
    send: [{from: blue1, to: r1, label: "dst 192.168.2.10", color: "#c92a2a", drop: "VRF blue: no route"}]
```
<!-- /only -->

Blue can reach only its gateway so far. Its table has nothing but its own LAN: try
<!-- only: srl -->
`show network-instance blue route-table ipv4-unicast summary`.
<!-- /only -->
<!-- only: frr -->
`show ip route vrf blue` on `r1`.
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why did SR Linux refuse to put ethernet-1/2.0 into VRF red?"
choices:
  - text: "Both ports have 192.168.1.0/24, and one table can't say where 192.168.1.10 lives if it's in two places"
    correct: true
    why: "The overlap check is per network-instance. In a separate VRF the same subnet is fine."
  - text: "Because an interface can't join a VRF after it has an address"
    why: "Task 1 adds the same addressed port to VRF blue without trouble."
  - text: "Because VRF red is full"
    why: "VRFs have no small interface limit; the problem is the overlapping subnet."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "With eth2 put into VRF red as well, why did blue1 get no replies?"
choices:
  - text: "VRF red had two connected routes for 192.168.1.0/24, and r1's replies to 192.168.1.10 followed the first one, out eth1 onto Red's LAN"
    correct: true
    why: "A destination has to mean one place in one table. A separate VRF per tenant removes the ambiguity."
  - text: "Linux refused the configuration"
    why: "Linux accepted it without a word; some routers, like SR Linux, would refuse it."
  - text: "blue1's requests never reached r1"
    why: "They arrived and r1 answered; the answers went out the wrong port."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "A packet arrives on ethernet-1/2.0. Which table does r1 look up its destination in?"
choices:
  - text: "VRF blue's table only, because the ingress interface belongs to blue"
    correct: true
    why: "The ingress interface picks the VRF; nothing in the IP header does."
  - text: "The default table first, then blue's"
    why: "VRFs don't fall back to each other. A miss in blue is a drop."
  - text: "Whichever table has the longest match for the destination"
    why: "Longest match is applied inside one VRF, never across them."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "A packet arrives on eth2. Which table does r1 look up its destination in?"
choices:
  - text: "VRF blue's table only, because the ingress interface belongs to blue"
    correct: true
    why: "The ingress interface picks the VRF; nothing in the IP header does."
  - text: "The default table first, then blue's"
    why: "The lookup starts in blue's table, and blue's unreachable default stops a miss from going on to the main table."
  - text: "Whichever table has the longest match for the destination"
    why: "Longest match is applied inside one VRF, never across them."
```
<!-- /only -->

## Part 2 — VRF-lite: carrying a VRF to the next router

### The idea

A VRF lives inside one router. When Blue's traffic leaves `r1` for `r2`, `r2` has to know which
VRF the packet belongs to, and the IP header doesn't say: Red's and Blue's packets have the very
same addresses.

**VRF-lite** answers with the simplest possible label: a separate link per VRF. You don't need
separate cables; one cable split into VLAN subinterfaces works. Red uses VLAN 10 on the `r1`–`r2`
link and Blue will use VLAN 20. Each router puts the VLAN 10 subinterface in VRF red and the
VLAN 20 one in VRF blue, so the 802.1Q tag tells the receiver which table to use. "Lite" means no
extra protocol: just VRFs, VLANs and ordinary routing in each VRF.

<!-- only: srl -->
`r2` is already set up for Blue (FRR on Linux, where each VRF is a Linux device with its own
table):
<!-- /only -->
<!-- only: frr -->
```show
title: One cable, two tables
text: Same addresses, different tags. The VLAN tag on the r1–r2 link is the only thing that tells r2 which VRF a packet is in.
simulate:
  - caption: red1's packet for 192.168.2.10 arrives on r1's eth1, in VRF red. Red's table sends it out eth3.10, so it crosses the cable tagged VLAN 10. r2 receives it on eth1.10, in VRF red, and delivers it to red2.
    send: [{path: [red1, r1, r2, red2], label: "VLAN 10 → 192.168.2.10", color: "#e8590c", pdu: {proto: 802.1Q + IPv4, VLAN ID: "10", Source IP: "192.168.1.10", Destination IP: "192.168.2.10"}, tag: [VLAN ID, Destination IP]}]
  - caption: blue1's packet has exactly the same addresses. It arrives on r1's eth2, in VRF blue, and crosses the same cable tagged VLAN 20. r2 receives it on eth1.20, in VRF blue, and delivers it to blue2.
    send: [{path: [blue1, r1, r2, blue2], label: "VLAN 20 → 192.168.2.10", color: "#1c7ed6", pdu: {proto: 802.1Q + IPv4, VLAN ID: "20", Source IP: "192.168.1.10", Destination IP: "192.168.2.10"}, new: [VLAN ID], tag: [VLAN ID, Destination IP]}]
```

`r2` is already set up for Blue, the same way as `r1`:
<!-- /only -->

```on:r2
show vrf
show ip route vrf blue
```

`r2`'s Blue table has a route back to `192.168.1.0/24` via `10.0.2.0`, which is `r1`'s end of
VLAN 20. That end doesn't exist yet.
<!-- only: srl -->

```show
title: One cable, two tables
text: Same addresses, different tags. The VLAN tag on the r1–r2 link is the only thing that tells r2 which VRF a packet is in.
simulate:
  - caption: "red1 sends to 192.168.2.10. Its port on r1 is in VRF red, so r1 looks the address up in the red table and sends the packet out of e1-3 tagged VLAN 10. r2 sees tag 10, uses its red table and delivers to red2."
    send:
      - path: [red1, r1, r2, red2]
        label: "VLAN 10 → 192.168.2.10"
        color: "#e8590c"
        pdu: {proto: IPv4 in 802.1Q, 802.1Q VLAN: 10 (r1–r2 only), Source IP: 192.168.1.10, Destination IP: 192.168.2.10, VRF: red}
        tag: [802.1Q VLAN, VRF]
  - caption: "blue1 sends a packet with exactly the same addresses. r1 uses VRF blue and tags it VLAN 20, so r2 looks it up in its blue table and delivers to blue2. The tag is the only thing that told the two packets apart."
    send:
      - path: [blue1, r1, r2, blue2]
        label: "VLAN 20 → 192.168.2.10"
        color: "#1c7ed6"
        pdu: {proto: IPv4 in 802.1Q, 802.1Q VLAN: 20 (r1–r2 only), Source IP: 192.168.1.10, Destination IP: 192.168.2.10, VRF: blue}
        new: [802.1Q VLAN, VRF]
        tag: [802.1Q VLAN, VRF]
```
<!-- /only -->

**Predict:** once Blue's VLAN 20 is up and `blue1` asks for `http://192.168.2.10/`, which server
answers: `red2` or `blue2`? What decides it at `r1`, and what decides it at `r2`?

**Task 2.** Add Blue's subinterface on the `r1`–`r2` link (VLAN 20), put it in VRF blue, and give
Blue a default route to `r2`:

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/3 subinterface 20 vlan encap single-tagged vlan-id 20
set / interface ethernet-1/3 subinterface 20 ipv4 admin-state enable
set / interface ethernet-1/3 subinterface 20 ipv4 address 10.0.2.0/31
set / network-instance blue interface ethernet-1/3.20
set / network-instance blue next-hop-groups group to-r2 admin-state enable
set / network-instance blue next-hop-groups group to-r2 nexthop 1 ip-address 10.0.2.1
set / network-instance blue static-routes route 0.0.0.0/0 admin-state enable
set / network-instance blue static-routes route 0.0.0.0/0 next-hop-group to-r2
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ip link add link eth3 name eth3.20 type vlan id 20
ip link set eth3.20 master blue
ip link set eth3.20 up
vtysh -c 'configure terminal' -c 'interface eth3.20 vrf blue' -c 'ip address 10.0.2.0/31' -c 'exit' -c 'vrf blue' -c 'ip route 0.0.0.0/0 10.0.2.1' -c 'end'
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/3.20
     encapsulation dot1Q 20
     vrf forwarding blue
     ip address 10.0.2.0 255.255.255.254
  doc: https://www.cisco.com/c/en/us/td/docs/routers/secure-routers/cloud-mgmt/vrf.html
```

After a few seconds, VLAN 20 is up and Blue's table has its default route:

<!-- only: srl -->
```on:r1
show network-instance blue route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route vrf blue
```
<!-- /only -->

```bash on:blue1
curl -s -m 3 http://192.168.2.10/
traceroute -n -q1 -w1 192.168.2.10
```

```bash on:red1
curl -s -m 3 http://192.168.2.10/
traceroute -n -q1 -w1 192.168.2.10
```

The **Tests** panel runs the same checks in one click: **red1 → 192.168.2.10 (which host answers?)**,
**blue1 → 192.168.2.10 (which host answers?)** and **Traceroute blue1 → blue2**.

To see the tags, watch the shared link from `r2`'s Linux shell while you rerun a ping from each host:

```bash on:r2
timeout 20 tcpdump -eni eth1 -c 4 'vlan and icmp'
```

```show
title: The tag is the VRF
text: Ping 192.168.2.10 from red1 and from blue1. Both carry the same IP addresses across r1–r2; only the VLAN differs.
live:
  link: r2:eth1
  filter: vlan and icmp
```

### What happened

`blue1` gets `hello from blue2` and `red1` still gets `hello from red2`: the same address, two
answers. The traceroutes show why. Blue's second hop is `10.0.2.1` (VLAN 20), Red's is `10.0.1.1`
(VLAN 10). In the capture, the two Echo Requests are identical (`192.168.1.10 > 192.168.2.10`)
except for `vlan 10` or `vlan 20`.

<!-- only: srl -->
At `r1` the decision was made by the incoming port: ethernet-1/2.0 belongs to blue, so the lookup
used Blue's default route, out of ethernet-1/3.20. At `r2` the incoming subinterface decided:
<!-- /only -->
<!-- only: frr -->
At `r1` the decision was made by the incoming port: eth2 belongs to blue, so the lookup
used Blue's default route, out of eth3.20. At `r2` the incoming subinterface decided:
<!-- /only -->
eth1.20 is in VRF blue, whose table says `192.168.2.0/24` is on eth3, where `blue2` lives.

<!-- only: srl -->
Notice the next-hop-group is called `to-r2` in both VRFs. Names, like addresses, only have to be
unique inside one network-instance.
<!-- /only -->
<!-- only: frr -->
Notice that both VRFs on `r1` have a default route, to different next hops. Routes, like
addresses, only have to be unique inside one VRF.
<!-- /only -->

<!-- only: srl -->
```show
title: Both decisions, hop by hop
text: After Task 2. red1 and blue1 both fetch http://192.168.2.10/.
simulate:
  - caption: At r1 the ingress port decides. blue1's request arrives on e1-2 (VRF blue), matches Blue's default route, and egresses ethernet-1/3.20 tagged VLAN 20.
    send: [{from: blue1, to: r1, label: "dst 192.168.2.10", color: "#1c7ed6"}, {from: r1, to: r2, label: "VLAN 20", color: "#1c7ed6", at: 0.6, pdu: {proto: 802.1Q + IPv4 + TCP, VLAN ID: "20", Source IP: "192.168.1.10", Destination IP: "192.168.2.10", Dst port: "80"}, tag: [VLAN ID, Destination IP]}]
  - caption: At r2 the ingress subinterface decides. eth1.20 is in VRF blue, whose table puts 192.168.2.0/24 on eth3, so blue2 answers.
    send: [{from: r2, to: blue2, label: "dst 192.168.2.10", color: "#1c7ed6"}]
  - caption: red1's identical request leaves r1 on VLAN 10, lands in VRF red on eth1.10, and reaches red2 on eth2.
    send: [{path: [red1, r1, r2, red2], label: "VLAN 10", color: "#c92a2a", pdu: {proto: 802.1Q + IPv4 + TCP, VLAN ID: "10", Source IP: "192.168.1.10", Destination IP: "192.168.2.10", Dst port: "80"}, tag: [VLAN ID, Destination IP]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Both decisions, hop by hop
text: After Task 2. red1 and blue1 both fetch http://192.168.2.10/.
simulate:
  - caption: At r1 the ingress port decides. blue1's request arrives on eth2 (VRF blue), matches Blue's default route, and egresses eth3.20 tagged VLAN 20.
    send: [{from: blue1, to: r1, label: "dst 192.168.2.10", color: "#1c7ed6"}, {from: r1, to: r2, label: "VLAN 20", color: "#1c7ed6", at: 0.6, pdu: {proto: 802.1Q + IPv4 + TCP, VLAN ID: "20", Source IP: "192.168.1.10", Destination IP: "192.168.2.10", Dst port: "80"}, tag: [VLAN ID, Destination IP]}]
  - caption: At r2 the ingress subinterface decides. eth1.20 is in VRF blue, whose table puts 192.168.2.0/24 on eth3, so blue2 answers.
    send: [{from: r2, to: blue2, label: "dst 192.168.2.10", color: "#1c7ed6"}]
  - caption: red1's identical request leaves r1 on VLAN 10, lands in VRF red on eth1.10, and reaches red2 on eth2.
    send: [{path: [red1, r1, r2, red2], label: "VLAN 10", color: "#c92a2a", pdu: {proto: 802.1Q + IPv4 + TCP, VLAN ID: "10", Source IP: "192.168.1.10", Destination IP: "192.168.2.10", Dst port: "80"}, tag: [VLAN ID, Destination IP]}]
```
<!-- /only -->

The catch is scale. Every VRF needs its own subinterface, address and routes *on every link it
crosses*. Three routers in a row and ten tenants means twenty tagged per-tenant links (a
subinterface at each end of each) and twenty routing setups, just for the two links. Large
networks replace the per-link VLAN with a label that the core doesn't need to understand. That's
the BGP/MPLS L3VPN (RFC 4364), which you'll build in `mpls-l3vpn`. The VRFs at the edge stay
exactly as you just built them.

```quiz
question: "blue1 and red1 send identical packets to 192.168.2.10. What tells r2 which VRF each belongs to?"
choices:
  - text: "The VLAN tag on the r1–r2 link: VLAN 10 arrives on eth1.10 in VRF red, VLAN 20 on eth1.20 in VRF blue"
    correct: true
    why: "With VRF-lite, a separate (sub)interface per VRF is the only label."
  - text: "A VRF field in the IP header"
    why: "IP has no VRF field. That's why VRF-lite needs a separate link per VRF."
  - text: "The source MAC address"
    why: "Both arrive from r1's MAC on the same port. Only the tag differs."
```

```quiz
question: "Ten tenants cross three routers in a row with VRF-lite. Why does this get painful?"
choices:
  - text: "Every tenant needs its own subinterface, addresses and routing on every link it crosses"
    correct: true
    why: "That's twenty per-tenant setups for two links. BGP/MPLS L3VPN keeps VRFs only at the edges."
  - text: "Because VLAN IDs run out after ten"
    why: "There are about 4,000 VLAN IDs; the problem is the configuration per link."
  - text: "Because each VRF needs its own physical cable"
    why: "Subinterfaces share one cable; the work is in configuring each."
```

<details class="deeper"><summary>Going deeper: dynamic routing inside a VRF</summary>

This lab uses static routes in each VRF, but VRF-lite can run a routing protocol per VRF, and each one is a completely separate instance with its own neighbors, database and timers:

- On FRR, `router ospf vrf blue` (Open Shortest Path First, OSPF) or `router bgp 65000 vrf blue` starts an instance bound to that VRF; its packets are sent and received only on Blue's interfaces.
- On SR Linux, the protocol is configured inside the network instance, under `network-instance blue protocols`.

So ten tenants over one link means ten OSPF adjacencies, or ten BGP sessions, between the same two routers, one per VLAN.

That multiplies the control-plane load as well as the configuration, and it's the second half of the scaling wall that BGP/MPLS L3VPNs remove: there, the edge routers run one BGP session between them for all tenants and tell the tenants' routes apart with a Route Distinguisher, while the core runs no tenant protocols at all.

</details>

## Part 3 — Management: keeping your own access apart

### The idea

<!-- only: srl -->
Look back at `show network-instance summary`: before you made `blue`, there were already two
network-instances besides red: `default` and `mgmt`. SR Linux puts its management port in a VRF
of its own from the factory.
<!-- /only -->
<!-- only: frr -->
Every router also carries traffic of its own: your SSH session, monitoring, and
software updates, over a **management** port. A **management VRF** keeps that apart from the
traffic the router carries for customers.
<!-- /only -->

<!-- only: srl -->
A **management VRF** keeps the way *you* reach the router apart from the traffic it carries. The
management network can have its own default route (here learned by DHCP). If it shared a
table with customers, two things could go wrong. A customer's packet to an unknown destination
could follow that default route into your management network. And a bad route pushed into the
customer table could cut off your own SSH session.
<!-- /only -->
<!-- only: frr -->
The management network can have its own default route; on a real router it may be learned
by DHCP. The container platform gives every node one too, via `172.20.20.1` on eth0. PYITE deletes
it when a lab starts, so lab traffic can't leak out through the management network. That's why
`show ip route` on `r1` lists only the management subnet `172.20.20.0/24` on eth0.

If a management default route shared a table with customers, two things could go wrong. A
customer's packet to an unknown destination could follow it into your management network. And a
bad route pushed into the customer table could cut off your own session.

Some vendors ship a management VRF from the factory; Nokia SR Linux, for example, puts its
management port in a network-instance called `mgmt`. Linux doesn't: the management port eth0 sits
in the main table, which FRR calls VRF `default`.
<!-- /only -->

### See it happen

<!-- only: srl -->
**Predict:** `r1` itself pings `192.168.2.10`. Which answer does it get from the `default`
network-instance, from `red`, and from `mgmt`?
<!-- /only -->
<!-- only: frr -->
**Predict:** `r1` itself pings `192.168.2.10`. What happens from the `default` table, and from
VRF `red`?
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance mgmt route-table ipv4-unicast summary
show network-instance default route-table ipv4-unicast summary
ping 192.168.2.10 network-instance red -c 2
ping 192.168.2.10 network-instance default -c 2
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route
```

```bash on:r1
ping -c2 -W1 192.168.2.10
ip vrf exec red ping -c2 -W1 192.168.2.10
```
<!-- /only -->

### What happened

<!-- only: srl -->
In `red`, the ping works (and reaches `red2`; from `blue` it would reach `blue2`). The `default`
instance knows only `r1`'s loopback, so its ping gets no replies. `mgmt` has a default route via
`172.20.20.1` from DHCP, but no tenant can use it: it's in another table. Even the router's own
tools must say which table they mean.
<!-- /only -->
<!-- only: frr -->
From VRF `red` the ping works, and reaches `red2` (from `blue` it would reach `blue2`). From the
`default` table it fails at once with `ping: connect: Network unreachable`: that table holds the
loopback and the management subnet on eth0, and no route to `192.168.2.10` at all. (On a router whose
management network kept its default route, the ping would leave through eth0 instead and get no answer.) Even the router's own tools must say
which table they mean, which is what `ip vrf exec` does.
<!-- /only -->

<!-- only: srl -->
```show
title: Even the router's own ping picks a table
text: r1 pings 192.168.2.10 from three network-instances.
tables:
  "r1: network-instances":
    columns: [instance, route to 192.168.2.10]
    rows: [[red, "default via r2 (VLAN 10)"], [default, none], [mgmt, "default via 172.20.20.1 (management)"]]
simulate:
  - caption: In red, the ping follows Red's default route out VLAN 10, and red2 answers.
    send: [{path: [r1, r2, red2], label: "ping (red)", color: "#2b8a3e"}]
  - caption: In default, r1 has only its loopback, so there are no replies.
    send: [{from: r1, to: r2, label: "ping (default)", color: "#c92a2a", drop: "no route"}]
  - caption: mgmt has a default route, but it leads to the management network, which no tenant table can use. That separation is the point of a management VRF.
```

```show
title: r1's own pings, one table at a time
text: Step through Part 3's commands on r1 after Task 2.
simplifies: "Each route table cut to its default route (or its only route) and five of its columns; the ping summaries without their times."
scene: {type: terminal, host: "r1 (SR Linux)", prompt: "A:r1#", from: "routing-vrf-lite Part 3, SR Linux 25.10.1"}
simulate:
  - caption: "In red, the ping follows red's default route out ethernet-1/3.10, the VLAN 10 link to r2, and red2 answers both pings."
    run:
      cmd: ping 192.168.2.10 network-instance red -c 2
      out: |
        Using network instance red
        64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=5.37 ms
        64 bytes from 192.168.2.10: icmp_seq=2 ttl=63 time=2.90 ms
        2 packets transmitted, 2 received, 0% packet loss, time 1001ms
      hl: {"2 received": ok}
  - caption: "The default network-instance holds one route: r1's own loopback. There's no route to 192.168.2.10, so no replies."
    run:
      cmd: show network-instance default route-table ipv4-unicast summary
      out: |
        |           Prefix           | Route Type |  Active  |    Pref    |    Next-hop     |
        | 10.255.0.1/32              | host       | True     | 0          | None            |
        IPv4 routes total                    : 1
      hl: {"IPv4 routes total                    : 1": warn}
  - caption: "The ping in default gets nothing back."
    run:
      cmd: ping 192.168.2.10 network-instance default -c 2
      out: |
        Using network instance default
        2 packets transmitted, 0 received, 100% packet loss, time 1039ms
      hl: {"0 received": bad}
  - caption: "mgmt has a default route from DHCP, via 172.20.20.1 on mgmt0.0. It leads to the management network, not to any tenant, so this ping fails too. That separation is what a management VRF is for."
    run:
      cmd: show network-instance mgmt route-table ipv4-unicast summary
      out: |
        |           Prefix           | Route Type |  Active  |    Pref    | Next-hop (Type) |
        | 0.0.0.0/0                  | dhcp       | True     | 5          | 172.20.20.1     |
      hl: {"dhcp": info, "172.20.20.1": info}
  - caption: "The ping in mgmt: no replies either."
    run:
      cmd: ping 192.168.2.10 network-instance mgmt -c 2
      out: |
        Using network instance mgmt
        2 packets transmitted, 0 received, 100% packet loss, time 1001ms
      hl: {"0 received": bad}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Even the router's own ping picks a table
text: r1 pings 192.168.2.10 from the default table and with ip vrf exec red.
tables:
  "r1: tables":
    columns: [table, route to 192.168.2.10]
    rows: [[VRF red, "default via 10.0.1.1 (eth3.10)"], [default (main), "none (only 172.20.20.0/24 on eth0, management)"]]
simulate:
  - caption: ip vrf exec red runs the ping inside VRF red. It follows Red's default route out eth3.10, and red2 answers.
    send: [{path: [r1, r2, red2], label: "ping (VRF red)", color: "#2b8a3e"}]
  - caption: A plain ping uses the default table. It has the management subnet on eth0 but no route to 192.168.2.10, so the kernel refuses at once with Network unreachable.
    send: [{from: r1, to: r2, label: "ping (default)", color: "#c92a2a", drop: "no route in default table"}]
  - caption: Tenants live in their own VRFs, so no tenant packet could follow a management default route, which is the point of keeping management separate.
```
<!-- /only -->

```quiz
question: "Why put the management port in its own VRF?"
choices:
  - text: "So tenant traffic can't follow the management default route, and a bad tenant route can't cut off your SSH session"
    correct: true
    why: "The way you reach the router stays apart from the traffic it carries."
  - text: "Because management traffic needs a higher priority"
    why: "VRFs separate tables; they don't change priority."
  - text: "Because the management port has no IP address otherwise"
    why: "It has an address either way; the VRF decides which table uses it."
```

<!-- only: srl -->
On FRR the picture is reversed. Look at `r2`'s `show ip route vrf all`: its management port eth0
and its default route sit in VRF `default`, and the tenants got new VRFs. That's why Linux setups
that want a real management VRF create one called `mgmt` and move eth0 into it.
<!-- /only -->
<!-- only: frr -->
This lab keeps management in VRF `default` and the tenants in new VRFs, so a tenant can't reach the
management network. A real Linux router that wants a separate management VRF creates one, by
convention called `mgmt`, and moves eth0 into it; then the main table holds no management routes
at all.
<!-- /only -->

<details class="deeper"><summary>Going deeper: the router's own services need a VRF too</summary>

Moving management into its own VRF is easy to start and easy to get half right, because every service the router *originates* has to be told which table to use. Its packets don't arrive on an interface, so the ingress-interface rule can't choose a VRF for them.

| Service | What breaks if it isn't moved |
|---|---|
| SSH server | You can't log in through the management port |
| Network Time Protocol (NTP) client | The clock drifts, and logs and certificates go wrong later |
| Syslog and monitoring exports | Logs and alerts vanish quietly |
| Domain Name System (DNS) resolver | Names stop resolving for every other service |
| Remote authentication servers | Logins fall back to local accounts, or fail |

SR Linux binds these services to a network instance in their own configuration and ships with them in `mgmt`. On Linux and FRR, each daemon must be started in the VRF (`ip vrf exec mgmt …`) or bound to it in its own settings.

</details>

## Part 4 — Leaking routes, and what it costs

### The idea

Sometimes isolation is too much. Red has paid for the update server `srv`, which sits in a third
VRF, `shared`, on `r2`. To let Red reach it, you **leak** routes: you put a route in one VRF whose
next hop is in another.

A conversation needs both directions, so a leak is always two halves:

| In VRF | Add | So that |
|---|---|---|
| `red` | `192.168.3.0/24` → eth4 (in `shared`) | Red's packets reach `srv` |
| `shared` | `192.168.1.0/24` → `10.0.1.0` (in `red`), `192.168.2.0/24` → eth2 (in `red`) | `srv`'s replies reach Red |

FRR writes this as a static route with `nexthop-vrf`.

**Task 3.** Leak between VRF red and VRF shared on `r2`:

```on:r2
configure terminal
vrf red
 ip route 192.168.3.0/24 eth4 nexthop-vrf shared
exit-vrf
vrf shared
 ip route 192.168.1.0/24 10.0.1.0 nexthop-vrf red
 ip route 192.168.2.0/24 eth2 nexthop-vrf red
exit-vrf
end
```

```on:r2
show ip route vrf red 192.168.3.0/24
show ip route vrf shared
```

```bash on:red1
curl -s -m 3 http://192.168.3.10/
```

```bash on:blue1
curl -s -m 3 http://192.168.3.10/
```

Or run **red1 → shared server** and **blue1 → shared server** from **Tests**.

### What happened

<!-- only: srl -->
`red1` gets `hello from srv`. `blue1` gets nothing, as it should. Its curl fails at once, and `-s`
hides the error (`Failed to connect`). `r2`'s VRF blue has no route to `192.168.3.0/24`, so its
unreachable default rejects the packet with an Internet Control Message Protocol (ICMP)
unreachable. A traceroute from `blue1` ends at `10.0.2.1 !H`.
<!-- /only -->
<!-- only: frr -->
`red1` gets `hello from srv`. `blue1` gets nothing, as it should. `curl` fails at once (`-s` hides
its `Could not connect to server` message). `r2`'s VRF blue has no route to `192.168.3.0/24`, only
its `unreachable` default, so `r2` answers with an Internet Control Message Protocol (ICMP) Host
Unreachable. A traceroute from `blue1` ends at `10.0.2.1 !H`.
<!-- /only -->

In `show ip route vrf shared`, the leaked routes say `eth1.10 (vrf red)`. VRF shared now knows
about Red's networks, and nothing about Blue's. Leaking is a hole you cut on purpose, one prefix
at a time.

<!-- only: srl -->
```show
title: A leak needs both halves
text: Task 3 on r2. srv is 192.168.3.10 in VRF shared, on eth4.
tables:
  "r2: VRF shared":
    columns: [prefix, next hop]
    rows: [["192.168.3.0/24", eth4]]
simulate:
  - caption: red1's request reaches r2 in VRF red, which now has 192.168.3.0/24 via eth4 in VRF shared.
    send: [{path: [red1, r1, r2, srv], label: "dst 192.168.3.10", color: "#e8590c"}]
  - caption: Without the second half, srv's reply would die in VRF shared. With it, 192.168.1.0/24 points at 10.0.1.0 in VRF red.
    tables: {"r2: VRF shared": {set: [["192.168.1.0/24", "10.0.1.0 (vrf red)"], ["192.168.2.0/24", "eth2 (vrf red)"]]}}
    send: [{path: [srv, r2, r1, red1], label: "dst 192.168.1.10", color: "#c2255c"}]
  - caption: blue1 is still refused. r2's VRF blue has no leaked route, so its unreachable default rejects the packet. Blue's isolation is unchanged.
    send: [{path: [blue1, r1, r2], label: "dst 192.168.3.10", color: "#c92a2a", drop: "VRF blue: unreachable"}]
```

```show
title: The two halves in r2's tables
text: Step through r2's VRF tables before and after Task 3.
simplifies: "The routes that matter in each VRF, and FRR's codes and timers written out in words; r2's local /32 routes are left out."
scene:
  type: table
  from: "routing-vrf-lite Task 3, r2 show ip route vrf (FRR 10.4), curl and traceroute on red1 and blue1"
tables:
  "r2: VRF red":
    columns: [prefix, sent to]
    rows: []
  "r2: VRF shared":
    columns: [prefix, sent to]
    rows:
      - ["0.0.0.0/0", "unreachable (ICMP unreachable)"]
      - ["192.168.3.0/24", "eth4, connected"]
  "r2: VRF blue":
    columns: [prefix, sent to]
    rows:
      - ["0.0.0.0/0", "unreachable (ICMP unreachable)"]
      - ["192.168.1.0/24", "10.0.2.0, eth1.20"]
      - ["192.168.2.0/24", "eth3, connected"]
simulate:
  - caption: "Before Task 3, srv's network 192.168.3.0/24 is only in VRF shared. VRF shared and VRF blue each end in an unreachable default, so a lookup that finds nothing is refused."
    mark: {"r2: VRF shared": {"192.168.3.0/24": info}}
  - caption: "First half: VRF red gets a static route to 192.168.3.0/24 whose exit, eth4, is in VRF shared. Red's packets can now reach srv."
    tables: {"r2: VRF red": {set: [["192.168.3.0/24", "eth4 (vrf shared), static"]]}}
    mark: {"r2: VRF red": {"192.168.3.0/24": ok}}
  - caption: "Second half: VRF shared gets routes back to red's networks, through red's interfaces. red1's curl gets hello from srv."
    tables: {"r2: VRF shared": {set: [["192.168.1.0/24", "10.0.1.0, eth1.10 (vrf red)"], ["192.168.2.0/24", "eth2 (vrf red), connected"]]}}
    mark: {"r2: VRF shared": {"192.168.1.0/24": ok, "192.168.2.0/24": ok}}
  - caption: "VRF blue got nothing. blue1's packet for 192.168.3.10 hits blue's unreachable default: curl fails, and the traceroute ends at 10.0.2.1 !H. Shared knows nothing about blue either."
    mark: {"r2: VRF blue": {"0.0.0.0/0": bad}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A leak needs both halves
text: Task 3 on r2. srv is 192.168.3.10 in VRF shared, on eth4.
tables:
  "r2: VRF shared":
    columns: [prefix, next hop]
    rows: [["192.168.3.0/24", eth4]]
simulate:
  - caption: red1's request reaches r2 in VRF red, which now has 192.168.3.0/24 via eth4 in VRF shared.
    send: [{path: [red1, r1, r2, srv], label: "dst 192.168.3.10", color: "#e8590c"}]
  - caption: Without the second half, srv's reply would die in VRF shared. With it, 192.168.1.0/24 points at 10.0.1.0 in VRF red.
    tables: {"r2: VRF shared": {set: [["192.168.1.0/24", "10.0.1.0 (vrf red)"], ["192.168.2.0/24", "eth2 (vrf red)"]]}}
    send: [{path: [srv, r2, r1, red1], label: "dst 192.168.1.10", color: "#c2255c"}]
  - caption: blue1 is still refused. VRF blue on r2 has no leaked route, only its unreachable default, so Blue's isolation is unchanged.
    send: [{path: [blue1, r1, r2], label: "dst 192.168.3.10", color: "#c92a2a", drop: "VRF blue: unreachable"}]
```
<!-- /only -->

### What if Blue pays too?

Blue signs up for `srv` next month. The obvious move is to repeat the leak for Blue. **Predict:**
VRF shared now needs a route back to `192.168.1.0/24` for Red *and* for Blue. What does it do with
two?

```on:r2
configure terminal
vrf blue
 ip route 192.168.3.0/24 eth4 nexthop-vrf shared
exit-vrf
vrf shared
 ip route 192.168.1.0/24 10.0.2.0 nexthop-vrf blue
exit-vrf
end
```

```on:r2
show ip route vrf shared 192.168.1.0/24
```

```bash on:red1
curl -s -m 3 http://192.168.3.10/
```

```bash on:blue1
curl -s -m 3 http://192.168.3.10/
```

`show ip route vrf shared 192.168.1.0/24` lists two next hops, one in each VRF, as Equal-Cost
Multi-Path (ECMP). Now one tenant works and the other doesn't.

Which one is down to a hash, not to anything you configured: Linux's default multipath hash looks only at the source and destination addresses ([kernel ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html), fib_multipath_hash_policy). If it's Red, you just broke a paying customer who worked a
minute ago.

Why only one? A reply from `srv` to `192.168.1.10` looks exactly the same whoever asked, so the
hash sends every reply to the same tenant. `srv` simply can't tell two identical addresses apart,
and no routing trick fixes that. You need unique addresses, or Network Address Translation (NAT)
to make them unique before they reach `shared`.

```show
title: Two leaked copies of one prefix
text: Blue's leak is added too. VRF shared now has 192.168.1.0/24 twice.
tables:
  "r2: VRF shared":
    columns: [prefix, next hop]
    rows: [["192.168.1.0/24", "10.0.1.0 (vrf red), 10.0.2.0 (vrf blue): ECMP"]]
simulate:
  - caption: Both tenants' requests reach srv. Both have source address 192.168.1.10.
    send:
      - {path: [red1, r1, r2, srv], label: "src 192.168.1.10", color: "#c92a2a"}
      - {path: [blue1, r1, r2, srv], label: "src 192.168.1.10", color: "#1c7ed6", at: 0.4}
  - caption: Every reply has the same destination, 192.168.1.10, so the ECMP hash sends them all into one VRF. One tenant works; the other's replies go to the wrong tenant.
    send:
      - {path: [srv, r2, r1, blue1], label: "dst 192.168.1.10", color: "#2b8a3e"}
      - {path: [srv, r2, r1], label: "meant for red1", color: "#c92a2a", at: 0.5, drop: "hashed into VRF blue"}
```

Put things back so Red works again:

```on:r2
configure terminal
vrf blue
 no ip route 192.168.3.0/24 eth4 nexthop-vrf shared
exit-vrf
vrf shared
 no ip route 192.168.1.0/24 10.0.2.0 nexthop-vrf blue
exit-vrf
end
```

```mermaid
flowchart TD
  S["VRF shared: reply to 192.168.1.10"] --> Q{"which 192.168.1.0/24?"}
  Q -->|"next hop in red"| R["red1"]
  Q -->|"next hop in blue"| B["blue1"]
```

So leaking costs more than config lines:

- Every leak needs a route in each direction.
- Overlapping addresses can't be leaked into the same place.
- The shared VRF becomes a meeting point. If `srv` ever routed between its clients, Red and Blue
  could reach each other through it.

```quiz
question: "Task 3 adds a route in VRF red to srv. Why does VRF shared need routes too?"
choices:
  - text: "srv's replies are looked up in VRF shared, which otherwise has no route to Red's networks"
    correct: true
    why: "A conversation goes both ways, so every leak is two halves."
  - text: "So that Blue can reach srv"
    why: "The routes in shared point into VRF red only. Blue still has nothing."
  - text: "It doesn't; replies follow the request's path automatically"
    why: "Routers have no memory of the request. Each reply gets its own lookup."
```

```quiz
question: "Red and Blue both use 192.168.1.0/24. What actually fixes sharing srv with both?"
choices:
  - text: "Unique addresses, or NAT before the traffic reaches VRF shared"
    correct: true
    why: "srv can't tell two identical addresses apart, so no routing trick helps."
  - text: "Giving the Blue leak a better distance"
    why: "Then only Blue works and Red breaks."
  - text: "Turning ECMP off"
    why: "Then one tenant wins permanently; the other still can't be reached."
```

<details class="deeper"><summary>Going deeper: leaking at scale, and the fix for overlapping tenants</summary>

Static leaks like Task 3's work for one shared service. Larger networks leak with BGP instead:

- In a BGP/MPLS L3VPN (RFC 4364 §4.3), every VRF exports its routes tagged with one or more **route targets**, extended communities such as `65000:100`, and imports the routes carrying the targets it lists. A shared-services VRF imports every tenant's target and exports its own target, which every tenant imports. That's a hub-and-spoke arrangement (RFC 4364 §4.3.5), set up once per VRF instead of once per prefix.
- FRR can leak between VRFs on one router the same way, with `import vrf` under a BGP VRF's address family.

Neither fixes the overlap problem from the "What if" experiment: two tenants' identical addresses still can't both be reached from one table. One fix is **source NAT at the edge of the shared VRF**: each tenant's traffic toward `srv` is translated to an address from a pool unique to that tenant (say Red to `100.64.1.0/24`, Blue to `100.64.2.0/24`), so `srv` replies to distinct addresses and the shared VRF can route each reply back. The cost is the usual NAT cost: the server sees translated addresses, and protocols that carry addresses inside their payload need help.

</details>

## Implementation notes

<!-- only: srl -->
- **Building a VRF.** SR Linux: one `network-instance` of type `ip-vrf`, with interfaces and
  routes inside it. FRR: the VRF is a Linux device (`ip link add blue type vrf table 20`) and
  interfaces join it with `ip link set eth3 master blue`. FRR can't create the device itself; this
  lab does it at boot (see `r2`'s `exec` lines in `lab.yaml`). Then frr.conf refers to it with
  `vrf blue` and `interface eth3 vrf blue`.
<!-- /only -->
<!-- only: frr -->
- **Building a VRF.** The VRF is a Linux device (`ip link add blue type vrf table 20`), and
  interfaces join it with `ip link set eth2 master blue`. FRR can't create the device itself; this
  lab does it at boot for Red (see the `exec` lines in `lab.yaml`) and in `r1`'s shell for Blue.
  Then FRR refers to it with `vrf blue` and `interface eth2 vrf blue`. Other routers (Cisco
  `vrf definition`, Nokia SR Linux `network-instance` of type `ip-vrf`) build the VRF in their own
  configuration.
<!-- /only -->
- **An empty VRF on Linux falls through.** A Linux VRF table with no matching route lets the
  lookup continue to the next table. Each VRF here starts with
  `unreachable default metric 4278198272`, the kernel documentation's advice, so a missing route
  drops the packet instead of leaking into the main table. You saw it as `K>* 0.0.0.0/0 [255/8192]
  unreachable` in `show ip route vrf blue`.
<!-- only: srl -->
- **Overlap check.** SR Linux rejects overlapping subnets in one network-instance at commit time,
  as you saw in Part 1. Keep the same discipline on FRR yourself: plan addresses per VRF.
<!-- /only -->
<!-- only: frr -->
- **Overlap check.** Linux and FRR accept two interfaces with the same subnet in one VRF, as you
  saw in Part 1, and route by whichever connected route comes first. Some routers (Nokia SR Linux
  among them) reject the overlap at commit time. On FRR keep that discipline yourself: plan
  addresses per VRF.
<!-- /only -->

## Summary

- One routing table can't hold two tenants that use the same addresses, because a destination has to mean one place. A VRF gives each tenant its own table.
<!-- only: srl -->
- You tried to put both ports in one VRF, and SR Linux refused the commit. In a VRF of its own, Blue's copy of the address worked.
<!-- /only -->
<!-- only: frr -->
- You put both ports in one VRF, and Linux accepted it but sent Blue's replies onto Red's LAN. In a VRF of its own, Blue's copy of the address worked.
<!-- /only -->
- The ingress interface picks the VRF. Nothing in the packet's IP header does.
- VRF-lite carries VRFs between routers by giving each one its own VLAN subinterface on every link. You saw two packets with identical addresses reach two different servers because their tags differed.
- VRF-lite needs no extra protocol, but every tenant needs a subinterface, a subnet and routing on every link. A BGP/MPLS L3VPN keeps the VRFs at the edge only.
- On Linux, a VRF table with no matching route falls through to the main table, so each VRF gets an unreachable default route.
- A management VRF keeps your own access apart: tenants can't follow the management default route, and a bad tenant route can't cut off your session.
- A route leak needs two halves, one for the requests and one for the replies. You leaked two tenants with the same subnet into one VRF, and only one of them kept working. The fix is unique addresses, or NAT before the shared VRF.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual Routing and Forwarding (VRF) | a separate routing table in one router, plus the interfaces that use it | One router, several routing tables |
| Ingress interface | the interface a packet arrived on, which decides the VRF | One router, several routing tables |
<!-- only: srl -->
| Network instance | SR Linux's name for a separate routing table; a VRF is one of type ip-vrf | How each router in this lab builds a VRF |
| VRF device | the Linux kernel interface that ties a VRF to its own kernel routing table | How each router in this lab builds a VRF |
| Unreachable default | the low-priority route that drops a VRF's unrouted packets instead of letting them reach the main table | How each router in this lab builds a VRF |
<!-- /only -->
<!-- only: frr -->
| VRF device | the Linux kernel interface that ties a VRF to its own kernel routing table | How FRR builds a VRF on Linux |
| Unreachable default | the low-priority route that drops a VRF's unrouted packets instead of letting them reach the main table | How FRR builds a VRF on Linux |
<!-- /only -->
| VRF-lite | giving each VRF its own subinterface and subnet on every link between routers | VRF-lite: carrying VRFs across a link |
| 802.1Q tag | the 4-byte VLAN tag that tells the receiving router which VRF a frame belongs to | VRF-lite: carrying VRFs across a link |
| Layer 3 Virtual Private Network (L3VPN) | the provider design in which MPLS labels identify the VRF and core routers hold no tenant VRFs | VRF-lite: carrying VRFs across a link |
| Management VRF | a VRF for the router's out-of-band management port, apart from tenant tables | The management VRF |
| Route leaking | installing a route in one VRF whose next hop is in another VRF's table | Leaking routes between VRFs |

## Verify

<!-- only: srl -->
```console
labctl check routing-vrf-lite
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-vrf-lite-frr
```
<!-- /only -->

## Further consideration

1. You have 40 tenants across 6 routers in a chain. Count the subinterfaces, addresses and static
   routes VRF-lite needs. At what point would you move to an MPLS L3VPN, and what does that change
   at the edge routers, and in the middle?
2. Red and Blue both need the update server, and neither will renumber. Where would you put the
   NAT, and what would each tenant, and `srv`'s logs, see?
3. A firewall team proposes leaking everything into one shared VRF where their firewall sits, and
   letting the firewall decide who talks to whom. What do you gain, and what new single point of
   failure, or of compromise, do you create?
4. Your management VRF has its own default route. A monitoring server in a tenant VRF needs to
   poll the routers. Would you leak, give the monitoring server a management-network address, or
   something else? Why?

## Reference

- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private address space, why two networks end up with the same prefixes (Scenario, Part 1)
- [RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3): VRFs, one forwarding table per attached site, and the L3VPN that replaces VRF-lite's per-link VLANs (Parts 1–2)
- [IEEE 802.1Q](https://standards.ieee.org/ieee/802.1Q/10323/): VLAN tagging, the label VRF-lite uses on a shared link (Part 2)
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices and tables, enslaving interfaces (connected and local routes move into the VRF table), the `l3mdev` rule added at preference 1000 with the first VRF, and the suggested `unreachable default metric 4278198272` (Concepts, kernel fold, Implementation notes)
<!-- only: srl -->
- [SR Linux 25.7: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): `ip-vrf` and default network-instances, interfaces in a network-instance (Parts 1–2)
- [SR Linux 25.3: system management](https://documentation.nokia.com/srlinux/25-3/books/config-basics/system-management.html): the `mgmt` network-instance (Part 3)
<!-- /only -->
<!-- only: frr -->
- [SR Linux 25.3: system management](https://documentation.nokia.com/srlinux/25-3/books/config-basics/system-management.html): the `mgmt` network-instance, a factory management VRF (Part 3)
<!-- /only -->
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): `ip route ... nexthop-vrf` for leaking (Part 4)
- [FRR: zebra VRF](https://docs.frrouting.org/en/latest/zebra.html): how FRR uses Linux VRF devices (Implementation notes)
- [RFC 4364 §4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3): route targets controlling which VRFs import which routes (leaking fold)
- [FRR: BGP, VRF route leaking](https://docs.frrouting.org/en/latest/bgp.html): `import vrf` under a VRF's address family (leaking fold)
- [FRR source, `zebra/rt_netlink.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.c): kernel route metric read as distance (top 8 bits) and metric (low 24 bits), so 4278198272 shows as `[255/8192]` (kernel fold, Implementation notes)
- E. Rosen and Y. Rekhter, [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html), March 1999, §1.3 and §3: overlapping address spaces and per-site forwarding tables in provider edge routers (Introduction)
- E. Rosen and Y. Rekhter, [RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3), February 2006: the name "VPN Routing and Forwarding tables" (Introduction)
- [Linux drivers/net/vrf.c](https://github.com/torvalds/linux/blob/master/drivers/net/vrf.c): the VRF driver's 2015 copyright lines, Cumulus Networks, Shrijeet Mukherjee and David Ahern (Introduction)
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html), opening section: the multi-tenancy use case (Introduction)
- [Cisco: Inter-Switch Link and IEEE 802.1Q Frame Format](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.html): the 802.1Q tag is 4 bytes, with a 16-bit TPID of 0x8100 and a 12-bit VLAN ID (Part 2)
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): fib_multipath_hash_policy default 0, the Layer 3 hash (Part 4 "What if")
- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.5): hub-and-spoke VPNs built with Route Targets (leaking fold)
