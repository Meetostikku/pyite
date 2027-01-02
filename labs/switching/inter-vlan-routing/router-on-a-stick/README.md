# Router on a stick

## Introduction

**The problem.** The gateway lab, `gateway`, gave a router one cable into each virtual LAN (VLAN).
That works, but every VLAN costs a router port and a switch port. Switches already carry many
VLANs on one cable, a **trunk**, by tagging each frame with its VLAN. A router can do the same:
one physical port, with one logical **subinterface** per VLAN, each holding that VLAN's gateway
address. This design is called **router on a stick**.

**Where it came from.** `gateway` tells where the host and router rules come from, and
`switching-vlans-access` tells the story of VLANs. The tag the router reads is the same 802.1Q tag
as on a trunk between switches, from `switching-vlans-trunks`.

**Where this lab fits.** This is the second of three labs on routing between VLANs. After `gateway`,
you move both VLANs onto one trunk to the router. The price is a hairpin: every packet between the
VLANs goes up that trunk and comes back down it. The next lab, `irb`, removes the hairpin by routing
inside the switch.

## Before you start

- `switching-vlans-trunks`: a trunk carries several virtual LANs (VLANs, separate local area
  networks), each frame marked with an 802.1Q tag.
<!-- only: srl -->
- `switching-inter-vlan-routing-gateway`: a host sends off-LAN traffic to its default gateway, and
<!-- /only -->
<!-- only: frr -->
- `switching-inter-vlan-routing-gateway-frr`: a host sends off-LAN traffic to its default gateway, and
<!-- /only -->
  a router rewrites the Ethernet header and lowers the Time to Live (TTL) of each packet.

## Scenario

