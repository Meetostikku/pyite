# VRF-lite: several routing tables in one router

## Before you start

- `routing-static`: route tables, static routes and next hops on Nokia SR Linux and FRRouting (FRR).
- `switching-vlans`: Institute of Electrical and Electronics Engineers (IEEE) 802.1Q tags, one link carrying several Virtual LANs (VLANs).

## Scenario

You run the network for a shared office building. Two companies rent floors, **Red** and
**Blue**, and both also rent racks in your data center across town. Your building router `r1`
(SR Linux) connects to your data-center router `r2` (FRR) over one link, split
into one Virtual LAN (VLAN) per company.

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
| `r1` | building router, SR Linux | e1-1 `192.168.1.1/24` (Red), e1-2 `192.168.1.1/24` (Blue), e1-3 to r2: VLAN 10 `10.0.1.0/31` (Red), VLAN 20 `10.0.2.0/31` (Blue, Task 2), system0 `10.255.0.1/32` |
| `r2` | data-center router, FRR | eth1.10 `10.0.1.1/31` (Red), eth1.20 `10.0.2.1/31` (Blue), eth2 `192.168.2.1/24` (Red), eth3 `192.168.2.1/24` (Blue), eth4 `192.168.3.1/24` (shared), lo `10.255.0.2/32` |
| `red2` | Red server, data center | eth1 `192.168.2.10/24` |
| `blue2` | Blue server, data center | eth1 `192.168.2.10/24` (same as Red!) |
| `srv` | shared update server | eth1 `192.168.3.10/24` |

Every host runs a tiny web server whose page says who it is (`hello from red2`), so you can always
tell which of two identical addresses answered.

## Concepts for this lab

If you want the full background on Virtual Routing and Forwarding (VRF), tunnels, and Policy-Based Routing (PBR), read `routing-reading-isolation-tunnels-and-policy`. Everything you need for this lab is taught here.

### Virtual Routing and Forwarding (VRF) architecture

A standard router maintains a single Routing Information Base (RIB) and Forwarding Information Base (FIB), so every connected subnet must be unique. If two tenants both reuse Request for Comments (RFC) 1918 private space (`192.168.1.0/24`), a single table cannot decide which port owns `192.168.1.10`.

A **VRF** virtualizes the Layer 3 forwarding plane inside one physical router, much like giving two companies in the same building separate locked mail rooms. Each VRF has its own independent RIB, FIB, Address Resolution Protocol (ARP) / Neighbor Discovery (ND) cache, and bound set of interfaces. When a packet arrives on an interface, the router determines which VRF owns that ingress interface, looks up the destination Internet Protocol (IP) address **only** in that VRF's FIB, and forwards out an egress interface belonging to that same VRF.

Platforms implement VRFs differently under the hood:

- **Nokia SR Linux:** each VRF is a `network-instance` of `type ip-vrf` (alongside the built-in `default` and out-of-band `mgmt` instances). Subnet overlap checks run per network-instance at commit time, so two `ip-vrf` instances can hold identical addresses simultaneously.
- **FRRouting (FRR) on Linux:** each VRF is a Linux kernel VRF device (`ip link add blue type vrf table 20`) enslaved to a dedicated kernel routing table, selected by a kernel `ip rule` (`l3mdev`). Because an empty Linux VRF table falls through to the `main` routing table if no route matches, best practice installs a low-priority `unreachable default` route (`metric 8192`) inside every VRF so unrouted tenant traffic drops cleanly instead of leaking into `main`.

### VRF-lite: extending isolation across links with 802.1Q

A VRF exists only inside one router, and Internet Protocol (IP) headers carry no VRF identifier field. When `r1` forwards a packet addressed to `192.168.2.10` across the trunk to `r2`, the IP header gives `r2` no clue whether the packet came from Red or Blue.

**VRF-lite** solves this hop-by-hop at Layer 2 by dedicating one **Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) subinterface** (4-byte tag with Tag Protocol Identifier `0x8100` and a 12-bit VLAN ID) and one point-to-point subnet per VRF on every inter-router link. On `r1–r2`, VLAN 10 maps to `red` (`10.0.1.0/31`) and VLAN 20 maps to `blue` (`10.0.2.0/31`). When `r2` receives a frame tagged `vlan 20`, it lands on `eth1.20` (bound to VRF `blue`) and is looked up strictly in Blue's FIB.

