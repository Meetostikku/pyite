# Routing inside the switch: IRB

## Introduction

**The problem.** With a router on a stick, every packet between two virtual LANs (VLANs) crosses
the trunk to the router and comes back on the same cable, a hairpin. Many switches can route as
well as bridge. An **Integrated Routing and Bridging (IRB)** interface is the switch's internal
virtual port between one VLAN's bridge table and the switch's routing table, so the gateway for each
VLAN lives inside the switch and the packet never leaves it.

**Where it came from.** `gateway` tells where the host and router rules come from, and
`switching-vlans-access` tells the story of VLANs. The vendors name the same idea differently:
Nokia SR Linux and Juniper Junos call it an IRB interface, and Cisco's Catalyst documentation calls
it a VLAN interface (Juniper and Cisco documentation in the Reference).

**Where it's used today.** The same idea runs data center fabrics: Request for Comments (RFC) 9135, Integrated Routing and
Bridging in Ethernet VPN (EVPN), puts the same gateway address on every edge switch, so a host that
moves need not refresh its Address Resolution Protocol (ARP) entry
([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1));
`dc-reading-evpn-irb-border` builds one.

**Where this lab fits.** This is the last of three labs on routing between VLANs, after `gateway`
and `router-on-a-stick`. You retire the outside router and move both gateways into the switch,
keeping their addresses. The next topic is loops: `switching-reading-spanning-tree`.

## Before you start

- `switching-inter-vlan-routing-router-on-a-stick-frr`: one subinterface per virtual LAN (VLAN, a separate local area
  network) on a router, all over one trunk, a cable that carries several VLANs with each frame tagged.
- The gateway lab before it: a host sends far traffic to its default gateway, and finds the gateway's
  Media Access Control (MAC) address with the Address Resolution Protocol (ARP).

## Scenario

`r1` routes between the Sales and Engineering VLANs over one trunk. But every packet between them
crosses that trunk twice. `sw1` is a Linux bridge on an FRR node, and the Linux kernel under it can route too. In this lab
you retire `r1` and move both gateways into `sw1`. They keep the same gateway addresses, so no PC
has to change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 eth1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 eth2 |
| `r1` | Linux router, to be retired | 10 and 20 | now: eth1.10 `192.168.10.1`, eth1.20 `192.168.20.1` | sw1 eth3 (trunk) |
| `sw1` | Linux bridge switch (FRR node) | | after this lab: vlan10 `.10.1`, vlan20 `.20.1` | |

## Concepts for this lab

In `switching-inter-vlan-routing-router-on-a-stick-frr`, you put all inter-VLAN routing onto one trunk
cable. But every packet between Sales and Engineering still went out to `r1` and back, a hairpin;
`switching-reading-ethernet-vlans` has the full comparison. This lab removes the outside router. It
moves the gateways *inside* `sw1`, as **Integrated Routing and Bridging (IRB)** interfaces.

**What an IRB interface is.** A Layer 3 switch can both bridge and route. For bridging it keeps Media Access Control (MAC) tables, one per VLAN. For routing it keeps an
Internet Protocol (IP) routing table. Nokia SR Linux and Juniper Junos call it an **IRB** interface; Cisco's Catalyst documentation calls it a
**VLAN interface**, and so does Linux on a bridge. It is the internal virtual port that connects one VLAN's
bridge table to the switch's routing table.

**How a packet crosses an IRB inside `sw1`.** When `pc1` (`192.168.10.11`) sends to `pc2`
(`192.168.20.12`):

1. `pc1` sends an Ethernet frame addressed to the MAC address of `vlan10`, `sw1`'s VLAN 10
   interface.
2. `sw1`'s bridge looks up that MAC in VLAN 10. It finds the bridge's own address, a `permanent`
   entry on `br0`. So it hands the packet up to the Linux routing table instead of out of a port.
3. The routing table finds `192.168.20.0/24` directly connected on `vlan20`. It lowers the Time to
   Live (TTL) by 1 and looks up `pc2`'s MAC in `sw1`'s Address Resolution Protocol (ARP) table.
   Then it sends the new frame out of `vlan20`, back into the bridge, tagged internally with
   VLAN 20.
4. The bridge forwards it straight out `eth2` to `pc2`, with no external hairpin.

