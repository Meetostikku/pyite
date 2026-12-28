# Routing inside the switch: IRB

## Before you start

- `switching-inter-vlan-routing-router-on-a-stick`: one subinterface per virtual LAN (VLAN, a separate local area
  network) on a router, all over one trunk, a cable that carries several VLANs with each frame tagged.
- The gateway lab before it: a host sends far traffic to its default gateway, and finds the gateway's
  Media Access Control (MAC) address with the Address Resolution Protocol (ARP).

## Scenario

`r1` routes between the Sales and Engineering VLANs over one trunk. But every packet between them
crosses that trunk twice. `sw1` is a Nokia SR Linux switch, and it can route too. In this lab
you retire `r1` and move both gateways into `sw1`. They keep the same gateway addresses, so no PC
has to change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 e1-1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 e1-2 |
| `r1` | Linux router, to be retired | 10 and 20 | now: eth1.10 `192.168.10.1`, eth1.20 `192.168.20.1` | sw1 e1-3 (trunk) |
| `sw1` | SR Linux switch | | after this lab: irb0.10 `.10.1`, irb0.20 `.20.1` | |

## Concepts for this lab

In `switching-inter-vlan-routing-router-on-a-stick`, you put all inter-VLAN routing onto one trunk
cable. But every packet between Sales and Engineering still went out to `r1` and back, a hairpin;
`switching-reading-ethernet-vlans` has the full comparison. This lab removes the outside router. It
moves the gateways *inside* `sw1`, as **Integrated Routing and Bridging (IRB)** interfaces.

**What an IRB interface is.** A Layer 3 switch can both bridge and route. For bridging it keeps Media Access Control (MAC) tables, one per VLAN. For routing it keeps an
Internet Protocol (IP) routing table. Nokia SR Linux and Juniper Junos call it an **IRB** interface; Cisco's Catalyst documentation calls it a
**VLAN interface**. It is the internal virtual port that connects one VLAN's
bridge table to the switch's routing table.

**How a packet crosses an IRB inside `sw1`.** When `pc1` (`192.168.10.11`) sends to `pc2`
(`192.168.20.12`):

1. `pc1` sends an Ethernet frame addressed to `irb0.10`'s Media Access Control (MAC) address.
2. `sw1`'s `mac-vrf` `vlan10` (SR Linux's separate bridge for VLAN 10) looks up that MAC, sees it is a local `irb-interface` entry, and hands
   the packet up to the `default` routing instance.
3. The `default` routing table finds `192.168.20.0/24` directly connected on `irb0.20`. It lowers
   the Time to Live (TTL) by 1 and looks up `pc2`'s MAC in `sw1`'s Address Resolution Protocol
   (ARP) table. Then it hands the new frame into `mac-vrf` `vlan20`.
4. `vlan20` forwards the frame straight out of `e1-2` to `pc2`. The packet never leaves the
   switch, so there is no hairpin.

**Two attachments per IRB in SR Linux.** Every `irb0.<N>` subinterface in SR Linux must be bound
in *two* places:

- in its Layer 2 `mac-vrf` (`vlan10`), so hosts in VLAN 10 can reach it at Layer 2;
- in the Layer 3 `default` network instance, so its IP subnet (`192.168.10.0/24`) enters the
  routing table.

Nokia's documentation says an IRB subinterface is operationally up only when it is associated with both a mac-vrf and a routed instance and has an IP address.

**Gateway migration and ARP cache refresh.** Because `irb0.10` keeps the exact same IP address
(`192.168.10.1`) that `r1` used, no PC needs its IP or default route changed. But `pc1`'s ARP
cache still maps `192.168.10.1` to `r1`'s old MAC until something refreshes it.

What refreshes it
here is the puzzle of this lab; the fold under **What happened** shows the capture. Always remove
the old gateway IP before you bring up the new one, so that two devices never answer ARP for it at
once.

## A router port inside the switch