```figure
type: header
title: 802.1Q tagged Ethernet frame (IEEE 802.1Q) on the r1-r2 trunk, carrying VLAN 20 (blue)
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

VRF-lite needs zero extra signaling protocols, making it ideal for campuses and small multi-tenant buildings. Its weakness is operational scale: serving $N$ tenants across $L$ inter-router links requires $N \times L$ VLAN subinterfaces, subnets, and per-VRF routing instances (for example, 10 tenants across 4 core links demands 40 subinterfaces and 40 peering sessions). Service providers replace VRF-lite in the core with Border Gateway Protocol / Multiprotocol Label Switching (BGP/MPLS) Layer 3 Virtual Private Networks (L3VPN, RFC 4364), where MPLS labels identify the VRF across a core that never configures tenant VRFs at all.

### Management VRF and inter-VRF route leaking

Placing a router's out-of-band management port in a dedicated **management VRF** (`mgmt` on SR Linux) keeps Secure Shell (SSH) access and Dynamic Host Configuration Protocol (DHCP) default routes completely isolated from tenant routing tables. A tenant packet with an unknown destination can never follow the management default route, and a bad tenant route can never cut off operator access.

When a tenant must reach a shared service living in another VRF, operators configure **inter-VRF route leaking** (`ip route ... nexthop-vrf` in FRR): installing a route in one VRF whose next hop resolves in a different VRF's table. Two rules apply to every leak:

1. **Leaking must be bidirectional:** the tenant VRF needs a route into the shared VRF for requests, *and* the shared VRF needs a return route back into the tenant VRF for replies.
2. **Overlapping addresses cannot share a VRF without translation:** if both Red (`192.168.1.0/24`) and Blue (`192.168.1.0/24`) were leaked into `shared`, `shared` would hold Equal-Cost Multi-Path (ECMP) routes for `192.168.1.0/24` pointing to both VRFs and hash replies unpredictably unless Network Address Translation (NAT) gives each tenant a unique address first.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `Type: ip-vrf` (SR Linux `show network-instance summary`) | Confirms an isolated Layer 3 VRF instance |
| `vrf blue id ... table 20` (FRR `show vrf`) | Maps the FRR VRF name to its Linux kernel routing table ID |
| `K>* 0.0.0.0/0 [255/8192] unreachable` (`show ip route vrf`) | Kernel fallback rule preventing unrouted VRF packets from leaking to `main` |
| `eth1.10 (vrf red)` (`show ip route vrf shared`) | Leaked route whose egress next hop resolves inside another VRF |
| `vlan 10` / `vlan 20` (`tcpdump -eni eth1`) | 802.1Q tag distinguishing Red and Blue packets sharing identical IP headers |

## Part 1 — One table can't hold two of the same address

### The idea

A router has one routing table by default, and a table is a list of "to reach this prefix, go
there". It can't say "`192.168.1.0/24` is out of e1-1, and also out of e1-2": a destination has to
mean one place. Private addresses (Request for Comments (RFC) 1918) get reused everywhere, so the moment you serve two
customers, or merge two companies, you meet the same prefix twice.

The fix is to give each customer its own table. A **Virtual Routing and Forwarding (VRF)**
instance is a separate routing table plus the interfaces that use it. A packet arriving on an
interface is looked up only in that interface's VRF. It's like two companies sharing a mail room
with separate pigeonholes: the same flat number can exist in each, and post never crosses over.

On SR Linux a VRF is a **network-instance** of type `ip-vrf`. `r1` already has one for Red:

```on:r1
show network-instance summary
show network-instance red route-table ipv4-unicast summary
```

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

Red's table holds Red's Local Area Network (LAN) (`192.168.1.0/24` on ethernet-1/1.0), its link to `r2`, and a default
route to `r2`. Blue's port, ethernet-1/2.0, already has `192.168.1.1/24`, but it isn't in any
network-instance yet, so it routes nothing.

### See it happen

**Predict:** the quick fix would be to put Blue's port into Red's VRF too. What will SR Linux say?

```on:r1
enter candidate
set / network-instance red interface ethernet-1/2.0
commit now
discard now
```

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

```bash on:blue1
ping -c3 -W1 192.168.1.1
```

```bash on:red1
ping -c3 -W1 192.168.1.1
```

### What happened

The commit works this time, and both hosts get replies from `192.168.1.1`. `r1` now owns that
address twice, once per VRF, and the replies are correct because each Echo Request is answered
inside the VRF it arrived in. The overlap check is per network-instance: inside `blue`,
`192.168.1.0/24` is unique.

Blue can reach only its gateway so far. Its table has nothing but its own LAN: try
`show network-instance blue route-table ipv4-unicast summary`.

## Part 2 — VRF-lite: carrying a VRF to the next router

### The idea

A VRF lives inside one router. When Blue's traffic leaves `r1` for `r2`, `r2` has to know which
VRF the packet belongs to, and the Internet Protocol (IP) header doesn't say: Red's and Blue's packets have the very
same addresses.

**VRF-lite** answers with the simplest possible label: a separate link per VRF. You don't need
separate cables; one cable split into VLAN subinterfaces works. Red uses VLAN 10 on the `r1`–`r2`
link and Blue will use VLAN 20. Each router puts the VLAN 10 subinterface in VRF red and the
VLAN 20 one in VRF blue, so the 802.1Q tag tells the receiver which table to use. "Lite" means no
extra protocol: just VRFs, VLANs and ordinary routing in each VRF.

`r2` is already set up for Blue (FRR on Linux, where each VRF is a Linux device with its own
table):

```on:r2
show vrf
show ip route vrf blue
```

`r2`'s Blue table has a route back to `192.168.1.0/24` via `10.0.2.0`, which is `r1`'s end of
VLAN 20. That end doesn't exist yet.

```show
title: One cable, two tables
text: Same addresses, different tags. The VLAN tag on the r1–r2 link is the only thing that tells r2 which VRF a packet is in.
simulate:
  - {path: [red1, r1, r2, red2], label: "VLAN 10 → 192.168.2.10", color: "#e8590c", at: 0}
  - {path: [blue1, r1, r2, blue2], label: "VLAN 20 → 192.168.2.10", color: "#1c7ed6", at: 1.5}