**Three things make a Linux IRB.**

1. The bridge itself must be a member of the VLAN (`bridge vlan add dev br0 vid 10 self`), or
   frames for VLAN 10 never reach the router side.
2. The VLAN interface (`vlan10`, a `type vlan id 10` link on `br0`) must hold the gateway address,
   so the subnet enters the routing table.
3. IP forwarding must be on (it is on `sw1`).

Miss the first and inter-VLAN routing fails: the address is there, but no frame reaches
it. On Nokia SR
Linux the first two appear as an `irb0` subinterface placed both in the VLAN's bridge
and in a routing instance.

**Gateway migration and ARP cache refresh.** Because `vlan10` keeps the exact same IP address
(`192.168.10.1`) that `r1` used, no PC needs its IP or default route changed. But `pc1`'s ARP
cache still maps `192.168.10.1` to `r1`'s old MAC until something refreshes it.

What refreshes it
here is the puzzle of this lab; the fold under **What happened** explains it. Always remove the old
gateway IP before you bring up the new one, so that two devices never answer ARP for it at once.

## A router port inside the switch

Picture `r1` moved *inside* `sw1`, with its trunk replaced by an internal wire. That's an
**IRB** interface: a virtual routed port that sits in a VLAN
like any other port, but leads to the switch's own router instead of out of a cable. Cisco's
Catalyst documentation calls the same thing a VLAN interface, `interface Vlan10`.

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

**Predict.** `pc1` remembers `192.168.10.1` as `r1`'s MAC address, `02:00:00:00:01:01`. What will
it show after the move? And how many hops will a traceroute to `pc2` show?

```show
title: Routed inside the switch
text: The packet turns around inside sw1; r1 is no longer on the path.
simulate:
  - caption: "pc1 pings pc2. Its gateway, 192.168.10.1, now lives on sw1's vlan10, so pc1 addresses the frame to vlan10's MAC, and it enters sw1 on eth1."
    send:
      - from: pc1
        to: sw1
        label: "to vlan10's MAC"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Destination MAC: vlan10's MAC, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 64}
        tag: [Destination MAC, TTL]
  - caption: "sw1 routes inside itself, from vlan10 into vlan20. It builds a new frame with source MAC vlan20's, takes the TTL to 63 and sends it out of eth2 to pc2. r1 is no longer on the path."
    send:
      - from: sw1
        to: pc2
        label: "from vlan20's MAC"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: vlan20's MAC, Destination MAC: 02:00:00:00:00:12, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 63}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Source MAC, TTL]
  - caption: "pc2's reply goes to its own gateway, 192.168.20.1 on vlan20, and turns around inside sw1 the same way."
    send:
      - path: [pc2, sw1, pc1]
        label: "reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.20.12, Destination IP: 192.168.10.11}
```

Run **pc1 pings pc2 (Sales to Engineering)**. The first tries can fail for up to about a minute (a reachable time of up to 45 s, then the
probes; see arp(7)): `pc1` keeps sending to `r1`'s MAC until it re-checks its ARP entry for the gateway. Run it again.
Then run **pc1 traceroutes to pc2** and **pc1's routes and ARP table**.

```text
 1  192.168.10.1  0.923 ms
 2  192.168.20.12  0.256 ms

192.168.10.1 dev eth1 lladdr 02:00:00:00:0a:01 REACHABLE
```

Read the `ip neigh` line at the bottom, field by field:

- `192.168.10.1` is the gateway IP, and `dev eth1` is `pc1`'s interface.
- `lladdr 02:00:00:00:0a:01` is `sw1`'s bridge MAC address, newly learned. It replaced `r1`'s `02:00:00:00:01:01`.
- `REACHABLE` means Linux recently confirmed two-way reachability with that neighbor.

### What happened

The traceroute looks the same as before: one hop, `192.168.10.1`. To `pc1` nothing changed but the
gateway's MAC address, which is now `sw1`'s: VLAN interfaces on a bridge share the bridge's MAC. The
packet never leaves `sw1`: it enters VLAN 10, is routed in the Linux routing table, and leaves
through VLAN 20, so the trunk to `r1` carries nothing. `sw1` now holds the ARP entries the router used to:

```bash on:sw1
ip neigh show dev vlan10; ip neigh show dev vlan20
bridge fdb show br br0 | grep 02:00:00:00:0a:01
```

`192.168.10.11` sits on `vlan10` and `192.168.20.12` on `vlan20`. In the bridge's table the
bridge's own MAC shows as `permanent` in VLANs 10 and 20: the switch's own port into each VLAN.

<details class="deeper"><summary>Going deeper: moving a gateway, and how pc1 finds it</summary>

`pc1` found the new gateway MAC by itself here, because Linux re-checks a stale ARP entry once data
is queued for it. It sends up to 3 unicast ARP requests to the old MAC and gets no answer, since `r1` no longer
owns the address. It then broadcasts a fresh request, which `sw1`'s IRB
answers (arp(7)). A
router can keep a stale entry far longer: on Cisco IOS (Internetwork Operating System) the default ARP timeout is 4 hours.

**The timers a Linux host walks through.** A Linux neighbor entry moves through the states that
`ip neigh` prints. With the defaults in arp(7), the worst case for a host that keeps sending to a
gateway whose MAC has gone is a few seconds after the entry goes stale:

```mermaid
stateDiagram-v2
  [*] --> INCOMPLETE: first packet, broadcast ARP request
  INCOMPLETE --> REACHABLE: reply
  INCOMPLETE --> FAILED: mcast_solicit (3) requests, 1 s apart, unanswered
  REACHABLE --> STALE: no confirmation for 15 to 45 s
  STALE --> DELAY: a packet is sent to it
  DELAY --> REACHABLE: confirmed within delay_first_probe_time (5 s)
  DELAY --> PROBE: no confirmation after 5 s
  PROBE --> REACHABLE: reply to a unicast probe
  PROBE --> FAILED: ucast_solicit (3) unicast probes, 1 s apart, unanswered
```

`REACHABLE` lasts a random time between half and one and a half times `base_reachable_time`
(30 s), and positive feedback, an ARP reply or confirmation from a higher-level protocol, extends
it. After `FAILED`,
the next packet starts a fresh broadcast request, and that is the one the new gateway answers. The
unicast probes in `PROBE` go to the old MAC, which is why they can't find the new one.

Real migrations don't wait. The new gateway sends a **gratuitous ARP**: an unsolicited ARP message
announcing its own IP-to-MAC mapping, broadcast to the whole VLAN. Its purpose is that other hosts do not keep
stale entries for that IP (Request for Comments (RFC) 5227 §2.3 describes this announcement).

First-hop
redundancy protocols go further and keep a *virtual* MAC that moves with the gateway address (the Virtual Router Redundancy Protocol (VRRP) uses
00-00-5E-00-01 followed by its virtual router ID (VRID), RFC 5798 §7.3), so hosts never see a new MAC at all.

**Why the gateway MAC is the bridge's.** A VLAN link on `br0` inherits `br0`'s MAC, so `vlan10`
and `vlan20` answer ARP with the same address, and the bridge holds it as a `permanent` entry in
each VLAN. In Ethernet VPN (EVPN) data-center fabrics, RFC 9135 §4.1 lets every switch use the *same* gateway
IP and MAC (an **anycast gateway**), so a host that moves need not refresh its ARP entry.

**What "at switch speed" means.** On a hardware switch, a packet routed through an IRB stays inside the switch
instead of crossing a cable to an outside router; how fast that is depends on the platform.

In this lab `sw1` is the Linux
kernel bridging and routing in software, so don't read the lab's latency or throughput as a hardware
figure.

</details>

Step through the gateway move from pc1's point of view: the stale ARP entry, the new answer, and the
packet that now turns around inside sw1.

