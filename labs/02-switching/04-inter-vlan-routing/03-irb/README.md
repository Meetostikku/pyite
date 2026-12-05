# Routing inside the switch: IRB

## Scenario

`r1` routes between the Sales and Engineering virtual LANs (VLANs, separate local area networks) over one trunk, but every packet between them crosses that trunk
twice. `sw1` is a Nokia SR Linux switch, and it can route too. In this lab you retire `r1` and move
both gateways into `sw1`, keeping the same gateway addresses so no PC has to change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 e1-1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 e1-2 |
| `r1` | Linux router, to be retired | 10 and 20 | now: eth1.10 `192.168.10.1`, eth1.20 `192.168.20.1` | sw1 e1-3 (trunk) |
| `sw1` | SR Linux switch | | after this lab: irb0.10 `.10.1`, irb0.20 `.20.1` | |

## Concepts for this lab

In `switching-inter-vlan-routing-router-on-a-stick`, you consolidated inter-VLAN routing onto one
trunk cable, but every packet between Sales and Engineering still hairpinned out to `r1` and back
(see `switching-reading-ethernet-vlans` for the full comparison). This lab eliminates the external
router by moving the gateways *inside* `sw1` as **Integrated Routing and Bridging (IRB)**
interfaces.

**What an IRB / SVI interface is.** A Layer 3 switch contains both a hardware bridging plane
(Media Access Control (MAC) tables per VLAN) and a hardware routing plane (an Internet Protocol (IP) routing table) on the
same switching chip. An **IRB** interface (Nokia SR Linux, Juniper Junos) — called a **Switched
Virtual Interface (SVI)** on Cisco and Arista — is the internal virtual port that connects one
VLAN's bridge table to the switch's routing table.

**How a packet crosses an IRB inside `sw1`.** When `pc1` (`192.168.10.11`) sends to `pc2`
(`192.168.20.12`):

1. `pc1` sends an Ethernet frame addressed to `irb0.10`'s Media Access Control (MAC) address.
2. `sw1`'s `mac-vrf` `vlan10` looks up that MAC, sees it is a local `irb-interface` entry, and hands
   the packet up to the `default` routing instance.
3. The `default` routing table finds `192.168.20.0/24` directly connected on `irb0.20`, decrements
   Time to Live (TTL) by 1, looks up `pc2`'s MAC in `sw1`'s Address Resolution Protocol (ARP) table,
   and hands the new frame into `mac-vrf` `vlan20`.
4. `vlan20` forwards the frame straight out `e1-2` to `pc2` — at full switch speed, with zero
   external hairpinning.

**Two attachments per IRB in SR Linux.** Every `irb0.<N>` subinterface in SR Linux must be bound
in *two* places: inside its Layer 2 `mac-vrf` (`vlan10`) so hosts in VLAN 10 can reach it at Layer
2, and inside the Layer 3 `default` network instance so its IP subnet (`192.168.10.0/24`) enters
the routing table. Forget either binding and inter-VLAN routing silently fails.

**Gateway migration and ARP cache refresh.** Because `irb0.10` keeps the exact same IP address
(`192.168.10.1`) that `r1` used, no PC needs its IP or default route changed. However, `pc1`'s ARP
cache still maps `192.168.10.1` to `r1`'s old MAC until `pc1` probes it, gets no answer, and
re-ARPs for `sw1`'s IRB MAC. Always remove the old gateway IP before bringing up the new one so
both devices don't answer ARP at once.

## Before you start

- `switching-inter-vlan-routing-router-on-a-stick`: one subinterface per VLAN on a router.

## A router port inside the switch

Picture `r1` moved *inside* `sw1`, with its trunk replaced by an internal wire. That's an
**integrated routing and bridging (IRB)** interface: a virtual routed port that sits in a VLAN
like any other port, but leads to the switch's own router instead of out of a cable. Cisco and
Arista call the same thing a switched virtual interface, `interface Vlan10`.

| | Router on a stick | IRB on the switch |
|---|---|---|
| Gateway for VLAN 10 | `r1` eth1.10 | `sw1` irb0.10 |
| Path pc1 → pc2 | pc1 → sw1 → r1 → sw1 → pc2 | pc1 → sw1 → pc2 |
| Limited by | the trunk to `r1` | the switch's own forwarding |

In SR Linux, an IRB subinterface joins two network instances: the VLAN's mac-vrf (`vlan10`), where
it bridges, and a routing instance (`default`), where it routes.

```mermaid
flowchart TD
  P1[pc1] --- V10[mac-vrf vlan10]
  P2[pc2] --- V20[mac-vrf vlan20]
  V10 --- I10[irb0.10 · 192.168.10.1]
  V20 --- I20[irb0.20 · 192.168.20.1]
  I10 --- D[network-instance default]
  I20 --- D
```

Two devices with the same gateway address on one LAN would fight over it, so `r1` lets go first.

**Task 1.** Remove the gateway addresses from `r1`:

```bash on:r1
ip addr flush dev eth1.10
ip addr flush dev eth1.20
```