Picture `r1` moved *inside* `sw1`, with its trunk replaced by an internal wire. That's an
**IRB** interface: a virtual routed port that sits in a VLAN
like any other port, but leads to the switch's own router instead of out of a cable. Cisco's
Catalyst documentation calls the same thing a VLAN interface, `interface Vlan10`.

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

```show
title: pc1's view of the gateway move
text: Live. Keep this card active while you commit Task 2 on sw1, then ping pc2 from pc1; the probes, the announcements and the first echo to the new MAC cross here.
live:
  link: pc1:eth1
  filter: arp or icmp
  label: ARP and ICMP
  color: "#1c7ed6"
```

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

**Predict.** `pc1` remembers `192.168.10.1` as `r1`'s MAC address, `02:00:00:00:01:01`. What will
it show after the move? And how many hops will a traceroute to `pc2` show?

```show
title: Routed inside the switch
text: The packet turns around inside sw1; r1 is no longer on the path.
simulate:
  - caption: "pc1 pings pc2. Its gateway, 192.168.10.1, now lives on sw1's irb0.10, so pc1 addresses the frame to irb0.10's MAC, and it enters sw1 on e1-1."
    send:
      - from: pc1
        to: sw1
        label: "to irb0.10's MAC"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Destination MAC: irb0.10's MAC, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 64}
        tag: [Destination MAC, TTL]
  - caption: "sw1 routes inside itself, from irb0.10 into irb0.20. It builds a new frame with source MAC irb0.20's, takes the TTL to 63 and sends it out of e1-2 to pc2. r1 is no longer on the path."
    send:
      - from: sw1
        to: pc2
        label: "from irb0.20's MAC"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: irb0.20's MAC, Destination MAC: pc2's MAC, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 63}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Source MAC, TTL]
  - caption: "pc2's reply goes to its own gateway, 192.168.20.1 on irb0.20, and turns around inside sw1 the same way."
    send:
      - path: [pc2, sw1, pc1]
        label: "reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.20.12, Destination IP: 192.168.10.11}
```

Run **pc1 pings pc2 (Sales to Engineering)**. The first tries can fail for a few seconds: `pc1`
keeps sending to `r1`'s MAC until `sw1` announces its own, about 6 seconds after the commit in our
runs. Run it again. Then run **pc1 traceroutes to pc2** and **pc1's routes and ARP table**.

```text
 1  192.168.10.1  0.923 ms
 2  192.168.20.12  0.256 ms

192.168.10.1 dev eth1 lladdr 1a:54:03:ff:00:41 REACHABLE
```

Read the `ip neigh` line at the bottom, field by field:

- `192.168.10.1` is the gateway IP, and `dev eth1` is `pc1`'s interface.
- `lladdr 1a:54:03:ff:00:41` is `sw1`'s newly learned IRB MAC address. It replaced `r1`'s `02:00:00:00:01:01`.
- `REACHABLE` means Linux recently confirmed two-way reachability with that neighbor.

### What happened

The traceroute looks the same as before: one hop, `192.168.10.1`. To `pc1` nothing changed but the
gateway's MAC address, which is now `sw1`'s IRB MAC (yours will differ). The packet never leaves `sw1`: it enters `vlan10`, is routed in `default`, and
leaves through `vlan20`, so the trunk to `r1` carries nothing. `sw1` now holds the ARP entries the router used to:

```on:sw1
show arpnd arp-entries
```

`192.168.10.11` sits on irb0.10 and `192.168.20.12` on irb0.20. Each has an expiry of `3 hours
from now`: the 4-hour default, counting down.

Now look at `vlan10`'s MAC table (`show network-instance vlan10 bridge-table mac-table all`). The
IRB MAC shows as type `irb-interface` with `Aging N/A`. It is the switch's own port into the VLAN,
which never ages out. `r1`'s `02:00:00:00:01:01` is still listed beside it, learned on
`ethernet-1/3.10`, until it ages out.

**Measured: the trunk before and after.** Before the tasks, we captured on `r1`'s `eth1` during
one ping from `pc1` to `pc2`. It caught four 802.1Q-tagged frames:

- the request arriving in VLAN 10 and leaving in VLAN 20;
- the reply arriving in VLAN 20 and leaving in VLAN 10.

