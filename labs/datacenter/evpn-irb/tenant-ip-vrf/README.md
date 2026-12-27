# The tenant IP-VRF

## Before you start

- `dc-evpn-irb-anycast-gateways`: distributed anycast gateway interfaces `irb0.10` and `irb0.20`.

## Scenario

`irb0.10` (`192.168.10.1/24`) on `leaf1` and `irb0.20` (`192.168.20.1/24`) on `leaf2` are attached to their local Media Access Control Virtual Routing and Forwarding (MAC-VRF) bridge domains. But neither host can ping its gateway yet. The Layer 3 (L3) face of each Integrated Routing and Bridging (IRB) interface is still unattached. In this lab you create Tenant A's private Internet Protocol Virtual Routing and Forwarding (IP-VRF) table and bring both gateways up.

| Node | IP-VRF | Attached IRB | Host |
|------|--------|--------------|------|
| `leaf1` | `tenant-a` | `irb0.10` (`192.168.10.1/24`) | `h1` (`192.168.10.10/24`) |
| `leaf2` | `tenant-a` | `irb0.20` (`192.168.20.1/24`) | `h2` (`192.168.20.20/24`) |

## Concepts for this lab

In lab 1 you created the Layer 2 face of `irb0.10` and `irb0.20`. Here you attach their Layer 3 face to a tenant **IP-VRF**. For the full Ethernet Virtual Private Network (EVPN) routing architecture, read `dc-reading-evpn-irb-border`.

### Isolating tenant routing from the underlay

**The problem.** Every leaf's `default` network instance belongs to the fabric underlay. It holds the `10.0.x.x` links and the `10.255.0.x` loopbacks. Each loopback is the address of a VXLAN Tunnel Endpoint (VTEP): a leaf's end of a Virtual Extensible LAN (VXLAN) tunnel. Putting customer gateways in `default` would cause two problems:

- Tenant servers could reach the fabric's own infrastructure addresses.
- Two tenants couldn't reuse overlapping Request for Comments (RFC) 1918 subnets on the same leaf.

**The fix.** An **IP-VRF** (RFC 9135 §3) gives one tenant its own routing table on the leaf. Precisely, it is an independent Layer 3 Routing Information Base (RIB), Forwarding Information Base (FIB) and Address Resolution Protocol (ARP) neighbor table.

For example, Tenant A and Tenant B can both use `192.168.10.0/24`, with gateway `192.168.10.1`, on `leaf1` at the same time. Each tenant gets its own `mac-vrf`, its own `irb0` subinterface and its own `ip-vrf`. Their routes and packets never cross, unless an operator deliberately leaks routes or routes them through a firewall.

```show
title: Two tenants, one subnet, no collision
text: Simulated. Imagine leaf1 also served Tenant B with the same 192.168.10.0/24; this lab builds Tenant A only.
tables:
  "leaf1: tenant-a routes":
    columns: [prefix, interface]
    rows:
      - [192.168.10.0/24, irb0.10]
  "leaf1: tenant-b routes":
    columns: [prefix, interface]
    rows:
      - [192.168.10.0/24, irb1.10]
  "leaf1: default routes":
    columns: [prefix, interface]
    rows:
      - [10.255.0.12/32, "ethernet-1/1.0, -1/2.0"]
simulate:
  - caption: h1's packet arrives on a port in mac-vrf vlan10, whose IRB is in tenant-a, so leaf1 looks it up in tenant-a's table only.
    send: [{from: h1, to: leaf1, label: "dst 192.168.10.x", color: "#e8590c"}]
    ports: {leaf1:e1-3: {text: tenant-a, tone: info}}
  - caption: A Tenant B server with the very same addresses would be looked up in tenant-b's table. The identical prefixes never meet.
  - caption: Neither tenant can see the default table, so h1 can't even address the fabric's VTEP loopbacks such as 10.255.0.12.
    send: [{from: h1, to: leaf1, label: "dst 10.255.0.12", color: "#c92a2a", drop: "no route in tenant-a"}]
```

In a throwaway run of this lab, a second ip-vrf, `tenant-b`, was added on `leaf1` with a loopback holding the same `192.168.10.1/24`. These are the tables `leaf1` printed:

```show
title: The same prefix in two ip-vrfs, measured
text: leaf1 after Task 1, plus a throwaway tenant-b with lo1.0 at 192.168.10.1/24. Read with show network-instance … route-table ipv4-unicast.
simplifies: Each table is cut to prefix, route type and next-hop interface; the /32 host routes for .1 and .255 are left out.
scene:
  type: table
  from: "dc-evpn-irb-tenant-ip-vrf, throwaway run with a second ip-vrf on leaf1"
tables:
  "leaf1: tenant-a":
    columns: [prefix, type, interface]
    rows:
      - [192.168.10.0/24, local, irb0.10]
  "leaf1: tenant-b (throwaway)":
    columns: [prefix, type, interface]
    rows: []
  "leaf1: default":
    columns: [prefix, type, interface]
    rows:
      - [10.255.0.12/32, bgp, "ethernet-1/1.0, -1/2.0"]
simulate:
  - caption: "After Task 1, tenant-a's table holds h1's subnet, 192.168.10.0/24, on the IRB irb0.10. It is a local route: the IRB's own subnet."
    mark: {"leaf1: tenant-a": {192.168.10.0/24: info}}
  - caption: "Add tenant-b with lo1.0 at 192.168.10.1/24, the very same address. The commit is accepted, and tenant-b gets its own 192.168.10.0/24, on lo1.0. Nothing clashes: each ip-vrf is a separate table."
    tables: {"leaf1: tenant-b (throwaway)": {set: [[192.168.10.0/24, local, lo1.0]]}}
    mark: {"leaf1: tenant-a": {192.168.10.0/24: ok}, "leaf1: tenant-b (throwaway)": {192.168.10.0/24: ok}}
  - caption: "The default table holds the fabric: leaf2's VTEP loopback 10.255.0.12/32 over both uplinks. Looking the same prefix up in tenant-a prints nothing at all: the tenant can't see the fabric's addresses."
    mark: {"leaf1: default": {10.255.0.12/32: warn}}
  - caption: "From h1, a ping to its gateway 192.168.10.1 answers in 7.42 ms. A ping to 10.255.0.12 doesn't even leave h1: Network unreachable."
    mark: {"leaf1: tenant-a": {192.168.10.0/24: ok}, "leaf1: default": {10.255.0.12/32: muted}}
```

### What attaching the IRB changes

The moment you attach `irb0.10` to `ip-vrf tenant-a`, both faces of `irb0.10` are connected. The gateway starts answering ARP and routing. (SR Linux already showed it oper `up` after the previous lab.) SR Linux also installs three preference-`0` routes into `tenant-a`'s route table on its own:

| Prefix | `Route Type` | What it is |
|---|---|---|
| `192.168.10.0/24` | `local` | the connected subnet, pointing at `irb0.10` |
| `192.168.10.1/32` | `host` | the leaf's own gateway address |
| `192.168.10.255/32` | `host` | the subnet's broadcast address |

**Follow a ping to the gateway.** Here is what happens when `h1` (`192.168.10.10`) pings `192.168.10.1`:

1. `h1` broadcasts an ARP request on `vlan10`. `mac-vrf vlan10` delivers it to `irb0.10`.
2. `ip-vrf tenant-a` replies with the shared anycast Media Access Control (MAC) address, `00:00:5e:00:01:01`.
3. `h1` sends an Internet Control Message Protocol (ICMP) Echo Request addressed to `00:00:5e:00:01:01`.
4. `leaf1` matches its `host` route `192.168.10.1/32` inside `tenant-a` and returns an Echo Reply.

Local Layer 3 gateway forwarding works, and `default` stays untouched.

**The far subnet is still unknown.** `h1` still can't reach `h2` (`192.168.20.20`). Each leaf's `ip-vrf tenant-a` is purely local for now. It needs two more things: a routed VXLAN tunnel, called a Layer 3 VXLAN Network Identifier (VNI), and Border Gateway Protocol (BGP) EVPN Route Type 5. So if `h1` pings `192.168.20.20` now, `leaf1` finds no matching prefix in `tenant-a`'s FIB. It at once returns an ICMP `Destination Net Unreachable` error. It doesn't forward the packet into the underlay or the default routing table.

