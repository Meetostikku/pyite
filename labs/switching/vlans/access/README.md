# One switch, many LANs: access ports

## Introduction

**One switch, many LANs.** A virtual LAN (VLAN), defined by the Institute of Electrical and
Electronics Engineers (IEEE) in 802.1Q, is a separate local area network (LAN) made in software, so one switch can carry several LANs that never see each other's broadcasts.

**Broadcast domains, and why one LAN isn't enough.** On a plain switch, every port sits in one
**broadcast domain**. Every Address Resolution Protocol (ARP) request, every Dynamic Host
Configuration Protocol (DHCP) discover and every unknown-unicast flood reaches every host. If Sales
and Engineering share one broadcast domain, they share each other's broadcast noise. They can also
see each other's flooded frames.

**Where it came from.** The idea is older than the standard. W. David Sincoskie, who moved to the newly formed Bellcore in 1984, is
credited as the inventor of the VLAN ([IT History Society](https://www.ithistory.org/node/31201)); he and
Chase Cotton published "Extended Bridge Algorithms for Large Networks" in IEEE Network in 1988
([IEEE Xplore](https://doi.org/10.1109/65.3233)). The first edition of the VLAN standard, IEEE 802.1Q-1998,
was published in March 1999 ([IEEE](https://standards.ieee.org/standard/802_1Q-1998.html)).
`switching-primer` and `switching-reading-ethernet-vlans` tell the rest of Ethernet's story.

**Where it's used today.** The standard is still in force: its current edition, IEEE 802.1Q-2022,
covers the operation of Media Access Control (MAC) and VLAN bridges
([IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/)).

**Where this lab fits.** This is the first of three VLAN labs, right after the MAC table series
(`switching-mac-learning` to `switching-mac-ageing`). Here each host's port joins one VLAN;
`switching-vlans-trunks` then carries several VLANs over the cable between the switches, and
`switching-vlans-native` looks at the one VLAN that crosses it untagged.

## Before you start

- `switching-mac-learning` and `switching-mac-flooding`: how a switch learns addresses, floods what it
  can't place, and why all its ports form one broadcast domain.
- The network basics module: a subnet, and what an Address Resolution Protocol (ARP) broadcast is for.

Open both switches' **Switch** views. Their **VLANs** column shows which virtual LANs (VLANs) each
port carries. `eth0` is
the lab's management network: ignore it.

## Scenario

The office from the last series has grown into two departments, Sales and Engineering, with people
from both in each room. They share the same two switches, but they shouldn't share a local area
network (LAN). You'll split them with **VLANs**: separate LANs made in software. sw1 in room A is already
set up; your job is sw2.

| Node | Department | VLAN | Internet Protocol (IP) address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales, room A | 10 | `192.168.10.11/24` | sw1 eth1 |
| `pc2` | Engineering, room A | 20 | `192.168.20.12/24` | sw1 eth2 |
| `pc3` | Sales, room B | 10 | `192.168.10.13/24` | sw2 eth1 |
| `pc4` | Engineering, room B | 20 | `192.168.20.14/24` | sw2 eth2 |
| `sw1`, `sw2` | switches | | | joined by sw1 eth3 – sw2 eth3 |

Each department has its own IP subnet: one VLAN, one subnet. Getting *between*
them needs a router, which is a later lab.

## Concepts for this lab

This section covers how a VLAN-aware switch keeps traffic apart inside itself. For the full
background on Ethernet forwarding and 802.1Q tagging, see `switching-reading-ethernet-vlans`.

**What a VLAN does inside the switch.** A VLAN, defined by the Institute of Electrical and
Electronics Engineers (IEEE) in 802.1Q, splits one physical switch into several independent logical
switches. Inside, the switch gives every frame a 12-bit VLAN Identifier (VID, `1` to `4094`). It
keeps a separate Media Access Control (MAC) address table, the forwarding database (FDB), for each
VLAN. 802.1Q calls this Independent VLAN Learning ([802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf)).

A frame in VLAN 10 can *only* be forwarded
or flooded to other ports in VLAN 10. Broadcasts stop at the VLAN boundary.

This lab uses the VLAN label to keep two teams' broadcasts apart.

**Access ports, Port VLAN ID (PVID) and Egress Untagged.** In this lab a PC or printer sends and expects
ordinary untagged Ethernet frames. So a switch port facing an end host is
an **access port**, in a single VLAN. Two per-port rules make the VLAN invisible to the host:

- **Ingress (`PVID`):** when an untagged frame arrives from the PC, the switch marks it internally
  with this port's PVID. It is then switched inside that VLAN.
- **Egress (`Egress Untagged`):** when a frame in this VLAN leaves the port toward the PC, the
  switch strips any internal VLAN tag. The PC receives a standard Ethernet frame.

**What a tag looks like, when there is one.** Inside a switch the VLAN is just a number attached
to the frame. Some cables carry several VLANs: a **trunk**, the next lab. On a trunk the switch
writes the VLAN into the frame as a 4-byte **802.1Q tag**, inserted right after the source MAC
address ([Wireshark](https://wiki.wireshark.org/VLAN)):

```figure
type: header
title: 802.1Q tag on pc1's ARP broadcast, carrying VLAN 10
note: "Layout from IEEE 802.1Q."
fields:
  - {name: TPID, bits: 16, value: "0x8100", about: "Tag Protocol Identifier: where the EtherType was"}
  - {name: PCP, bits: 3, value: 0, about: Priority Code Point}
  - {name: DEI, bits: 1, value: 0, about: Drop Eligible Indicator}
  - {name: VID, bits: 12, value: 10, highlight: true, about: VLAN Identifier}
```

| Field | Size | What it says |
|---|---|---|
| **Tag Protocol Identifier (TPID)**, `0x8100` | 16 bits | sits where the EtherType would be: "a tag follows" |
| **Priority Code Point (PCP)** | 3 bits | a priority from 0 to 7, for quality of service (QoS) |
| **Drop Eligible Indicator (DEI)** | 1 bit | this frame may be dropped first under congestion (formerly the Canonical Format Indicator) |
| **VID** | 12 bits | the VLAN itself; 12 bits give 0 to 4095 |

After the tag comes the frame's real EtherType (`0x0806` for ARP, `0x0800` for IPv4). On an access
port the tag never appears on the wire: the PC sends and receives plain frames.

The Linux kernel spells out the same layout. `if_ether.h` has `ETH_P_8021Q 0x8100`. `if_vlan.h` has
`VLAN_PRIO_MASK 0xe000`, `VLAN_CFI_MASK 0x1000`, `VLAN_VID_MASK 0x0fff` and `VLAN_HLEN 4`.

**One VLAN, one IP subnet.** Hosts in different VLANs can't reach each other directly at Layer 2.
So each VLAN maps 1-to-1 to its own IP subnet: here, VLAN 10 = `192.168.10.0/24` for Sales and
VLAN 20 = `192.168.20.0/24` for Engineering.

**Why VLAN 1 must be removed from access ports.** A new Linux VLAN-aware bridge puts every port in
the default **VLAN 1** ([ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html)) (`1 PVID Egress Untagged`). Adding VLAN 10 as `pvid untagged` replaces the
PVID.

But the port stays a member of VLAN 1, and can still receive VLAN 1 broadcasts, until you
delete VLAN 1 from it. Always remove VLAN 1 when you set up an access port.

## Access ports

A VLAN splits one switch into several separate switches. You give each port a VLAN number, and the
switch only forwards a frame between ports in the same VLAN. Broadcasts, flooding and MAC learning
all stay inside it. It's like a building divided into flats: they share the
walls and wiring, but you can't walk from one flat into the next.

A port for an ordinary machine is an **access port**: it belongs to exactly one VLAN. Frames from
the PC arrive unmarked, the switch puts them in the port's VLAN, and the PC never sees a VLAN number.
Linux shows this with two words in `bridge vlan show`:

| Linux says | Meaning | On an access port |
|---|---|---|
| `PVID` (port VLAN ID) | the VLAN an *unmarked* frame arriving here goes into | the port's VLAN |
| `Egress Untagged` | frames of this VLAN leave this port unmarked | the port's VLAN |

Here is sw1, already done (the **VLANs on sw1's ports** test):

```text
port              vlan-id
eth1              10 PVID Egress Untagged      ← pc1, Sales
eth2              20 PVID Egress Untagged      ← pc2, Engineering
eth3              1 PVID Egress Untagged       ← the cable to sw2 (next lab)
                  10
                  20
```

Read `bridge vlan show` one column at a time:

- `port` is the bridge interface name.
- `vlan-id` lists every VLAN allowed on that port, one per line (several lines for a trunk like
  `eth3`).
- `PVID` marks the single VLAN given to incoming untagged frames.
- `Egress Untagged` means outgoing frames in that VLAN leave without an 802.1Q tag. VLANs listed
  *without* it, like `10` and `20` on `eth3`, leave tagged.

**Predict.** sw2 is straight out of the box: every port is in the default VLAN 1. Once pc3 is in VLAN
10 and pc4 in VLAN 20, will pc1 be able to reach pc3? Will pc2 hear pc1's broadcasts?

**Task 1.** Make sw2's eth1 (pc3) an access port in VLAN 10, and eth2 (pc4) an access port in VLAN
20. Each port gets its new VLAN and leaves VLAN 1.

```bash on:sw2
bridge vlan add dev eth1 vid 10 pvid untagged
bridge vlan del dev eth1 vid 1
bridge vlan add dev eth2 vid 20 pvid untagged
bridge vlan del dev eth2 vid 1
bridge vlan show
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/1
     switchport mode access
     switchport access vlan 10
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan.html
junos:
  cmd: |
    set vlans sales vlan-id 10
    set interfaces ge-0/0/1 unit 0 family ethernet-switching interface-mode access vlan members sales
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/topic-map/bridging-and-vlans.html#id-configuring-vlans-on-switches-with-enhanced-layer-2-support
eos:
  cmd: |
    interface Ethernet1
     switchport mode access
     switchport access vlan 10
  doc: https://www.arista.com/en/um-eos/eos-virtual-lans-vlans
```

Run **pc1 pings pc3 (Sales)**. Then open **Capture** on the pc2–sw1 link and run **pc1 sends an ARP
broadcast** (an ARP request, which goes to everyone).

### What happened

pc2's capture stays empty. pc1 and pc2 share a switch, but pc1's broadcast never reached pc2: VLAN 10
and VLAN 20 are separate broadcast domains.

The ping fails, and that's expected. sw1 sends pc1's frames to sw2 over eth3, but on sw2's side that
cable only carries VLAN 1, so sw2 drops them. Every port a VLAN must cross has to be in that VLAN,
including the ones between switches. That's the next lab.

Here is the evidence, from a run of this lab. First sw2 after Task 1 (`bridge vlan show`):

```text
port              vlan-id
eth3              1 PVID Egress Untagged
eth1              10 PVID Egress Untagged
eth2              20 PVID Egress Untagged
br0               1 PVID Egress Untagged
```

(`br0` is the bridge's own interface, the switch itself; it also sits in VLAN 1.) Then three
captures running at once while pc1 sent its two ARP broadcasts. On sw1's `eth3`, the cable to sw2
(`tcpdump -nnei eth3 arp`):

```text
02:00:00:00:00:11 > ff:ff:ff:ff:ff:ff, ethertype 802.1Q (0x8100), length 46: vlan 10, p 0, ethertype ARP (0x0806), Request who-has 192.168.10.99 (ff:ff:ff:ff:ff:ff) tell 192.168.10.11, length 28
```

Every field of the tag is there:

| In the capture | Tag field |
|---|---|
| `ethertype 802.1Q (0x8100)` | the TPID |
| `vlan 10` | the VID |
| `p 0` | the PCP |
| `ethertype ARP (0x0806)` | the real EtherType, after the tag |

The frame is 46 bytes: 14 of Ethernet header, 4 of tag and the 28-byte ARP message.

Captures on pc2's link and on sw2's `eth1` (pc3's port) caught `0 packets` in the same seconds. And
`bridge -s vlan show dev eth3` on sw2 still read `RX: 0 bytes 0 packets` for VLAN 1 afterwards. The
tagged frames were not counted in VLAN 1 on that port.

The MAC table shows the per-VLAN learning: `bridge fdb show br br0` on sw1 lists
`02:00:00:00:00:11 dev eth1 vlan 10 master br0`, pc1's MAC learned *in VLAN 10*.

```show
title: The tagged broadcast on sw1's uplink
text: Live. Run "pc1 sends an ARP broadcast". Each request crosses here with an 802.1Q tag, VID 10; sw2 drops it on arrival until its eth3 joins VLAN 10 in the next lab.
live:
  link: sw1:eth3
  filter: vlan and arp
  label: ARP · VID 10
  color: "#1c7ed6"
```

<details class="deeper"><summary>Going deeper: what the Linux bridge does with your four commands</summary>

A Linux bridge only looks at VLANs once **VLAN filtering** is switched on for it (the lab's start-up
config did that). From then on, each frame goes through three steps (see br_allowed_ingress() in the kernel's net/bridge/br_vlan.c):

1. **Classify.** An untagged frame on eth1 gets the port's PVID, 10. A tagged frame keeps the VID
   in its tag.
2. **Ingress filter.** If the port isn't a member of that VLAN, the frame is dropped right there.
   This is what killed the ping: sw1 sent pc1's frames tagged 10 on eth3, and sw2's eth3 was only a
   member of VLAN 1.
3. **Forward and egress.** Lookup happens in that VLAN's part of the FDB, and the frame leaves only
   by member ports, tagged or untagged as each port says.

You can see the per-VLAN table directly: after the Sales ping, `bridge fdb show br br0` lists
entries with `vlan 10` on them. The same MAC could appear twice, once per VLAN, on different
ports.

`bridge vlan del dev eth1 vid 1` matters because membership and PVID are separate settings. Adding
VLAN 10 with `pvid` moved the PVID, but eth1 stayed a *member* of VLAN 1, so VLAN 1 broadcasts
would still have reached pc3. A new port joins the bridge's `default_pvid` VLAN, 1, which is how
every port ends up in VLAN 1 by default.

</details>

<details class="deeper"><summary>Going deeper: VLAN numbers, scale and shared learning</summary>

**Numbers.** 1–4094 are usable. VLAN 1 is the default VLAN on a new Linux bridge. Some vendors reserve ranges for
internal use, so a network-wide VLAN plan avoids them. Cisco Catalyst 9000 switches, for example, reserve 1002–1005
for Token Ring and Fiber Distributed Data Interface (FDDI) media ([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan.html)).

**Scale.** Request for Comments (RFC) 7348 calls the limit of 4094 VLANs inadequate for large cloud data centers
([§1](https://www.rfc-editor.org/rfc/rfc7348.html#section-1)). Virtual Extensible LAN (VXLAN, RFC 7348) has a 24-bit identifier, about 16
million segments ([§5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5)).

**Independent or shared learning.** 802.1Q allows two models. In **Independent VLAN Learning
(IVL)**, which the Linux bridge uses, each VLAN has its own FDB, keyed by (MAC, VLAN). In **Shared
VLAN Learning (SVL)**, several VLANs share one table, so a MAC learned in one is known in the
others. SVL is what the 802.1Q Annex B draft pairs with designs such as an 'asymmetric' VLAN configuration, in which a server's frames get one VID and its clients' frames another.

</details>

Step through both results: the broadcast that stayed in VLAN 10, and the ping that died at sw2's end
of the cable.

```show
title: What sw1 and sw2 did with pc1's frames
text: Simulated. sw1's eth3 carries VLANs 10 and 20 tagged; sw2's eth3 is still only in VLAN 1.
start:
  ports:
    sw1:eth1: "PVID 10"
    sw1:eth2: {text: "PVID 20", tone: warn}
    sw1:eth3: "1 · 10,20 tagged"
    sw2:eth3: {text: "VLAN 1 only", tone: bad}
    sw2:eth1: "PVID 10"
    sw2:eth2: {text: "PVID 20", tone: warn}
simulate:
  - caption: pc1 sends an ARP broadcast, an ordinary untagged frame. It enters sw1 on eth1, whose PVID is 10, so sw1 puts it in VLAN 10.
    send: [{from: pc1, to: sw1, label: "ARP broadcast", color: "#1c7ed6"}]
  - caption: sw1 floods it only out of other ports in VLAN 10. eth2 is in VLAN 20, so pc2 gets nothing; your empty capture. eth3 is in VLAN 10, tagged, so a copy leaves with an 802.1Q tag, VID 10.
    send:
      - {from: sw1, to: pc2, label: broadcast, color: "#1c7ed6", drop: "port in VLAN 20"}
      - {from: sw1, to: sw2, label: "tag VID 10", color: "#1c7ed6"}
  - caption: sw2's eth3 is a member of VLAN 1 only. A frame tagged for VLAN 10 isn't allowed in on that port, so sw2 drops it at ingress. pc3 never hears the request, and the ping can't start.
    send: [{from: sw2, to: pc3, label: "VID 10", color: "#c92a2a", drop: "VLAN 10 not on eth3"}]
  - caption: The access ports on sw2 are right; the cable between the switches is the gap. Every port a VLAN crosses must be a member of it, which is the next lab's trunk.
    ports: {sw2:eth3: {text: "needs 10 and 20", tone: warn}}
```

```quiz
question: "pc1 and pc2 are both plugged into sw1. Why didn't pc1's ARP broadcast reach pc2?"
choices:
  - text: "pc1's port has PVID 10 and pc2's port is in VLAN 20, and a broadcast is flooded only within its own VLAN"
    correct: true
    why: "sw1 put the frame in VLAN 10 when it arrived on eth1. Flooding then uses only ports that are members of VLAN 10, and eth2 isn't."
  - text: "pc2 ignored it because its IP address is in a different subnet"
    why: "The capture on pc2's link was empty: the frame never left sw1 toward pc2. The switch blocked it, not pc2's IP settings."
  - text: "sw1 hasn't learned pc2's MAC yet"
    why: "Broadcasts are flooded whatever the MAC table holds. The only thing that stopped this one is the VLAN boundary."
```

```quiz
question: "After Task 1, pc3's port on sw2 is in VLAN 10, yet pc1 still can't ping pc3. Where is the frame lost?"
choices:
  - text: "At sw2's eth3, which is only in VLAN 1, so a frame tagged for VLAN 10 isn't allowed in"
    correct: true
    why: "sw1 sends the frame tagged VID 10 out of its eth3, but on sw2 that port isn't a member of VLAN 10. With VLAN filtering on, the bridge drops it on arrival."
  - text: "At sw1's eth1, because pc1 doesn't tag its frames"
    why: "Ordinary hosts on access ports don't tag. sw1 classifies pc1's untagged frames into VLAN 10 from eth1's PVID."
  - text: "At pc3, because pc3 doesn't know it's in VLAN 10"
    why: "pc3 doesn't need to know: its access port would deliver the frame untagged. The frame simply never gets that far."
```

## Summary

- A VLAN splits one switch into independent logical switches, each with its own MAC address table and its own broadcast domain.
- An access port belongs to one VLAN and faces an ordinary host, which sends and receives plain untagged frames.
- The PVID is the VLAN given to untagged frames that arrive, and Egress Untagged means frames of that VLAN leave without a tag.
- You put two ports of the second switch into VLANs 10 and 20, and removed the default VLAN 1 from both.
- A broadcast from Sales never reached Engineering on the same switch.
- Hosts in one VLAN on two switches still can't talk until every port between them carries that VLAN, including the one between the switches.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VLAN | a separate LAN made in software inside a switch | Concepts for this lab |
| Broadcast domain | the ports, and hosts, that a broadcast reaches | Concepts for this lab |
| VLAN Identifier (VID) | the 12-bit number that names a frame's VLAN | Concepts for this lab |
| Access port | a port to an end host, in exactly one VLAN | Access ports |
| Port VLAN ID (PVID) | the VLAN an untagged frame goes into when it arrives on the port | Access ports |
| Egress Untagged | frames of this VLAN leave the port without a tag | Access ports |
| Independent VLAN Learning (IVL) | each VLAN keeps its own MAC address table | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-vlans-access
```

## Security lens

- A VLAN is only as separate as the port settings. Anyone who can change a port's VLAN can drop a
  machine into another department's LAN.
- Notice it: compare `bridge vlan show` with what the port should be, and alert on any change.
- Stop it: control who may change switch config, and use port-based network access control (IEEE 802.1X) to decide who may use a port.

## Further consideration

1. VLANs separate broadcast domains, but every VLAN still crosses the same switches. What can one
   VLAN still do to another (loops, floods, a busy switch processor), and when do you need separate
   hardware?
2. Who should be allowed to change a port's VLAN, and how would you notice a port quietly moved into
   the finance VLAN?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): the current edition (active, published December 2022), covering the operation of MAC and VLAN Bridges
- [IEEE 802.1Q-1998](https://standards.ieee.org/standard/802_1Q-1998.html): the first edition of the VLAN standard, published March 1999 (Introduction)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan add/del/show`,
  `pvid` and `untagged`
- [Linux bridge documentation](https://docs.kernel.org/networking/bridge.html): VLAN filtering
- [ip-link(8), `vlan_filtering` and `vlan_default_pvid`](https://man7.org/linux/man-pages/man8/ip-link.8.html): VLAN filtering on a Linux bridge and the default PVID 1 (Going deeper: four commands)
- [Linux kernel `net/bridge/br_fdb.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): FDB entries keyed by (MAC, VLAN) (Going deeper: VLAN numbers)
- [RFC 7348 §1 and §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the 4094-VLAN limit called inadequate; VXLAN's 24-bit network identifier (Going deeper: VLAN numbers)
- [Linux kernel `include/linux/if_vlan.h`](https://github.com/torvalds/linux/blob/master/include/linux/if_vlan.h) and [`include/uapi/linux/if_ether.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_ether.h): the 4-byte tag, TPID `0x8100`, PCP/DEI/VID masks (Concepts)
- Live output from this lab (kernel 6.8): `bridge vlan show` and `bridge -s vlan show` on sw2, `tcpdump -e` on sw1 eth3, pc2 and sw2 eth1 during the ARP test, `bridge fdb show` on sw1
- [Cisco Catalyst 9000 VLAN configuration guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan.html): VLANs 1002–1005 reserved for Token Ring and FDDI (Going deeper: VLAN numbers)
- [IT History Society, W. David Sincoskie](https://www.ithistory.org/node/31201): moved to the newly formed Bellcore in 1984; credited as the inventor of the VLAN (Introduction)
- W. D. Sincoskie and C. J. Cotton, ["Extended Bridge Algorithms for Large Networks"](https://doi.org/10.1109/65.3233), IEEE Network 2(1), 1988: the title, venue and year only; the paper itself could not be opened (Introduction)
- [IEEE 802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf): independent and shared VLAN learning, and the asymmetric VLAN example (Concepts; Going deeper: shared learning)
- [Wireshark VLAN page](https://wiki.wireshark.org/VLAN): the tag's position and fields; DEI replaced the CFI (Concepts)
- [Linux net/bridge/br_vlan.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_vlan.c): br_allowed_ingress() and the egress handling (Going deeper: four commands)
