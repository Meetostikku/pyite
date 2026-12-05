# Routing inside the switch: IRB

## Scenario

`r1` routes between the Sales and Engineering virtual LANs (VLANs, separate local area networks) over one trunk, but every packet between them crosses that trunk
twice. `sw1` is a Linux bridge on an FRR node, and the Linux kernel under it can route too. In this lab you retire `r1` and move
both gateways into `sw1`, keeping the same gateway addresses so no PC has to change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 eth1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 eth2 |
| `r1` | Linux router, to be retired | 10 and 20 | now: eth1.10 `192.168.10.1`, eth1.20 `192.168.20.1` | sw1 eth3 (trunk) |
| `sw1` | Linux bridge switch (FRR node) | | after this lab: vlan10 `.10.1`, vlan20 `.20.1` | |

## Concepts for this lab

In `switching-inter-vlan-routing-router-on-a-stick-frr`, you consolidated inter-VLAN routing onto one
trunk cable, but every packet between Sales and Engineering still hairpinned out to `r1` and back
(see `switching-reading-ethernet-vlans` for the full comparison). This lab eliminates the external
router by moving the gateways *inside* `sw1` as **Integrated Routing and Bridging (IRB)**
interfaces.

**What an IRB / SVI interface is.** A Layer 3 switch contains both a hardware bridging plane
(Media Access Control (MAC) tables per VLAN) and a hardware routing plane (an Internet Protocol (IP) routing table) on the
same switching chip. An **IRB** interface (Nokia SR Linux, Juniper Junos) — called a **Switched
Virtual Interface (SVI)** on Cisco and Arista, and a VLAN interface on a Linux bridge — is the internal virtual port that connects one
VLAN's bridge table to the switch's routing table.

**How a packet crosses an IRB inside `sw1`.** When `pc1` (`192.168.10.11`) sends to `pc2`
(`192.168.20.12`):

1. `pc1` sends an Ethernet frame addressed to the MAC address of `vlan10`, `sw1`'s VLAN 10
   interface.
2. `sw1`'s bridge looks up that MAC in VLAN 10, finds it is the bridge's own address (a
   `permanent` entry on `br0`), and hands the packet up to the Linux routing table instead of out a
   port.
3. The routing table finds `192.168.20.0/24` directly connected on `vlan20`, decrements Time to Live
   (TTL) by 1, looks up `pc2`'s MAC in `sw1`'s Address Resolution Protocol (ARP) table, and sends
   the new frame out `vlan20`, back into the bridge, tagged internally with VLAN 20.
4. The bridge forwards it straight out `eth2` to `pc2`, with no external hairpin.

**Three things make a Linux IRB.** The bridge itself must be a member of the VLAN
(`bridge vlan add dev br0 vid 10 self`), or frames for VLAN 10 never reach the router side; the
VLAN interface (`vlan10`, a `type vlan id 10` link on `br0`) must hold the gateway address, so the
subnet enters the routing table; and IP forwarding must be on (it is on `sw1`). Miss the first and
inter-VLAN routing silently fails: the address is there, but no frame reaches it. On Nokia SR
Linux the first two appear as an `irb0` subinterface placed both in the VLAN's bridge
and in a routing instance.

**Gateway migration and ARP cache refresh.** Because `vlan10` keeps the exact same IP address
(`192.168.10.1`) that `r1` used, no PC needs its IP or default route changed. However, `pc1`'s ARP
cache still maps `192.168.10.1` to `r1`'s old MAC until `pc1` probes it, gets no answer, and
re-ARPs for `sw1`'s MAC. Always remove the old gateway IP before bringing up the new one so
both devices don't answer ARP at once.

## Before you start

- `switching-inter-vlan-routing-router-on-a-stick-frr`: one subinterface per VLAN on a router.

## A router port inside the switch

Picture `r1` moved *inside* `sw1`, with its trunk replaced by an internal wire. That's an
**integrated routing and bridging (IRB)** interface: a virtual routed port that sits in a VLAN
like any other port, but leads to the switch's own router instead of out of a cable. Cisco and
Arista call the same thing a switched virtual interface, `interface Vlan10`.

| | Router on a stick | IRB on the switch |
|---|---|---|
| Gateway for VLAN 10 | `r1` eth1.10 | `sw1` vlan10 |
| Path pc1 → pc2 | pc1 → sw1 → r1 → sw1 → pc2 | pc1 → sw1 → pc2 |
| Limited by | the trunk to `r1` | the switch's own forwarding |

On `sw1` each VLAN interface sits on the bridge in one VLAN, where it bridges, and in the Linux
routing table, where it routes.