```

**Predict:** once Blue's VLAN 20 is up and `blue1` asks for `http://192.168.2.10/`, which server
answers: `red2` or `blue2`? What decides it at `r1`, and what decides it at `r2`?

**Task 2.** Add Blue's subinterface on the `r1`–`r2` link (VLAN 20), put it in VRF blue, and give
Blue a default route to `r2`:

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

```on:r1
show network-instance blue route-table ipv4-unicast summary
```

```bash on:blue1
curl -s -m 3 http://192.168.2.10/
traceroute -n -q1 -w1 192.168.2.10
```

```bash on:red1
curl -s -m 3 http://192.168.2.10/
traceroute -n -q1 -w1 192.168.2.10
```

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

At `r1` the decision was made by the incoming port: ethernet-1/2.0 belongs to blue, so the lookup
used Blue's default route, out of ethernet-1/3.20. At `r2` the incoming subinterface decided:
eth1.20 is in VRF blue, whose table says `192.168.2.0/24` is on eth3, where `blue2` lives.

Notice the next-hop-group is called `to-r2` in both VRFs. Names, like addresses, only have to be
unique inside one network-instance.

The catch is scale. Every VRF needs its own subinterface, address and routes *on every link it
crosses*. Three routers in a row and ten tenants is twenty subinterfaces and twenty routing setups
just for the two links. Large networks replace the per-link VLAN with a label that the core
doesn't need to understand: that's the Border Gateway Protocol / Multiprotocol Label Switching
(BGP/MPLS) Layer 3 Virtual Private Network (L3VPN, RFC 4364), which you'll build in `mpls-l3vpn`. The VRFs at the
edge stay exactly as you just built them.

## Part 3 — The VRF you already had: management

### The idea

Look back at `show network-instance summary`: before you made `blue`, there were already two
network-instances besides red: `default` and `mgmt`. SR Linux puts its management port in a VRF
of its own from the factory.

A **management VRF** keeps the way *you* reach the router apart from the traffic it carries. The
management network usually has its own default route (here learned by Dynamic Host Configuration
Protocol, DHCP). If it shared a table with customers, a customer's packet to an unknown
destination could follow that default route into your management network, and a bad route pushed
into the customer table could cut off your own Secure Shell (SSH) session.