Sales and Engineering reach each other through `r1`. But every VLAN costs a router port and a
switch port. In this lab you carry both VLANs to `r1` on
**one** cable, the way you already carry them between switches. The PCs keep their addresses and
gateways; only `sw1` and `r1` change.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
<!-- only: srl -->
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 e1-1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 e1-2 |
| `r1` | Linux router | 10 and 20 | now: eth1 `192.168.10.1`, eth2 `192.168.20.1` | sw1 e1-3, e1-4 |
<!-- /only -->
<!-- only: frr -->
| `pc1` | Sales PC | 10 | `192.168.10.11/24`, gateway `.1` | sw1 eth1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24`, gateway `.1` | sw1 eth2 |
| `r1` | Linux router | 10 and 20 | now: eth1 `192.168.10.1`, eth2 `192.168.20.1` | sw1 eth3, eth4 |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `switching-inter-vlan-routing-gateway`, `r1` routed between Sales and Engineering with one
<!-- /only -->
<!-- only: frr -->
In `switching-inter-vlan-routing-gateway-frr`, `r1` routed between Sales and Engineering with one
<!-- /only -->
physical cable per VLAN. It rewrote the Ethernet header and lowered the Time to Live (TTL) of every
packet; `switching-reading-ethernet-vlans` has the full walkthrough. This lab replaces those
separate cables with a single 802.1Q trunk and **router subinterfaces**.

**One port, several interfaces.** A router's Ethernet port normally takes untagged frames for one
subnet. An **802.1Q VLAN subinterface** is a logical interface on that port that handles one VLAN's
tag. Examples are `eth1.10` and `eth1.20` on Linux, or `GigabitEthernet1.10` on Cisco. With one per
VLAN, one physical network card acts like several independent Layer 3 interfaces:

- **Frames coming in:** the router reads the 4-byte 802.1Q tag. The tag is `0x8100` followed by a
  12-bit VLAN Identifier (VID). The router strips the tag and hands the packet to the matching
  subinterface: `eth1.10` for VID 10, `eth1.20` for VID 20. Frames with a VID that has no
  subinterface are not handed to any of them.
- **Frames going out:** when the routing table sends a packet out of `eth1.20`, the router adds an
  802.1Q tag with VID 20, then sends the frame onto the physical `eth1` wire.

All the subinterfaces ride on the same physical card, so `eth1.10` and `eth1.20` share the **same
Media Access Control (MAC) address** (`02:00:00:00:01:01`). That never confuses `sw1`, because
<!-- only: srl -->
`sw1` keeps a separate MAC table (`mac-vrf`) per VLAN and separates the frames by tag.
<!-- /only -->
<!-- only: frr -->
`sw1` keeps its forwarding database (FDB, the MAC table) per VLAN and separates the frames by tag.
<!-- /only -->

**The trade-off: the hairpin.** Router on a stick saves physical ports: one cable can serve dozens
of VLANs. The price is that every packet between VLANs goes up the link to `r1` and comes back down
the same link. Like a hairpin, it bends round and returns the way it came. (You'll predict the
exact tags in the Part below.)

So all routed traffic, in both directions, shares that one trunk,
along with any traffic the router itself sends.

How much that trunk can carry has no fixed figure. It depends on:

- the router model, and how it forwards: in software on a general-purpose processor, or in a
  hardware forwarding chip;
- the trunk's speed and the packet sizes;
- the features applied on the way through, such as access lists, address translation and
  quality-of-service policies.

When the trunk or the router runs out of capacity, the usual fixes are a faster link, several
links combined into one (link aggregation, a later lab), or routing on the switch itself (the next lab).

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

<!-- only: srl -->
**Trunks on SR Linux.** In Nokia SR Linux's model, a port with vlan-tagging true carries one
subinterface per VLAN. For a trunk to a switch you
create one bridged subinterface per VLAN and attach each to that VLAN's `mac-vrf`. Here that is
`ethernet-1/3.10` with `vlan encap single-tagged vlan-id 10`, and `.20` with `vlan-id 20`.
<!-- /only -->
<!-- only: frr -->
**Trunks on a Linux bridge.** `sw1` is a VLAN-aware Linux bridge (`br0`, created with
`vlan_filtering 1`). Each port has a list of VLANs. `bridge vlan add dev eth3 vid 10 pvid untagged`
makes `eth3` an access port for VLAN 10. Untagged frames arriving on it belong to VLAN 10, its Port
VLAN ID (PVID), and VLAN 10 frames leave it untagged.

The same command without `pvid untagged` makes
VLAN 10 *tagged* on the port. A trunk is simply a port with several tagged VLANs. FRR, the routing
suite on this node, takes no part: bridging is the Linux kernel's job.
<!-- /only -->

## One cable, several VLANs

The fix reuses the trunk. The switch port to the router becomes a trunk, and the router splits its
one physical port into several **subinterfaces**, one per VLAN. Each subinterface sends and receives
only frames with its VLAN's tag. Each has its own Internet Protocol (IP) address, as if it were a
separate port. People call this *router on a stick*: one stick (cable) for every VLAN.

| r1 interface | Tag on the wire | Address | Gateway for |
|---|---|---|---|
| `eth1.10` | 802.1Q, VLAN 10 | `192.168.10.1/24` | Sales |
| `eth1.20` | 802.1Q, VLAN 20 | `192.168.20.1/24` | Engineering |

<!-- only: srl -->
SR Linux uses the same idea on the switch side: a subinterface of `ethernet-1/3` per VLAN tag, each
placed in that VLAN's mac-vrf.
<!-- /only -->
<!-- only: frr -->
The switch side is the trunk you already know: VLANs 10 and 20 both tagged on `sw1`'s `eth3`.
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `sw1`, replace e1-3's untagged subinterface with one subinterface per tag (10 and
20), put each in its VLAN, and take e1-4 out of service:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `sw1`, turn `eth3` into a trunk (VLANs 10 and 20 tagged, nothing untagged), take
`eth4` out of VLAN 20 and shut it:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```bash on:sw1
bridge vlan del dev eth3 vid 10
bridge vlan add dev eth3 vid 10
bridge vlan add dev eth3 vid 20
bridge vlan del dev eth4 vid 20
ip link set eth4 down
bridge vlan show
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     switchport mode trunk
     switchport trunk allowed vlan 10,20
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html
```
<!-- only: frr -->

Removing VLAN 10 and adding it back clears its `PVID Egress Untagged` flags. `bridge vlan show` now
lists `eth3` with `10` and `20` and no flags: both tagged.
<!-- /only -->

Run **pc1 pings pc2 (Sales to Engineering)**. It fails: tagged frames now arrive at `r1`'s eth1,
and nothing there understands the tags yet.

Here is why that ping fails, before you fix it.

<!-- only: srl -->
```show
title: Tagged frames meet an untagged router port
text: Simulated. sw1's e1-3 now carries VLANs 10 and 20 tagged; r1's eth1 still has a plain address and no subinterfaces.
start:
  ports:
    sw1:e1-3: "trunk 10,20"
    r1:eth1: {text: "untagged only", tone: warn}
  links: {sw1:e1-4: down}