```show
title: The gateway moves into sw1
text: Simulated. r1's addresses are gone and vlan10 and vlan20 hold 192.168.10.1 and 192.168.20.1 on sw1.
start:
  ports:
    sw1:eth1: {text: "vlan10 .10.1", tone: ok}
    sw1:eth2: {text: "vlan20 .20.1", tone: ok}
    r1:eth1: {text: "no addresses", tone: muted}
tables:
  "pc1: ARP cache":
    columns: [IP address, MAC, state]
    rows: [[192.168.10.1, "02:00:00:00:01:01 (r1)", stale]]
simulate:
  - caption: pc1 still believes 192.168.10.1 is at r1's MAC. Its first echo request goes to that MAC, so sw1 bridges it up the trunk, and r1, with no addresses and no routes left, discards it. That is the first ping that can fail.
    send: [{path: [pc1, sw1, r1], label: "dst MAC r1", color: "#c92a2a", drop: "r1: no route"}]
  - caption: Once the entry is no longer marked reachable (up to about 45 seconds after it was last confirmed), Linux checks it. Its unicast ARP requests to r1's MAC go unanswered, so it broadcasts a fresh request. This time sw1 answers for 192.168.10.1 with vlan10's MAC, and pc1 updates its cache.
    send:
      - {from: pc1, to: sw1, label: "ARP: who has .10.1?", color: "#1c7ed6"}
      - {from: sw1, to: pc1, label: "ARP reply: sw1's MAC", color: "#2b8a3e", at: 0.8}
    tables: {"pc1: ARP cache": {set: [[192.168.10.1, "sw1's IRB MAC", reachable]]}}
  - caption: The next echo request is addressed to sw1's own MAC. sw1's VLAN 10 bridge sees its own address and hands the packet up to its routing table instead of out of a port.
    send: [{from: pc1, to: sw1, label: "dst MAC sw1", color: "#e8590c"}]
  - caption: The routing table finds 192.168.20.0/24 on vlan20. sw1 lowers the TTL to 63, writes a new Ethernet header with pc2's MAC, and bridges it out of eth2. The trunk to r1 carries nothing.
    send: [{from: sw1, to: pc2, label: "TTL 63", color: "#e8590c"}]
    links: {sw1:eth3: blocked}
```

```quiz
question: "After the move, a traceroute from pc1 to pc2 still shows one hop, 192.168.10.1, before pc2. Why didn't it change?"
choices:
  - text: "The packet is still routed exactly once, by whichever device owns 192.168.10.1, and that address didn't change"
    correct: true
    why: "Traceroute lists routers by the address that answers. sw1 now routes instead of r1, but it uses the same gateway address and is still a single routing hop."
  - text: "Because sw1 doesn't count as a hop: switches never lower the TTL"
    why: "That's true when sw1 only switches. With IRB it routes, lowers the TTL, and appears in the traceroute as 192.168.10.1."
  - text: "pc1's traceroute still reaches r1, which hasn't really been retired"
    why: "r1 has no addresses left, and the packet never leaves sw1. The hop shown is sw1's vlan10."
```

```quiz
question: "Why did Task 1 remove 192.168.10.1 from r1 before Task 2 put it on sw1?"
choices:
  - text: "Two devices answering ARP for the same address on one LAN would fight over it, and hosts would flip between them"
    correct: true
    why: "Each answer overwrites a host's ARP entry, so hosts would alternate between r1 and sw1. Removing the old address first leaves exactly one owner."
  - text: "sw1 refuses to configure an address that another device is using"
    why: "A device may accept the address and only log the conflict. The real problem is the ARP fight on the LAN."
  - text: "Because r1 and sw1 can't both route at the same time"
    why: "Many routers can route on one LAN. The issue is the shared gateway address, not routing itself."
```

```quiz
question: "With IRB on sw1, what limits how much traffic Sales and Engineering can exchange?"
choices:
  - text: "The switch's own forwarding capacity, since routed packets never leave sw1"
    correct: true
    why: "pc1 to sw1 to pc2 uses only the two access links. No shared trunk is crossed twice, so the old bottleneck is gone."
  - text: "The trunk to r1, as before"
    why: "That was router on a stick. The trunk carries nothing between the VLANs any more."
  - text: "The ARP cache size on pc1"
    why: "pc1 only needs one entry, its gateway's. The ARP cache doesn't limit how much traffic flows."
```

## Implementation notes

- **Same idea, other names.** Nokia SR Linux calls these `irb0` subinterfaces and keeps a separate
  bridge (a mac-vrf) per VLAN; Cisco's Catalyst docs call them VLAN interfaces (`interface Vlan10`). On a Linux bridge
  they are plain VLAN links on the bridge device.