### See it happen

**Predict:** `r1` itself pings `192.168.2.10`. Which answer does it get from the `default`
network-instance, from `red`, and from `mgmt`?

```on:r1
show network-instance mgmt route-table ipv4-unicast summary
show network-instance default route-table ipv4-unicast summary
ping 192.168.2.10 network-instance red -c 2
ping 192.168.2.10 network-instance default -c 2
```

### What happened

In `red`, the ping works (and reaches `red2`; from `blue` it would reach `blue2`). The `default`
instance knows only `r1`'s loopback, so its ping gets no replies. `mgmt` has a default route via
`172.20.20.1` from DHCP, but no tenant can use it: it's in another table. Even the router's own
tools must say which table they mean.

On FRR the picture is reversed. Look at `r2`'s `show ip route vrf all`: its management port eth0
and its default route sit in VRF `default`, and the tenants got new VRFs. That's why Linux setups
that want a real management VRF create one called `mgmt` and move eth0 into it.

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

### What happened

`red1` gets `hello from srv`. `blue1` times out, as it should. In `show ip route vrf shared`, the
leaked routes say `eth1.10 (vrf red)`: VRF shared now knows about Red's networks, and nothing
about Blue's. Leaking is a hole you cut on purpose, one prefix at a time.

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
Multi-Path (ECMP). Now one tenant works and the other doesn't. Which one is down to a hash, and it
can change from one deploy to the next; if it's Red, you just broke a paying customer who worked a
minute ago.

A reply from `srv` to `192.168.1.10` looks exactly the same
whoever asked, so the hash sends every reply to the same tenant. `srv` simply can't tell two
identical addresses apart, and no routing trick fixes that: you need unique addresses, or Network
Address Translation (NAT) to make them unique before they reach `shared`.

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

So leaking costs more than config lines. Every leak needs a route in each direction; overlapping
addresses can't be leaked into the same place; and the shared VRF becomes a meeting point, so if
`srv` ever routed between its clients, Red and Blue could reach each other through it.

## Implementation notes

- **Building a VRF.** SR Linux: one `network-instance` of type `ip-vrf`, with interfaces and
  routes inside it. FRR: the VRF is a Linux device (`ip link add blue type vrf table 20`) and
  interfaces join it with `ip link set eth3 master blue`. FRR can't create the device itself; this
  lab does it at boot (see `r2`'s `exec` lines in `lab.yaml`). Then frr.conf refers to it with
  `vrf blue` and `interface eth3 vrf blue`.
- **An empty VRF on Linux falls through.** A Linux VRF table with no matching route lets the
  lookup continue to the next table. Each VRF here starts with
  `unreachable default metric 4278198272`, the kernel documentation's advice, so a missing route
  drops the packet instead of leaking into the main table. You saw it as `K>* 0.0.0.0/0 [255/8192]
  unreachable` in `show ip route vrf blue`.
- **Overlap check.** SR Linux rejects overlapping subnets in one network-instance at commit time,
  as you saw in Part 1. Keep the same discipline on FRR yourself: plan addresses per VRF.

## Verify

```console
labctl check routing-vrf-lite
```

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

- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): private address space, why two networks end up with the same prefixes (Scenario, Part 1)
- [RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364#section-3): VRFs, one forwarding table per attached site, and the L3VPN that replaces VRF-lite's per-link VLANs (Parts 1–2)
- [IEEE 802.1Q](https://standards.ieee.org/ieee/802.1Q/10323/): VLAN tagging, the label VRF-lite uses on a shared link (Part 2)
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, tables, enslaving interfaces, the unreachable default (Implementation notes)
- [SR Linux 25.7: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): `ip-vrf` and default network-instances, interfaces in a network-instance (Parts 1–2)
- [SR Linux 25.3: system management](https://documentation.nokia.com/srlinux/25-3/books/config-basics/system-management.html): the `mgmt` network-instance (Part 3)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): `ip route ... nexthop-vrf` for leaking (Part 4)
- [FRR: zebra VRF](https://docs.frrouting.org/en/latest/zebra.html): how FRR uses Linux VRF devices (Implementation notes)