Sales and Engineering are cut off from each other now.

**Task 2.** Create `irb0.10` and `irb0.20` on `sw1` with the gateway addresses, and attach each to
its VLAN and to the default network instance:

```on:sw1
enter candidate
set / interface irb0 admin-state enable
set / interface irb0 subinterface 10 ipv4 admin-state enable
set / interface irb0 subinterface 10 ipv4 address 192.168.10.1/24
set / interface irb0 subinterface 20 ipv4 admin-state enable
set / interface irb0 subinterface 20 ipv4 address 192.168.20.1/24
set / network-instance vlan10 interface irb0.10
set / network-instance vlan20 interface irb0.20
set / network-instance default interface irb0.10
set / network-instance default interface irb0.20
commit now
show interface irb0
```

```vendors
ios-xe:
  cmd: |
    ip routing
    interface Vlan10
     ip address 192.168.10.1 255.255.255.0
    interface Vlan20
     ip address 192.168.20.1 255.255.255.0
  doc: https://www.cisco.com/c/en/us/support/docs/lan-switching/inter-vlan-routing/41260-189.html
```

**Predict.** `pc1` remembers `192.168.10.1` as `r1`'s Media Access Control (MAC) address, `02:00:00:00:01:01`. What will
it show after the move? And how many hops will a traceroute to `pc2` show?

```show
title: Routed inside the switch
text: The packet turns around inside sw1; r1 is no longer on the path.
simulate:
  - {from: pc1, to: sw1, label: "to irb0.10's MAC", color: "#e8590c", at: 0}
  - {from: sw1, to: pc2, label: "from irb0.20's MAC", color: "#e8590c", at: 1}
  - {path: [pc2, sw1, pc1], label: "reply", color: "#c2255c", at: 2.2}
```

Run **pc1 pings pc2 (Sales to Engineering)** (the first try can fail while `sw1` programs the
new routes; run it again), then **pc1 traceroutes to pc2** and **pc1's routes and ARP table**.

```text
 1  192.168.10.1  0.923 ms
 2  192.168.20.12  0.256 ms

192.168.10.1 dev eth1 lladdr 1a:54:03:ff:00:41 REACHABLE
```

Read the `ip neigh` line at the bottom: `192.168.10.1` is the gateway IP; `dev eth1` is `pc1`'s
interface; `lladdr 1a:54:03:ff:00:41` is `sw1`'s newly learned IRB MAC address (replacing `r1`'s
`02:00:00:00:01:01`); and `REACHABLE` means Linux recently confirmed two-way reachability with
that neighbour.

### What happened

The traceroute looks the same as before: one hop, `192.168.10.1`. To `pc1` nothing changed but the
gateway's MAC address, which is now `sw1`'s IRB MAC (yours will differ; SR Linux derives it from the
switch's own MAC). The packet never leaves `sw1`: it enters `vlan10`, is routed in `default`, and
leaves through `vlan20`, so the trunk to `r1` carries nothing. `sw1` now holds the Address Resolution Protocol (ARP) entries
the router used to:

```on:sw1
show arpnd arp-entries
```

`192.168.10.11` sits on irb0.10 and `192.168.20.12` on irb0.20. In `vlan10`'s MAC table the IRB MAC
shows as type `irb-interface`: the switch's own port into the VLAN.

## Implementation notes

- **Linux can do it too.** A Linux bridge with `vlan_filtering 1` routes between VLANs if you add
  VLAN interfaces on the bridge itself (`ip link add link br0 name br0.10 type vlan id 10`) and turn
  on forwarding. SR Linux keeps a separate mac-vrf per VLAN instead of one VLAN-aware bridge.
- **Moving a gateway.** A host keeps the old gateway MAC until its ARP entry is refreshed. Linux
  checks a stale entry within seconds; other systems may wait minutes. That's why gateways in real
  networks move with a virtual MAC that stays the same (`routing-vrrp`).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-inter-vlan-routing-irb
```

## Security lens

- The switch now routes between every VLAN it has an IRB in, with no filter at all: any Sales PC can
  reach any Engineering PC, and `sw1` itself.
- Notice it: from `pc1`, `ping 192.168.20.1` answers. The switch's routing table
  (`show network-instance default route-table`) lists every subnet it joins.
- Stop it: an access control list (ACL) on the IRB, or separate routing instances for VLANs that
  must never meet (`routing-vrf-lite`).

## Further consideration

1. With IRB, the switch is now a single point of failure for both LANs *and* for routing between
   them. How would you give the gateway a second switch without the hosts noticing?
2. In a campus with ten floors, would you put the IRBs on each floor switch or on the core? What
   changes for broadcast domains and for troubleshooting?

## Reference

- [Nokia SR Linux: IRB interfaces](https://documentation.nokia.com/srlinux/25-10/books/interfaces/irb-interfaces-1.html):
  `irb0` subinterfaces in a mac-vrf and a routed network instance
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812#section-5.3.1): what a router does to
  every packet it forwards
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP, and why a host keeps a cached MAC address