- **Moving a gateway.** A host keeps the old gateway MAC until its ARP entry is refreshed. Linux
  re-probes a stale entry once data is queued for it (arp(7)); Cisco IOS's default ARP timeout is four hours. That's why gateways in real
  networks move with a virtual MAC that stays the same (`routing-vrrp`).

## Summary

- Router on a stick sends every packet between VLANs out to the router and back over one trunk. Routing inside the switch removes that hairpin.
- An Integrated Routing and Bridging (IRB) interface is an internal virtual port that connects one VLAN's bridge table to the switch's routing table, and it holds that VLAN's gateway address.
- A Linux IRB needs three things: the bridge itself as a member of the VLAN, a VLAN interface on the bridge with the gateway address, and IP forwarding turned on.
- Remove the old gateway address before you bring up the new one, so that two devices never answer ARP for the same address.
- You moved both gateways into the switch without touching the PCs. The traceroute still shows one hop at the same address, but the gateway's MAC address changed.
- The PC kept using the old MAC address until Linux checked its ARP entry again. Its unicast requests went unanswered, so it broadcast a new one, and the switch replied.
- VLAN interfaces on a bridge share the bridge's MAC address, which the bridge holds as a permanent entry in each VLAN.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Integrated Routing and Bridging (IRB) | an internal virtual port that connects a VLAN's bridge table to the switch's routing table | Concepts for this lab |
| VLAN interface | the name Cisco and Linux use for the same thing | Concepts for this lab |
| Hairpin | the trip of a packet out to an outside router and back over the same trunk | Concepts for this lab |
| Permanent entry | the bridge's own MAC address in a VLAN, which leads up to the routing table | Concepts for this lab |
| Stale entry | an ARP entry that is no longer confirmed, which Linux checks once data is queued for it | What happened |
| Gratuitous ARP | an unsolicited ARP message in which a host announces its own IP-to-MAC mapping | What happened |
| Anycast gateway | the same gateway IP and MAC address on every switch, so a host that moves need not refresh its entry | What happened |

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

- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): `base_reachable_time` 30 s (valid for a random 1/2 to 3/2 of it), `delay_first_probe_time` 5 s, `ucast_solicit` and `mcast_solicit` 3, `retrans_time` 1 s (Going deeper: moving a gateway)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): the neighbor states reachable, stale, delay, probe, incomplete, failed (Going deeper: moving a gateway)
- [Nokia SR Linux: IRB interfaces](https://documentation.nokia.com/srlinux/25-10/books/interfaces/irb-interfaces-1.html): irb0 subinterfaces and per-VLAN mac-vrf bridges (Implementation notes)
- [Juniper: IRB and bridging](https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/topic-map/irb-and-bridging.html): Junos IRB interfaces are Layer 3 logical interfaces that route between VLANs
- [Cisco: inter-VLAN routing with Catalyst 3850](https://www.cisco.com/c/en/us/support/docs/lan-switching/inter-vlan-routing/218429-configure-inter-vlan-routing-with-cataly.html): the VLAN interface is each VLAN's gateway
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): reachable time, unicast re-probes, then a broadcast request
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan add … self`, the
  bridge's own VLAN membership
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type vlan id`, a VLAN
  interface on the bridge
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): a router lowers the
  TTL of every packet it forwards
- [RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): anycast gateway: the same default gateway IP and MAC on every provider edge, so a moved host need not refresh its ARP entry (Going deeper)
- [RFC 5798 §7.3](https://www.rfc-editor.org/rfc/rfc5798.html#section-7.3): the virtual router MAC address of a first-hop redundancy protocol such as VRRP, which moves with the gateway (Going deeper)
- [Cisco IOS ARP timeout Q&A](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html): Cisco IOS default ARP cache timeout is four hours
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP, and why a host keeps a cached MAC address
- [Cisco: ARP timeout Q&A](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html): 4-hour default ARP timeout (Going deeper: moving a gateway)
- [RFC 5227 §2.3](https://www.rfc-editor.org/rfc/rfc5227.html#section-2.3): announcing an address with gratuitous ARP (Going deeper: moving a gateway)
- [Linux kernel `net/8021q/vlan_dev.c`](https://github.com/torvalds/linux/blob/master/net/8021q/vlan_dev.c): `vlan10` and `vlan20` take `br0`'s MAC (Going deeper: the gateway MAC)