That's the hairpin: every packet crossing the trunk twice. After Task 2, three pings caught nothing
on that interface. Before, `pc2` received the request with TTL 63; after, `pc1`'s replies come back
with TTL 63. That is one routing hop each way, first in `r1`, now in `sw1`.

<details class="deeper"><summary>Going deeper: moving a gateway without waiting for ARP</summary>

`pc1` didn't have to find the new gateway MAC by itself: `sw1` told it. A capture on `pc1`'s `eth1`
from the moment of the commit showed this, the same in two runs:

| Time after commit | Frame | Meaning |
|---|---|---|
| 0 to 6.3 s | six echo requests from `pc1` to `02:00:00:00:01:01` | `pc1` still sends to `r1`'s MAC; `r1` has no address, so nothing comes back |
| 0.5, 1.9, 3.4 s | `who-has 192.168.10.1 tell 0.0.0.0`, broadcast from `sw1`'s IRB MAC | three **ARP Probes**: "is anyone already using this address?" Nobody answers |
| 5.4, 7.4 s | `who-has 192.168.10.1 tell 192.168.10.1`, broadcast | two **ARP Announcements**, a form of gratuitous ARP: "this address is mine, at this MAC" |
| 6.3 s | echo request to `1a:04:03:ff:00:41` | `pc1` updated its existing entry from the first announcement; the ping works |

That is Request for Comments (RFC) 5227's address conflict detection, to the letter:

- `PROBE_NUM`: 3 probes, 1 to 2 seconds apart;
- `ANNOUNCE_WAIT`: 2 seconds;
- `ANNOUNCE_NUM`: then 2 announcements, `ANNOUNCE_INTERVAL` 2 seconds apart.

A probe carries sender IP `0.0.0.0`, so it can't pollute other hosts' ARP caches if the address turns out to be in use (RFC 5227 §2.1.1).

The announcement carries the address in both the sender and target fields (RFC 5227 §2.3). Linux updates an entry it already has when such an announcement arrives,
even with `arp_accept` at its default of 0, which is why `pc1` switched at once.

If `r1` had still held
`192.168.10.1`, it would have answered a probe. `sw1` would then have seen the conflict before
claiming the address: one more reason Task 1 comes first.

The ARP header inside the first announcement, read from the hex:

```figure
type: header
title: "ARP Announcement from sw1's irb0.10"
note: "Layout from RFC 826 and RFC 5227 §2.3."
fields:
  - {name: Hardware type, bits: 16, value: "1 (Ethernet)"}
  - {name: Protocol type, bits: 16, value: "0x0800 (IPv4)"}
  - {name: Hardware length, bits: 8, value: 6}
  - {name: Protocol length, bits: 8, value: 4}
  - {name: Operation, bits: 16, value: "1 (request)", about: "An announcement is a request nobody needs to answer"}
  - {name: Sender MAC, bits: 48, value: "1a:04:03:ff:00:41", highlight: true}
  - {name: Sender IP, bits: 32, value: "192.168.10.1", highlight: true, about: "0.0.0.0 in a probe"}
  - {name: Target MAC, bits: 48, value: "00:00:00:00:00:00", about: "Ignored"}
  - {name: Target IP, bits: 32, value: "192.168.10.1", highlight: true, about: "Same as sender IP: that is what makes it an announcement"}
```

A host that misses the announcement falls back on its own
timers; `sw1` itself keeps ARP entries for 4 hours by default.

First-hop redundancy protocols go
further and keep a *virtual* MAC that moves with the gateway address (the Virtual Router Redundancy Protocol (VRRP) uses 00-00-5E-00-01 followed by its virtual router ID (VRID), RFC 5798 §7.3), so hosts never see a new MAC
at all.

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

**Why the IRB MAC isn't `02:00:00:00:01:01`.** That MAC belonged to `r1`'s card. The gateway is
now `sw1`'s `irb0`, which has a MAC of its own, so `pc1` has to learn a new one. In Ethernet VPN (EVPN) data-center fabrics, RFC 9135 §4.1 lets every switch use the *same*
gateway IP and MAC (an **anycast gateway**), so a host that moves need not refresh its ARP entry.