simulate:
  - caption: pc1 sends its echo request to its gateway's MAC as usual. sw1 puts it in VLAN 10 and sends it out of the trunk port with an 802.1Q tag, VLAN 10.
    send: [{path: [pc1, sw1], label: "dst MAC gateway", color: "#e8590c"}, {from: sw1, to: r1, label: "tag 10", color: "#e8590c", at: 0.7}]
  - caption: r1's eth1 expects plain frames. A frame with a VLAN 10 tag belongs to a VLAN 10 subinterface, and r1 has none yet, so the kernel discards it. Task 2 creates eth1.10 and eth1.20 for exactly these frames.
    send: [{from: sw1, to: r1, label: "tag 10", color: "#c92a2a", drop: "no eth1.10 yet"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Tagged frames meet an untagged router port
text: Simulated. sw1's eth3 now carries VLANs 10 and 20 tagged; r1's eth1 still has a plain address and no subinterfaces.
start:
  ports:
    sw1:eth3: "trunk 10,20"
    r1:eth1: {text: "untagged only", tone: warn}
  links: {sw1:eth4: down}
simulate:
  - caption: pc1 sends its echo request to its gateway's MAC as usual. sw1 puts it in VLAN 10 and sends it out of the trunk port with an 802.1Q tag, VLAN 10.
    send: [{path: [pc1, sw1], label: "dst MAC gateway", color: "#e8590c"}, {from: sw1, to: r1, label: "tag 10", color: "#e8590c", at: 0.7}]
  - caption: r1's eth1 expects plain frames. A frame with a VLAN 10 tag belongs to a VLAN 10 subinterface, and r1 has none yet, so the kernel discards it. Task 2 creates eth1.10 and eth1.20 for exactly these frames.
    send: [{from: sw1, to: r1, label: "tag 10", color: "#c92a2a", drop: "no eth1.10 yet"}]
```
<!-- /only -->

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

Notice three things in those two lines of `tcpdump` output:

- `length 102` is 4 bytes longer than the untagged 98-byte frame in the previous lab. The extra 4
  bytes are the 802.1Q tag.
- `ethertype 802.1Q (0x8100)` followed by `vlan 10, p 0` (and then `vlan 20, p 0`) shows the exact
  tag on the wire, and its Priority Code Point (PCP), here 0.
- `02:00:00:00:01:01` appears first as the destination MAC (coming in on `eth1.10`), then as the
  source MAC (going out on `eth1.20`).

Here is the first frame's header as `r1` receives it, built from that `tcpdump` line:

```figure
type: header
title: The tagged echo request arriving on r1's eth1 (VLAN 10)
note: "802.1Q tag layout; field masks as in Linux include/linux/if_vlan.h. Values from the tcpdump line above."
fields:
  - {name: Destination MAC, short: Dst MAC, bits: 48, value: "02:00:00:00:01:01", about: "r1, the Sales gateway"}
  - {name: Source MAC, short: Src MAC, bits: 48, value: "02:00:00:00:00:11", about: "pc1"}
  - {name: Tag Protocol Identifier, short: TPID, bits: 16, value: "0x8100", about: "\"an 802.1Q tag follows\", in the place where the EtherType normally sits"}
  - {name: Priority Code Point, short: PCP, bits: 3, value: 0, about: "tcpdump's p 0"}
  - {name: Drop Eligible Indicator, short: DEI, bits: 1, value: 0}
  - {name: VLAN Identifier, short: VID, bits: 12, value: 10, highlight: true, about: "picks eth1.10"}
  - {name: EtherType, bits: 16, value: "0x0800 (IPv4)", about: "the type of what follows the tag"}
```

The tag is the 4 bytes `81 00 00 0A`. The first two, `81 00`, say "a tag follows". The second two
are the Tag Control Information (TCI). PCP, the Drop Eligible Indicator (DEI) and the VID share
them. Linux reads the VID with the mask `0x0fff` and the priority with `0xe000`. So VLAN 10 at
priority 0 is TCI `0x000A`, and the frame coming back down tagged 20 carries `0x0014`.

The tagged Ethernet header is 18 bytes instead of 14 (`VLAN_ETH_HLEN` in the kernel). That is where
`length 102` comes from: 18 bytes of header plus the same 84-byte IPv4 packet the untagged frame
carried. The original EtherType isn't lost; it moves 4 bytes later, behind the tag.

A receiver that
doesn't understand tags sees EtherType `0x8100` and drops the frame. That's what `r1`'s plain eth1
did before Task 2.

### What happened

The same echo request crossed the cable twice: in with tag 10, out with tag 20, from `r1`'s MAC to
`pc2`'s. `eth1.10` and `eth1.20` share one MAC address (`02:00:00:00:01:01`); the tag, not the
MAC, tells the two VLANs apart. On `sw1`, the router's MAC now shows up in both VLANs on the trunk:

<!-- only: srl -->
```on:sw1
show network-instance vlan20 bridge-table mac-table all
```
<!-- /only -->
<!-- only: frr -->
```bash on:sw1
bridge fdb show br br0 dynamic | grep 02:00:00:00:01:01
```
<!-- /only -->

<!-- only: srl -->
`02:00:00:00:01:01` is learned on `ethernet-1/3.20`.
<!-- /only -->
<!-- only: frr -->
`02:00:00:00:01:01` is learned on `eth3` twice, once with `vlan 10` and once with `vlan 20`.
<!-- /only -->

The cost of the stick: every routed packet
uses the trunk twice, so traffic between VLANs shares one link's capacity in both directions. Fine
for a branch office, a bottleneck for a busy campus. The next lab moves the routing into the switch.

<details class="deeper"><summary>Going deeper: VLAN subinterfaces in Linux and SR Linux</summary>

**Linux.** `ip link add link eth1 name eth1.10 type vlan id 10` creates a separate network device
(the `8021q` kernel module) stacked on eth1.

On receive, the kernel reads the tag (the network card may already have moved it into packet metadata), finds the VLAN device for VID 10 and hands it
the untagged packet; a frame with a VID that has no VLAN device is not delivered to one. On send, it adds the tag.

`ip -d link show
eth1.10` shows `vlan protocol 802.1Q id 10`. The name is only a convention: the VID comes from
`id 10`, so a device called `sales` with `id 10` works the same.

Three details bite in production:

- **Shared MAC.** Every VLAN device inherits its parent's MAC unless you set one. That's why both
  gateways answer Address Resolution Protocol (ARP) requests with `02:00:00:00:01:01`. It's legal,
  because the switch learns per VLAN.
- **Maximum Transmission Unit (MTU).** The VLAN device's MTU defaults to the parent's, 1500 here (net/8021q/vlan.c copies it). The
  tag goes *outside* that MTU, so the parent card has to send frames 4 bytes longer than an
  untagged full-size frame.
- **Parent state.** The kernel passes the parent's link state to its VLAN devices (net/8021q/vlan.c), so if eth1 goes down every VLAN device on it follows: one cable is one
  failure for all your VLANs.

<!-- only: srl -->
**SR Linux.** A port with `vlan-tagging true` sorts each arriving frame into a subinterface by its
tag. `single-tagged vlan-id 10` takes VID 10, and `untagged` takes frames with no tag. Nokia's page does not state what happens to a frame that matches no
subinterface. The subinterface *index* (`.10`) is separate from the VLAN ID; matching uses
`vlan-id`. On a routed SR Linux port the same `vlan encap` lines would make Layer 3 subinterfaces,
exactly like `eth1.10` on `r1`.
<!-- /only -->
<!-- only: frr -->
**The switch side, on a Linux bridge.** `sw1`'s eth3 is now a member of VLANs 10 and 20, with
neither as its PVID. So an *untagged* frame arriving on eth3 has no VLAN to go into (the PVID is what assigns untagged frames to a VLAN, bridge(8)), so the bridge does not forward it. That is the "nothing untagged" in Task 1.

On Nokia SR Linux the same trunk is
one bridged subinterface per VLAN (`vlan encap single-tagged vlan-id 10`), each placed in that
VLAN's `mac-vrf`; the frames on the wire are identical.
<!-- /only -->

</details>

Step through that echo request on the stick, with r1's subinterfaces drawn as chips on its one
cable.

<!-- only: srl -->
```show
title: One echo request, two tags, one cable
text: Simulated. r1 has eth1.10 (192.168.10.1) and eth1.20 (192.168.20.1), sharing MAC 02:00:00:00:01:01.
start:
  ports:
    sw1:e1-3: "trunk 10,20"
    r1:eth1: {text: "eth1.10 · eth1.20", tone: ok}
  links: {sw1:e1-4: down}
tables:
  "the echo request on each hop":
    columns: [hop, tag, Ethernet src · dst, TTL]
    rows: []
simulate:
  - caption: pc1 sends the echo request untagged, destination MAC 02:00:00:00:01:01, its gateway. sw1 puts it in VLAN 10.
    send: [{from: pc1, to: sw1, label: "no tag", color: "#e8590c"}]
    tables: {"the echo request on each hop": {set: [["pc1 · sw1", none, "pc1 · r1", "64"]]}}
  - caption: sw1 sends it up the trunk tagged 10. r1 hands a frame tagged 10 to eth1.10, the Sales gateway.
    send: [{from: sw1, to: r1, label: "tag 10", color: "#e8590c"}]
    tables: {"the echo request on each hop": {set: [["sw1 · r1", "10", "pc1 · r1", "64"]]}}
  - caption: r1 finds 192.168.20.0/24 on eth1.20, lowers the TTL and builds a new frame from its MAC to pc2's. eth1.20 tags it 20, and it goes back down the same cable.
    send: [{from: r1, to: sw1, label: "tag 20", color: "#e8590c"}]
    tables: {"the echo request on each hop": {set: [["r1 · sw1", "20", "r1 · pc2", "63"]]}}
  - caption: sw1 removes the tag and delivers it out of pc2's access port. The reply makes the same two crossings the other way, tag 20 up and tag 10 down.
    send:
      - {from: sw1, to: pc2, label: "no tag", color: "#e8590c"}
      - {path: [pc2, sw1, r1, sw1, pc1], label: "echo reply", color: "#c2255c", at: 1.2}
    tables: {"the echo request on each hop": {set: [["sw1 · pc2", none, "r1 · pc2", "63"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One echo request, two tags, one cable
text: Simulated. r1 has eth1.10 (192.168.10.1) and eth1.20 (192.168.20.1), sharing MAC 02:00:00:00:01:01.
start:
  ports:
    sw1:eth3: "trunk 10,20"
    r1:eth1: {text: "eth1.10 · eth1.20", tone: ok}
  links: {sw1:eth4: down}
tables:
  "the echo request on each hop":
    columns: [hop, tag, Ethernet src · dst, TTL]
    rows: []
simulate:
  - caption: pc1 sends the echo request untagged, destination MAC 02:00:00:00:01:01, its gateway. sw1 puts it in VLAN 10.
    send: [{from: pc1, to: sw1, label: "no tag", color: "#e8590c"}]
    tables: {"the echo request on each hop": {set: [["pc1 · sw1", none, "pc1 · r1", "64"]]}}
  - caption: sw1 sends it up the trunk tagged 10. r1 hands a frame tagged 10 to eth1.10, the Sales gateway.
    send: [{from: sw1, to: r1, label: "tag 10", color: "#e8590c"}]
    tables: {"the echo request on each hop": {set: [["sw1 · r1", "10", "pc1 · r1", "64"]]}}
  - caption: r1 finds 192.168.20.0/24 on eth1.20, lowers the TTL and builds a new frame from its MAC to pc2's. eth1.20 tags it 20, and it goes back down the same cable.
    send: [{from: r1, to: sw1, label: "tag 20", color: "#e8590c"}]
    tables: {"the echo request on each hop": {set: [["r1 · sw1", "20", "r1 · pc2", "63"]]}}
  - caption: sw1 removes the tag and delivers it out of pc2's access port. The reply makes the same two crossings the other way, tag 20 up and tag 10 down.
    send:
      - {from: sw1, to: pc2, label: "no tag", color: "#e8590c"}
      - {path: [pc2, sw1, r1, sw1, pc1], label: "echo reply", color: "#c2255c", at: 1.2}
    tables: {"the echo request on each hop": {set: [["sw1 · pc2", none, "r1 · pc2", "63"]]}}
```
<!-- /only -->

```quiz
question: "One ping (a request and its reply) between pc1 and pc2. How many frames cross the sw1–r1 cable?"
choices:
  - text: "Four: the request up tagged 10 and down tagged 20, then the reply up tagged 20 and down tagged 10"
    correct: true
    why: "Every routed packet arrives on one subinterface and leaves by another, and both are on the same cable. So each direction crosses it twice."
  - text: "Two: the request and the reply, once each"
    why: "That would be true if the router had a separate cable per VLAN. On a stick, each packet goes up to r1 and comes back down."
  - text: "None: sw1 routes the ping itself now"
    why: "sw1 is still only switching in this lab. The routing is on r1, which is why every inter-VLAN packet has to reach it."
```

```quiz
question: "eth1.10 and eth1.20 share the MAC 02:00:00:00:01:01. How does r1 know which subinterface an arriving frame belongs to?"
choices:
  - text: "By the frame's 802.1Q tag: tag 10 goes to eth1.10, tag 20 to eth1.20"
    correct: true
    why: "A VLAN subinterface accepts only frames with its VLAN ID. The tag, not the MAC, tells the two VLANs apart on the shared cable."
  - text: "By the frame's destination IP address"
    why: "r1 has to pick the subinterface before it reads the IP header; the tag decides. The IP lookup comes afterwards, to choose the egress interface."
  - text: "By the source MAC: Sales PCs have different MACs from Engineering PCs"
    why: "r1 doesn't keep a list of which PC is in which VLAN. Any MAC could appear in any VLAN; only the tag says which one a frame is in."
```

```quiz
question: "Why is router on a stick a bottleneck for a busy campus?"
choices:
  - text: "All inter-VLAN traffic uses the one trunk twice, so it shares that link's capacity in both directions"
    correct: true
    why: "Each routed packet goes up and back down the same cable. Inter-VLAN traffic can never exceed what that one link carries."
  - text: "Tagged frames are slower to forward than untagged ones"
    why: "Adding or removing a 4-byte tag costs next to nothing. The limit is the capacity of the single cable, not the tag."
  - text: "The router can only hold two subinterfaces"
    why: "A router can have hundreds of VLAN subinterfaces on one port. The problem is that they all share that one port's bandwidth."
```

## Summary

- A trunk lets one router port serve many VLANs. The router splits the port into subinterfaces, one per VLAN, each with its own tag and its own gateway address.
- A frame coming in is handed to the subinterface that matches its 802.1Q tag. A packet going out of a subinterface gets that VLAN's tag.
- Subinterfaces on one port share its MAC address. The tag, not the MAC address, tells the VLANs apart, and the switch keeps what it learned separate per VLAN.
- Every packet between VLANs crosses the trunk twice, up with one tag and down with the other, so all routed traffic shares that one link.
- The 802.1Q tag adds 4 bytes, which is why the captured frame was 102 bytes long instead of 98.
- You turned the switch port into a trunk, and pings failed until the router had subinterfaces that understood the tags.
- One cable is also one failure: if the parent port goes down, every subinterface on it follows.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Router on a stick | one trunk cable to a router that routes between all its VLANs | One cable, several VLANs |
| Subinterface | a logical interface on a physical port that handles one VLAN's tag | Concepts for this lab |
| VLAN Identifier (VID) | the 12-bit VLAN number in the tag | Concepts for this lab |
| Hairpin | a packet that goes up a link and comes back down the same link | Concepts for this lab |
| Tag Control Information (TCI) | the last two bytes of the tag: priority, drop eligible bit and VLAN number | One cable, several VLANs |
| Priority Code Point (PCP) | the priority field in the tag, 0 in this lab's capture | One cable, several VLANs |
<!-- only: srl -->
| mac-vrf | SR Linux's separate MAC table for one VLAN | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Port VLAN ID (PVID) | the VLAN that untagged frames arriving on a port belong to | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check switching-inter-vlan-routing-router-on-a-stick
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check switching-inter-vlan-routing-router-on-a-stick-frr
```
<!-- /only -->

## Security lens

- The trunk to `r1` carries every VLAN. Plug a laptop into it, add a VLAN subinterface, and the
  laptop joins any VLAN the trunk allows.
<!-- only: srl -->
- Notice it: a MAC address on `ethernet-1/3.10` or `.20` in sw1's MAC table that isn't `r1`'s.
<!-- /only -->
<!-- only: frr -->
- Notice it: a MAC address on `eth3` in sw1's FDB (VLAN 10 or 20) that isn't `r1`'s.
<!-- /only -->
- Stop it: allow only the VLANs the router serves on that trunk, lock the port in a closed room, and
  never let access ports negotiate a trunk on their own.

## Further consideration

1. Inter-VLAN traffic now crosses one link twice. At what point would you add a second cable, and
   how would you share VLANs across the two without creating a loop?
2. The router still handles every packet between departments. What else could it do there that a
   plain switch can't, and why is that sometimes the reason to keep this design?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): Bridges and Bridged Networks, the VLAN bridge standard (the tag fields themselves are taken from the kernel headers below)
- [Linux include/linux/if_vlan.h](https://github.com/torvalds/linux/blob/master/include/linux/if_vlan.h): `VLAN_HLEN` 4 (the tag), `VLAN_ETH_HLEN` 18, TCI masks `VLAN_PRIO_MASK` `0xe000`, `VLAN_CFI_MASK` `0x1000`, `VLAN_VID_MASK` `0x0fff` (tag figure)
- [Linux net/8021q/vlan.c](https://github.com/torvalds/linux/blob/master/net/8021q/vlan.c): a new VLAN device copies the parent's MTU; parent up/down events are propagated to VLAN devices (Going deeper: subinterfaces)
- [Linux include/uapi/linux/if_ether.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_ether.h): `ETH_P_8021Q` `0x8100`, `ETH_P_IP` `0x0800` (tag figure)
- [ip-link(8), `type vlan`](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type vlan id`,
  VLAN subinterfaces in Linux, stacked on a parent interface (Going deeper: subinterfaces)
<!-- only: srl -->
- [Nokia SR Linux: subinterfaces and VLAN encapsulation](https://documentation.nokia.com/srlinux/25-10/books/interfaces/subinterfaces.html):
  `vlan encap single-tagged` and `untagged`; vlan-tagging; bridged subinterfaces go in a mac-vrf; index versus VLAN ID
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux: subinterfaces and VLAN encapsulation](https://documentation.nokia.com/srlinux/25-10/books/interfaces/subinterfaces.html): one bridged subinterface per VLAN tag, vlan encap single-tagged (Going deeper: the switch side)
- [Linux kernel net/bridge/br_fdb.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): the bridge's forwarding database is keyed by MAC and VLAN
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan` (`pvid`,
  `untagged`) and `bridge fdb` on a VLAN-aware Linux bridge
- [Linux kernel `net/8021q/vlan_dev.c`](https://github.com/torvalds/linux/blob/master/net/8021q/vlan_dev.c): a VLAN device takes its parent's MAC unless set (Going deeper: subinterfaces)
<!-- /only -->
