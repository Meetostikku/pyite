# Router on a stick

## Scenario

Sales and Engineering reach each other through `r1`, but every virtual LAN (VLAN, a separate local area network) costs a router port and a switch
port. In this lab you carry both VLANs to `r1` on **one** cable, the way you already carry them
between switches. The PCs keep their addresses and gateways; only `sw1` and `r1` change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 eth1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 eth2 |
| `r1` | Linux router | 10 and 20 | now: eth1 `192.168.10.1`, eth2 `192.168.20.1` | sw1 eth3, eth4 |

## Concepts for this lab

In `switching-inter-vlan-routing-gateway-frr`, `r1` routed between Sales and Engineering using one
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
`sw1` keeps its forwarding database (FDB, the MAC table) per VLAN and separates the frames by tag.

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

**Trunks on a Linux bridge.** `sw1` is a VLAN-aware Linux bridge (`br0`, created with
`vlan_filtering 1`). Each port has a list of VLANs. `bridge vlan add dev eth3 vid 10 pvid untagged`
makes `eth3` an access port for VLAN 10: untagged frames arriving on it belong to VLAN 10 (its Port
VLAN ID, PVID), and VLAN 10 frames leave it untagged. The same command without `pvid untagged` makes
VLAN 10 *tagged* on the port. A trunk is simply a port with several tagged VLANs. FRR, the routing
suite on this node, takes no part: bridging is the Linux kernel's job, as it is on Cumulus Linux and
SONiC switches.

## Before you start

- `switching-vlans-trunks`: a trunk carries several VLANs, each frame marked with an 802.1Q tag.
- `switching-inter-vlan-routing-gateway-frr`: a host sends off-LAN traffic to its gateway.

## One cable, several VLANs

The fix reuses the trunk. The switch port to the router becomes a trunk, and the router splits its
one physical port into several **subinterfaces**, one per VLAN. Each subinterface sends and receives
only frames with its VLAN's tag, and has its own Internet Protocol (IP) address, as if it were a separate port. People
call this *router on a stick*: one stick (cable) for every VLAN.

| r1 interface | Tag on the wire | Address | Gateway for |
|---|---|---|---|
| `eth1.10` | 802.1Q, VLAN 10 | `192.168.10.1/24` | Sales |
| `eth1.20` | 802.1Q, VLAN 20 | `192.168.20.1/24` | Engineering |

The switch side is the trunk you already know: VLANs 10 and 20 both tagged on `sw1`'s `eth3`.

**Task 1.** On `sw1`, turn `eth3` into a trunk (VLANs 10 and 20 tagged, nothing untagged), take
`eth4` out of VLAN 20 and shut it:

```bash on:sw1
bridge vlan del dev eth3 vid 10
bridge vlan add dev eth3 vid 10
bridge vlan add dev eth3 vid 20
bridge vlan del dev eth4 vid 20
ip link set eth4 down
bridge vlan show
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     switchport mode trunk
     switchport trunk allowed vlan 10,20
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html
```

Removing VLAN 10 and adding it back clears its `PVID Egress Untagged` flags. `bridge vlan show` now
lists `eth3` with `10` and `20` and no flags: both tagged.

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

```bash on:sw1
bridge fdb show br br0 dynamic | grep 02:00:00:00:01:01
```

`02:00:00:00:01:01` is learned on `eth3` twice, once with `vlan 10` and once with `vlan 20`. The cost of the stick: every routed packet
uses the trunk twice, so traffic between VLANs shares one link's capacity in both directions. Fine
for a branch office, a bottleneck for a busy campus. The next lab moves the routing into the switch.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-inter-vlan-routing-router-on-a-stick-frr
```

## Security lens

- The trunk to `r1` carries every VLAN. Plug a laptop into it, add a VLAN subinterface, and the
  laptop joins any VLAN the trunk allows.
- Notice it: a MAC address on `eth3` in sw1's FDB (VLAN 10 or 20) that isn't `r1`'s.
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
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan` (`pvid`,
  `untagged`) and `bridge fdb` on a VLAN-aware Linux bridge