```show
title: The gateway answers, but the far subnet is unknown
text: Simulated. After this lab's task, leaf1's tenant-a holds only its own subnet.
tables:
  "leaf1: tenant-a route table":
    columns: [prefix, type, interface]
    rows:
      - [192.168.10.0/24, local, irb0.10]
      - [192.168.10.1/32, host, irb0.10]
simulate:
  - caption: h1 ARPs for 192.168.10.1; irb0.10 is now up and replies with 00:00:5e:00:01:01.
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "ARP reply · gw MAC", color: "#c2255c", at: 0.8}
  - caption: h1's echo request to 192.168.10.1 matches the host route, so leaf1 answers it itself.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
  - caption: h1 pings 192.168.20.20. tenant-a has no matching prefix, so leaf1 sends back Destination Net Unreachable. It never falls back to the default table.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "ICMP net unreachable", color: "#c92a2a", at: 0.8}
```

### Reading the `show` output in this lab

In `show network-instance tenant-a route-table ipv4-unicast summary` on `leaf1`:

| Column | Meaning |
|---|---|
| `Prefix` | `192.168.10.0/24` (connected subnet) and `192.168.10.1/32` (host route for the leaf's own IRB IP) |
| `Route Type` | `local` (connected) or `host` (the router's own address) |
| `Pref` | `0` — directly connected routes beat every dynamic protocol |
| `Next-hop Interface` | `irb0.10` — packets matching `192.168.10.0/24` bridge into `mac-vrf vlan10` |

In `ip neigh show dev eth1` on `h1`, look for `192.168.10.1 lladdr 00:00:5e:00:01:01 REACHABLE`—proving `h1` resolved its gateway to the shared anycast MAC.

<details class="deeper"><summary>Going deeper: how the VRF lookup really works, and how routes cross between VRFs</summary>

On SR Linux a `network-instance` of type `ip-vrf` is a separate routing instance with its own route table, ARP table and FIB, programmed separately in the forwarding hardware. An interface belongs to exactly one network instance, and a lookup for a packet that arrived on `irb0.10` happens only in `tenant-a`: there is no fall-through to `default`. A destination with no matching route is simply unreachable.

Tools on the leaf are instance-aware too: `ping 192.168.10.10 network-instance tenant-a` sources the probe from inside the tenant.

**Crossing between VRFs on purpose.** Sometimes tenants must share something, a Domain Name System (DNS) server or a backup network. There are two clean ways. *Route leaking* imports selected routes from one VRF's table into another, usually with Route Targets: tenant B imports the RT that the shared-services VRF exports, and nothing else. Or the traffic leaves the fabric through the border leaf to a firewall, which routes between the tenants and applies policy. Leaking is faster; the firewall keeps an audit trail. Both are deliberate, which is the point of a VRF.

**What the IP-VRF still lacks after this lab.** It has local routes only. To route to `192.168.20.0/24` on `leaf2`, it needs three things, built in the next two labs:

- an L3 VNI to carry routed packets between leaves
- a Router's MAC to address them to
- EVPN Type 5 routes to learn the remote prefixes

</details>

## Why tenant routing stays out of the underlay table

Attaching `irb0.10` to `ip-vrf tenant-a` joins its Layer 2 (L2) face to a Layer 3 table on `leaf1`, and keeps `default` clean:

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --- M1["mac-vrf vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["irb0.10<br/>192.168.10.1<br/>anycast MAC"]
  IRB --- VRF["ip-vrf tenant-a<br/>L3 routing table"]
```

**Predict.** After the task, `leaf1` refuses `h1`'s ping to `h2` (`192.168.20.20`) with an ICMP error. Which source address will the error carry? How much of `h1`'s original packet will be inside it?

**Task 1.** Create `network-instance tenant-a` (`type ip-vrf`) and attach `irb0.10` on `leaf1` and `irb0.20` on `leaf2`.

```on:leaf1
enter candidate
set / network-instance tenant-a type ip-vrf
set / network-instance tenant-a admin-state enable
set / network-instance tenant-a interface irb0.10
commit now
```

```on:leaf2
enter candidate
set / network-instance tenant-a type ip-vrf
set / network-instance tenant-a admin-state enable
set / network-instance tenant-a interface irb0.20
commit now
```

Test that `h1` reaches its gateway. Then inspect `h1`'s ARP cache and `leaf1`'s `tenant-a` route table:

```bash on:h1
ping -c 3 -W 1 192.168.10.1
ip neigh show dev eth1
```

```on:leaf1
show network-instance tenant-a route-table ipv4-unicast summary
```

```vendors
eos:
  cmd: show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Before the task, `h1`'s ping to `192.168.10.1` got nothing back. Its neighbor entry read `192.168.10.1 INCOMPLETE` straight after the ping, and `FAILED` a few seconds later. An IRB whose Layer 3 face belongs to no network instance doesn't answer ARP at all. After the task, the same ping works. Watch the three conversations on the `h1`–`leaf1` link: first as steps, then live while you ping again.

```show
title: "h1 meets its gateway, then asks for a subnet tenant-a doesn't know"
text: Simulated, after Task 1. Values from a capture on h1's eth1; h1's MAC differs per run.
simulate:
  - caption: h1 doesn't know its gateway's MAC yet, so it broadcasts an ARP request for 192.168.10.1 on vlan10.
    send:
      - from: h1
        to: leaf1
        label: ARP who-has .10.1
        color: "#e8590c"
        pdu: {proto: ARP request, Source MAC: "aa:c1:ab:2d:e5:07", Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.10, Target IP: 192.168.10.1}
        tag: [Target IP]
  - caption: irb0.10 now has its Layer 3 side in tenant-a, so leaf1 answers with the anycast gateway MAC that every leaf shares.
    send:
      - from: leaf1
        to: h1
        label: ARP reply · gw MAC
        color: "#c2255c"
        pdu: {proto: ARP reply, Source MAC: "00:00:5e:00:01:01", Sender IP: 192.168.10.1, Sender MAC: "00:00:5e:00:01:01"}
        new: [Sender MAC]
        tag: [Sender MAC]
  - caption: The echo request to 192.168.10.1 matches tenant-a's host route for the gateway's own address, so leaf1 answers it itself.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Destination MAC: "00:00:5e:00:01:01", Source IP: 192.168.10.10, Destination IP: 192.168.10.1, TTL: 64}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8, pdu: {proto: ICMP Echo Reply, Source MAC: "00:00:5e:00:01:01", Source IP: 192.168.10.1, Destination IP: 192.168.10.10}, tag: [Source IP]}
  - caption: h1 pings h2. The frame still goes to the gateway MAC, but tenant-a has no route for 192.168.20.20, so leaf1 returns Destination Unreachable, code 0 (net unreachable), carrying h1's original packet.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Destination MAC: "00:00:5e:00:01:01", Source IP: 192.168.10.10, Destination IP: 192.168.20.20}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "net unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Destination IP: 192.168.10.10, Type/Code: 3/0 net unreachable, Inside: "echo .10.10 → .20.20"}, new: [Type/Code], tag: [Type/Code]}
```

```show
title: Watch h1's ARP and pings on the leaf1–h1 link
text: Live. Run the h1 ping commands above while the card is active.
live:
  link: leaf1:e1-3
  filter: icmp or arp
```

To see the same thing as text, capture on `h1` while you clear its neighbor entry and ping both addresses:

```bash on:h1
(timeout 4 tcpdump -lnni eth1 -e -v icmp or arp &) ; sleep 1
ip neigh flush dev eth1
ping -c1 -W1 192.168.10.1 ; ping -c1 -W1 192.168.20.20 ; sleep 3
```

```text
aa:c1:ab:2d:e5:07 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: ... Request who-has 192.168.10.1 tell 192.168.10.10, length 28
00:00:5e:00:01:01 > aa:c1:ab:2d:e5:07, ethertype ARP (0x0806), length 60: ... Reply 192.168.10.1 is-at 00:00:5e:00:01:01, length 46
aa:c1:ab:2d:e5:07 > 00:00:5e:00:01:01, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 64, id 38842, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.10.1: ICMP echo request, id 2233, seq 1, length 64
00:00:5e:00:01:01 > aa:c1:ab:2d:e5:07, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 64, id 63412, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.10.1 > 192.168.10.10: ICMP echo reply, id 2233, seq 1, length 64
aa:c1:ab:2d:e5:07 > 00:00:5e:00:01:01, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 64, id 47933, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 2234, seq 1, length 64
00:00:5e:00:01:01 > aa:c1:ab:2d:e5:07, ethertype IPv4 (0x0800), length 126: (tos 0x0, ttl 64, id 3, offset 0, flags [none], proto ICMP (1), length 112)
    192.168.10.1 > 192.168.10.10: ICMP net 192.168.20.20 unreachable, length 92
	(tos 0x0, ttl 64, id 47933, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 2234, seq 1, length 64
```

Three details in that last error are worth a closer look:

- **The source is `192.168.10.1`.** A router sends an ICMP error from an address of the interface it leaves by (RFC 1812 §4.3.2.4). Here that is `irb0.10`, the gateway `h1` already knows.
- **It carries `h1`'s whole request.** The indented lines are the original packet, with the same `id 47933`. The original ICMP specification asked for the IP header plus the first 64 bits of data (RFC 792). RFC 1812 §4.3.2.3 says a router SHOULD return as much of the original as fits in 576 bytes. `leaf1` returns all 84 bytes (20 + 8 + 84 = the 112-byte error).
- **The code is "net unreachable"**, code 0. `leaf1` has no route at all for the destination's network inside `tenant-a`. It doesn't try the `default` table, which does have routes. A lookup for a packet that arrived on `irb0.10` only ever happens in `tenant-a`.

On `leaf1`, the same isolation shows in the ARP table: `h1`'s entry lives on `irb0.10`, inside the tenant.

```on:leaf1
show arpnd arp-entries interface irb0
```

```text
| irb0               |                 10 |   192.168.10.10 |            dynamic | AA:C1:AB:2D:E5:07                     | 3 hours from now   |
```

### What happened

Binding `irb0.10` to `ip-vrf tenant-a` turned the IRB interface into a working gateway. `h1` resolved `192.168.10.1` to `leaf1`'s anycast MAC address (`00:00:5e:00:01:01`) and received replies. The `default` underlay table stayed untouched. Still, `leaf1`'s `tenant-a` table holds only `192.168.10.0/24` and its two host routes. It knows nothing about `192.168.20.0/24` on `leaf2`.

```quiz
question: "After the task, h1 pings 192.168.20.20. What does h1 get back?"
choices:
  - text: "ICMP Destination Net Unreachable from leaf1, because tenant-a has no route for 192.168.20.0/24 yet"
    correct: true
    why: "tenant-a only knows its connected subnet; with no Type 5 routes yet, leaf1 has nowhere to send the packet."
  - text: "Echo replies, routed through the default table"
    why: "Tenant traffic is looked up in tenant-a only; it never falls back to the underlay table."
  - text: "Nothing at all, because the gateway is down"
    why: "The gateway is up now (h1 can ping 192.168.10.1); it's the remote prefix that's missing."
```

```quiz
question: "Why are tenant gateways put in an ip-vrf rather than in the default network instance?"
choices:
  - text: "So tenants can't reach fabric addresses and can reuse the same subnets as other tenants"
    correct: true
    why: "Each IP-VRF has its own RIB, FIB and ARP table, isolated from the underlay and from other tenants."
  - text: "Because the default instance can't hold IRB interfaces"
    why: "The reason is isolation, not a platform limit."
  - text: "Because ARP only works inside an ip-vrf"
    why: "ARP works in any routing instance; the ip-vrf keeps this tenant's ARP entries separate."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-tenant-ip-vrf
```

## Security lens

- Accidentally attaching a tenant IRB interface to the `default` network instance instead of an `ip-vrf` lets hosts reach leaf and spine management loopbacks (`10.255.0.x`), exposing the underlay control plane.
- Notice it: `show network-instance default route-table ipv4-unicast summary` shows a tenant subnet (`192.168.10.0/24`), or `h1` can ping `10.255.0.1`.
- Stop it: place every customer IRB strictly inside its tenant `ip-vrf`, and verify with automated checks that no tenant prefix ever enters `default`.

## Further consideration

1. Two tenants, Tenant A and Tenant B, both want to use `192.168.10.0/24` on the same leaf. What three things keep their routing tables and packets completely separate?
2. Why does `leaf1` require `irb0.10` to be bound to *both* a `mac-vrf` and an `ip-vrf` before it answers ARP for `192.168.10.1`?
3. Tenant A needs a shared Domain Name System (DNS) server in another VRF. Would you leak routes between the VRFs or send the traffic through a firewall, and what would decide it?

## Reference

- [RFC 9135 §3](https://www.rfc-editor.org/rfc/rfc9135#section-3): IP-VRF architecture for EVPN IRB
- [Nokia SR Linux 25.10 EVPN IRB Configuration Guide](https://documentation.nokia.com/srlinux/): `ip-vrf` network-instance configuration
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): Address Allocation for Private Internets
- [RFC 1812 §4.3.2.3–4.3.2.4](https://www.rfc-editor.org/rfc/rfc1812#section-4.3.2.3): what an ICMP error from a router carries, and its source address
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792): ICMP Destination Unreachable codes and the original header plus 64 bits of data
