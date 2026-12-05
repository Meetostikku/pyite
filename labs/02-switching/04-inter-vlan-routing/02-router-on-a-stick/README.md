# Router on a stick

## Scenario

Sales and Engineering reach each other through `r1`, but every virtual LAN (VLAN, a separate local area network) costs a router port and a switch
port. In this lab you carry both VLANs to `r1` on **one** cable, the way you already carry them
between switches. The PCs keep their addresses and gateways; only `sw1` and `r1` change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 e1-1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 e1-2 |
| `r1` | Linux router | 10 and 20 | now: eth1 `192.168.10.1`, eth2 `192.168.20.1` | sw1 e1-3, e1-4 |

## Concepts for this lab

In `switching-inter-vlan-routing-gateway`, `r1` routed between Sales and Engineering using one
physical cable per VLAN, rewriting Ethernet headers and decrementing Time to Live (TTL) on every
packet (see `switching-reading-ethernet-vlans` for the full walkthrough). This lab replaces those
separate cables with a single 802.1Q trunk and logical **router subinterfaces**.

**How subinterfaces work on a router.** A router's physical Ethernet port normally handles untagged
frames for a single subnet. By creating **802.1Q VLAN subinterfaces** (such as `eth1.10` and
`eth1.20` on Linux, or `GigabitEthernet1.10` on Cisco), one physical network card acts like
multiple independent Layer 3 interfaces:

- On **ingress**, the router inspects the 4-byte 802.1Q tag (`0x8100` + 12-bit VLAN Identifier
  (VID)), strips the tag, and delivers the packet to the matching subinterface (`eth1.10` for
  VID 10, `eth1.20` for VID 20). Frames with an unconfigured VID are dropped.
- On **egress**, when the routing table forwards a packet out `eth1.20`, the router inserts an
  802.1Q tag with `VID = 20` before transmitting it onto the physical `eth1` wire.

Because all subinterfaces ride on the same physical card, `eth1.10` and `eth1.20` share the **same
Media Access Control (MAC) address** (`02:00:00:00:01:01`). That never confuses `sw1`, because
`sw1` keeps an independent MAC table (`mac-vrf`) per VLAN and separates the frames by tag.

**The hairpinning trade-off.** Router-on-a-stick saves physical ports — one cable can serve dozens
of VLANs — but every inter-VLAN packet **hairpins** across that single link twice (once tagged
VLAN 10 going up to `r1`, once tagged VLAN 20 coming back down to `sw1`). A 1 Gbit/s stick can
therefore carry at most 500 Mbit/s of full-duplex inter-VLAN throughput before saturating.

```figure
type: stack
title: One packet from pc1 to pc2, hop by hop
layers:
  - {name: Ethernet, bytes: 14}
  - {name: 802.1Q tag, bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "pc1 → sw1", values: {Ethernet: "pc1 → r1 MAC", IPv4: "TTL 64"}, drop: [802.1Q tag]}
  - {at: "sw1 → r1", values: {Ethernet: "pc1 → r1 MAC", 802.1Q tag: "VID 10", IPv4: "TTL 64"}}
  - {at: "r1 → sw1", values: {Ethernet: "r1 → pc2 MAC", 802.1Q tag: "VID 20", IPv4: "TTL 63"}}
  - {at: "sw1 → pc2", values: {Ethernet: "r1 → pc2 MAC", IPv4: "TTL 63"}, drop: [802.1Q tag]}
```

**SR Linux tagged subinterfaces.** On Nokia SR Linux, a trunk port isn't switched into a "trunk
mode" keyword; instead, you create one bridged subinterface per VLAN (`ethernet-1/3.10` with
`vlan encap single-tagged vlan-id 10`, and `.20` with `vlan-id 20`) and attach each subinterface to
its corresponding `mac-vrf`.

## Before you start

- `switching-vlans-trunks`: a trunk carries several VLANs, each frame marked with an 802.1Q tag.
- `switching-inter-vlan-routing-gateway`: a host sends off-LAN traffic to its gateway.

## One cable, several VLANs

The fix reuses the trunk. The switch port to the router becomes a trunk, and the router splits its
one physical port into several **subinterfaces**, one per VLAN. Each subinterface sends and receives
only frames with its VLAN's tag, and has its own Internet Protocol (IP) address, as if it were a separate port. People
call this *router on a stick*: one stick (cable) for every VLAN.

| r1 interface | Tag on the wire | Address | Gateway for |
|---|---|---|---|
| `eth1.10` | 802.1Q, VLAN 10 | `192.168.10.1/24` | Sales |
| `eth1.20` | 802.1Q, VLAN 20 | `192.168.20.1/24` | Engineering |

SR Linux uses the same idea on the switch side: a subinterface of `ethernet-1/3` per VLAN tag, each
placed in that VLAN's mac-vrf.

**Task 1.** On `sw1`, replace e1-3's untagged subinterface with one subinterface per tag (10 and
20), put each in its VLAN, and take e1-4 out of service:

```on:sw1
enter candidate
delete / network-instance vlan10 interface ethernet-1/3.0
delete / interface ethernet-1/3 subinterface 0
set / interface ethernet-1/3 subinterface 10 type bridged
set / interface ethernet-1/3 subinterface 10 vlan encap single-tagged vlan-id 10
set / interface ethernet-1/3 subinterface 20 type bridged
set / interface ethernet-1/3 subinterface 20 vlan encap single-tagged vlan-id 20
set / network-instance vlan10 interface ethernet-1/3.10
set / network-instance vlan20 interface ethernet-1/3.20
delete / network-instance vlan20 interface ethernet-1/4.0
set / interface ethernet-1/4 admin-state disable
commit now
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     switchport mode trunk
     switchport trunk allowed vlan 10,20
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html
```

Run **pc1 pings pc2 (Sales to Engineering)**. It fails: tagged frames now arrive at `r1`'s eth1,
and nothing there understands the tags yet.

**Task 2.** On `r1`, move the gateway addresses off eth1 and eth2 onto two VLAN subinterfaces of
eth1:

```bash on:r1
ip addr flush dev eth1
ip addr flush dev eth2
ip link add link eth1 name eth1.10 type vlan id 10
ip link add link eth1 name eth1.20 type vlan id 20
ip addr add 192.168.10.1/24 dev eth1.10
ip addr add 192.168.20.1/24 dev eth1.20
ip link set eth1.10 up
ip link set eth1.20 up
ip -br addr
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1.10
     encapsulation dot1Q 10
     ip address 192.168.10.1 255.255.255.0
    interface GigabitEthernet1.20
     encapsulation dot1Q 20
     ip address 192.168.20.1 255.255.255.0
  doc: https://www.cisco.com/c/en/us/support/docs/lan-switching/inter-vlan-routing/14976-50.html
```

**Predict.** A ping from `pc1` to `pc2` now crosses the sw1–r1 cable. How many times, and with
which tags?

```show
title: Both directions on one cable
text: Live ICMP on the sw1–r1 trunk. Run "pc1 pings pc2" while this card is active.
live:
  link: r1:eth1
  filter: icmp
  label: ICMP
```

Watch it on `r1` while you run the ping test again:

```bash on:r1
timeout 15 tcpdump -lnei eth1 -c 2 icmp
```

```text
02:00:00:00:00:11 > 02:00:00:00:01:01, ethertype 802.1Q (0x8100), length 102: vlan 10, p 0, ethertype IPv4 (0x0800), 192.168.10.11 > 192.168.20.12: ICMP echo request ...
02:00:00:00:01:01 > 02:00:00:00:00:12, ethertype 802.1Q (0x8100), length 102: vlan 20, p 0, ethertype IPv4 (0x0800), 192.168.10.11 > 192.168.20.12: ICMP echo request ...
```

Notice three things in those two lines of `tcpdump` output: `length 102` is 4 bytes longer than the
untagged 98-byte frame in the previous lab (the 4-byte 802.1Q tag); `ethertype 802.1Q (0x8100)`
followed by `vlan 10, p 0` (and then `vlan 20, p 0`) shows the exact tag and Priority Code Point
(PCP) on the wire; and `02:00:00:00:01:01` appears first as destination MAC (inbound on `eth1.10`)
and then as source MAC (outbound on `eth1.20`).

### What happened

The same echo request crossed the cable twice: in with tag 10, out with tag 20, from `r1`'s MAC to
`pc2`'s. `eth1.10` and `eth1.20` share one Media Access Control (MAC) address (`02:00:00:00:01:01`); the tag, not the MAC,
tells the two VLANs apart. On `sw1`, the router's MAC now shows up in both VLANs on the trunk:

```on:sw1
show network-instance vlan20 bridge-table mac-table all
```

`02:00:00:00:01:01` is learned on `ethernet-1/3.20`. The cost of the stick: every routed packet
uses the trunk twice, so traffic between VLANs shares one link's capacity in both directions. Fine
for a branch office, a bottleneck for a busy campus. The next lab moves the routing into the switch.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-inter-vlan-routing-router-on-a-stick
```

## Security lens

- The trunk to `r1` carries every VLAN. Plug a laptop into it, add a VLAN subinterface, and the
  laptop joins any VLAN the trunk allows.
- Notice it: a MAC address on `ethernet-1/3.10` or `.20` in sw1's MAC table that isn't `r1`'s.
- Stop it: allow only the VLANs the router serves on that trunk, lock the port in a closed room, and
  never let access ports negotiate a trunk on their own.

## Further consideration

1. Inter-VLAN traffic now crosses one link twice. At what point would you add a second cable, and
   how would you share VLANs across the two without creating a loop?
2. The router still handles every packet between departments. What else could it do there that a
   plain switch can't, and why is that sometimes the reason to keep this design?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): VLAN tags on a trunk
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type vlan id`, VLAN
  subinterfaces in Linux
- [Nokia SR Linux: subinterfaces and VLAN encapsulation](https://documentation.nokia.com/srlinux/25-10/books/interfaces/subinterfaces.html):
  `vlan encap single-tagged` and `untagged`