**What "at switch speed" means.** On a hardware switch, a packet routed through an IRB stays inside the switch
instead of crossing a cable to an outside router; how fast that is depends on the platform. In this lab `sw1`
is a containerized SR Linux whose data plane runs in software, so don't read the lab's latency or
throughput as a hardware figure.

</details>

Step through the gateway move from pc1's point of view: the stale ARP entry, the new answer, and the
packet that now turns around inside sw1.

```show
title: The gateway moves into sw1
text: Simulated. r1's addresses are gone and irb0.10 and irb0.20 hold 192.168.10.1 and 192.168.20.1 on sw1.
start:
  ports:
    sw1:e1-1: {text: "irb0.10 .10.1", tone: ok}
    sw1:e1-2: {text: "irb0.20 .20.1", tone: ok}
    r1:eth1: {text: "no addresses", tone: muted}
tables:
  "pc1: ARP cache":
    columns: [IP address, MAC, state]
    rows: [[192.168.10.1, "02:00:00:00:01:01 (r1)", stale]]
simulate:
  - caption: pc1 still believes 192.168.10.1 is at r1's MAC. Its first echo request goes to that MAC, so sw1 bridges it up the trunk, and r1, with no addresses and no routes left, discards it. That is the first ping that can fail.
    send: [{path: [pc1, sw1, r1], label: "dst MAC r1", color: "#c92a2a", drop: "r1: no route"}]
  - caption: sw1 probes for 192.168.10.1 three times, then broadcasts an ARP Announcement saying 192.168.10.1 is at irb0.10's MAC. pc1 overwrites its existing entry on the spot, about 5 seconds after the commit in our runs.
    send:
      - {from: sw1, to: pc1, label: "ARP probe: anyone at .10.1?", color: "#1c7ed6"}
      - {from: sw1, to: pc1, label: "ARP announcement: .10.1 is sw1's MAC", color: "#2b8a3e", at: 0.8}
    tables: {"pc1: ARP cache": {set: [[192.168.10.1, "sw1's IRB MAC", reachable]]}}
  - caption: The next echo request is addressed to sw1's own MAC. sw1's VLAN 10 bridge sees its own address and hands the packet up to its routing table instead of out of a port.
    send: [{from: pc1, to: sw1, label: "dst MAC sw1", color: "#e8590c"}]
  - caption: The routing table finds 192.168.20.0/24 on irb0.20. sw1 lowers the TTL to 63, writes a new Ethernet header with pc2's MAC, and bridges it out of e1-2. The trunk to r1 carries nothing.
    send: [{from: sw1, to: pc2, label: "TTL 63", color: "#e8590c"}]
    links: {sw1:e1-3: blocked}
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
    why: "r1 has no addresses left, and the packet never leaves sw1. The hop shown is sw1's irb0.10."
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

- **Linux is built differently.** A Linux bridge with `vlan_filtering 1` (ip-link(8)) keeps all VLANs
  in one VLAN-aware bridge (`ip link add link br0 name br0.10 type vlan id 10` makes a VLAN device on it), and the kernel forwards between interfaces once ip_forward is on.
  SR Linux keeps a separate mac-vrf per VLAN instead; the -frr twin of this lab shows the Linux way.
- **Moving a gateway.** A host keeps the old gateway MAC until its ARP entry is refreshed. Here
  `sw1`'s ARP Announcement did that within seconds; a host that ignores announcements waits for
  its own timers. That's why gateways in real
  networks move with a virtual MAC that stays the same (`routing-vrrp`).

## Summary

- Router on a stick sends every packet between VLANs out to the router and back over one trunk. Routing inside the switch removes that hairpin.
- An Integrated Routing and Bridging (IRB) interface is an internal virtual port that connects one VLAN's bridge table to the switch's routing table, and it holds that VLAN's gateway address.
- In SR Linux an IRB subinterface must be attached twice: to the VLAN's mac-vrf, so hosts can reach it, and to a routed network instance, so its subnet enters the routing table.
- Remove the old gateway address before you bring up the new one, so that two devices never answer ARP for the same address.
- You moved both gateways into the switch without touching the PCs. The traceroute still shows one hop at the same address, but the gateway's MAC address changed.
- The switch probed for the address three times and then announced it. The announcement updated the PC's existing ARP entry within seconds.
- The old trunk carried four tagged frames for one ping before the move, and none after it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Integrated Routing and Bridging (IRB) | an internal virtual port that connects a VLAN's bridge table to the switch's routing table | Concepts for this lab |
| VLAN interface | Cisco's name for the same thing | Concepts for this lab |
| Hairpin | the trip of a packet out to an outside router and back over the same trunk | Concepts for this lab |
| mac-vrf | SR Linux's separate bridge for one VLAN | Concepts for this lab |
| Default network instance | the SR Linux routing instance whose table joins the subnets | Concepts for this lab |
| ARP Probe | a request with sender address 0.0.0.0 that asks whether anyone already uses an address | What happened |
| ARP Announcement | a gratuitous ARP that says an address is mine, at this MAC | What happened |
| Anycast gateway | the same gateway IP and MAC address on every switch, so a host that moves need not refresh its entry | What happened |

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

- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): `base_reachable_time` 30 s (valid for a random 1/2 to 3/2 of it), `delay_first_probe_time` 5 s, `ucast_solicit` and `mcast_solicit` 3, `retrans_time` 1 s (Going deeper: moving a gateway)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): the neighbor states reachable, stale, delay, probe, incomplete, failed (Going deeper: moving a gateway)
- [Nokia SR Linux: IRB interfaces](https://documentation.nokia.com/srlinux/25-10/books/interfaces/irb-interfaces-1.html):
  `irb0` subinterfaces in a mac-vrf and a routed network instance; up only when associated with both
- [Juniper: IRB and bridging](https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/topic-map/irb-and-bridging.html): Junos IRB interfaces are Layer 3 logical interfaces that route between VLANs
- [Cisco: inter-VLAN routing with Catalyst 3850](https://www.cisco.com/c/en/us/support/docs/lan-switching/inter-vlan-routing/218429-configure-inter-vlan-routing-with-cataly.html): the VLAN interface is each VLAN's gateway
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): vlan_filtering on a bridge
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): a router lowers the
  TTL of every packet it forwards
- [RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): anycast gateway: the same default gateway IP and MAC on every provider edge, so a moved host need not refresh its ARP entry (Going deeper)
- [RFC 5798 §7.3](https://www.rfc-editor.org/rfc/rfc5798.html#section-7.3): the virtual router MAC address of a first-hop redundancy protocol such as VRRP, which moves with the gateway (Going deeper)
- [Cisco IOS ARP timeout Q&A](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html): Cisco IOS default ARP cache timeout is four hours
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP, and why a host keeps a cached MAC address
- [Nokia SR Linux YANG models 25.10, `srl_nokia-interfaces-nbr.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/interfaces/srl_nokia-interfaces-nbr.yang): ARP `timeout` default 14400 s (Going deeper: moving a gateway)
- [RFC 5227 §2.3](https://www.rfc-editor.org/rfc/rfc5227.html#section-2.3): announcing an address with gratuitous ARP (Going deeper: moving a gateway)
- [RFC 5227 §2.1.1, §2.3](https://www.rfc-editor.org/rfc/rfc5227.html#section-2.1.1): ARP Probe and Announcement timing constants (`PROBE_NUM`, `ANNOUNCE_WAIT`, `ANNOUNCE_NUM`, `ANNOUNCE_INTERVAL`)
- Live output from this lab (SR Linux 25.10.1, Linux 6.8): the trunk capture before and after, the probe and announcement capture with hex on `pc1`, `sw1`'s MAC and ARP tables
- [Linux ip-sysctl, `arp_accept`](https://docs.kernel.org/networking/ip-sysctl.html): existing entries are updated by gratuitous ARP (Going deeper: moving a gateway)