```mermaid
flowchart TD
  P1[pc1] --- V10["br0, VLAN 10"]
  P2[pc2] --- V20["br0, VLAN 20"]
  V10 --- I10["vlan10 · 192.168.10.1"]
  V20 --- I20["vlan20 · 192.168.20.1"]
  I10 --- D[Linux routing table]
  I20 --- D
```

Two devices with the same gateway address on one LAN would fight over it, so `r1` lets go first.

**Task 1.** Remove the gateway addresses from `r1`:

```bash on:r1
ip addr flush dev eth1.10
ip addr flush dev eth1.20
```

Sales and Engineering are cut off from each other now.

**Task 2.** On `sw1`, put the bridge itself into VLANs 10 and 20, create a VLAN interface for each,
and give them the gateway addresses:

```bash on:sw1
bridge vlan add dev br0 vid 10 self
bridge vlan add dev br0 vid 20 self
ip link add link br0 name vlan10 type vlan id 10
ip link add link br0 name vlan20 type vlan id 20
ip addr add 192.168.10.1/24 dev vlan10
ip addr add 192.168.20.1/24 dev vlan20
ip link set vlan10 up
ip link set vlan20 up
ip -br addr show type vlan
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
  - {from: pc1, to: sw1, label: "to vlan10's MAC", color: "#e8590c", at: 0}
  - {from: sw1, to: pc2, label: "from vlan20's MAC", color: "#e8590c", at: 1}
  - {path: [pc2, sw1, pc1], label: "reply", color: "#c2255c", at: 2.2}
```

Run **pc1 pings pc2 (Sales to Engineering)** (the first try can fail while `sw1` programs the
new routes; run it again), then **pc1 traceroutes to pc2** and **pc1's routes and ARP table**.

```text
 1  192.168.10.1  0.923 ms
 2  192.168.20.12  0.256 ms

192.168.10.1 dev eth1 lladdr 02:00:00:00:0a:01 REACHABLE
```

Read the `ip neigh` line at the bottom: `192.168.10.1` is the gateway IP; `dev eth1` is `pc1`'s
interface; `lladdr 02:00:00:00:0a:01` is `sw1`'s bridge MAC address, newly learned (replacing `r1`'s
`02:00:00:00:01:01`); and `REACHABLE` means Linux recently confirmed two-way reachability with
that neighbour.

### What happened

The traceroute looks the same as before: one hop, `192.168.10.1`. To `pc1` nothing changed but the
gateway's MAC address, which is now `sw1`'s: VLAN interfaces on a bridge share the bridge's MAC. The
packet never leaves `sw1`: it enters VLAN 10, is routed in the Linux routing table, and leaves
through VLAN 20, so the trunk to `r1` carries nothing. `sw1` now holds the Address Resolution Protocol (ARP) entries
the router used to:

```bash on:sw1
ip neigh show dev vlan10; ip neigh show dev vlan20
bridge fdb show br br0 | grep 02:00:00:00:0a:01
```

`192.168.10.11` sits on `vlan10` and `192.168.20.12` on `vlan20`. In the bridge's table the
bridge's own MAC shows as `permanent` in VLANs 10 and 20: the switch's own port into each VLAN.

## Implementation notes

- **Same idea, other names.** Nokia SR Linux calls these `irb0` subinterfaces and keeps a separate
  bridge (a mac-vrf) per VLAN; Cisco and Arista call them `interface Vlan10`. On a Linux bridge
  they are plain VLAN links on the bridge device, and FRR, if you run it, simply sees them as
  connected interfaces it can advertise into a routing protocol.
- **Moving a gateway.** A host keeps the old gateway MAC until its ARP entry is refreshed. Linux
  checks a stale entry within seconds; other systems may wait minutes. That's why gateways in real
  networks move with a virtual MAC that stays the same (`routing-vrrp`).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-inter-vlan-routing-irb-frr
```

## Security lens

- The switch now routes between every VLAN it has an IRB in, with no filter at all: any Sales PC can
  reach any Engineering PC, and `sw1` itself.
- Notice it: from `pc1`, `ping 192.168.20.1` answers. The switch's routing table
  (`ip route` on `sw1`) lists every subnet it joins.
- Stop it: an access control list (ACL) on the VLAN interfaces, or separate routing instances for VLANs that
  must never meet (`routing-vrf-lite`).

## Further consideration

1. With IRB, the switch is now a single point of failure for both LANs *and* for routing between
   them. How would you give the gateway a second switch without the hosts noticing?
2. In a campus with ten floors, would you put the IRBs on each floor switch or on the core? What
   changes for broadcast domains and for troubleshooting?

## Reference

- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan add … self`, the
  bridge's own VLAN membership
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type vlan id`, a VLAN
  interface on the bridge
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812#section-5.3.1): what a router does to
  every packet it forwards
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP, and why a host keeps a cached MAC address
