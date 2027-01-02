# The native VLAN

## Introduction

**The exception on a trunk.** An 802.1Q trunk tags every frame with its virtual LAN (VLAN), with
one exception: it can let **one** VLAN cross the cable without a tag, the **native VLAN**. An
untagged frame carries no VLAN number on the wire, so each end of the cable decides for itself which
VLAN it belongs to. When the two ends disagree, frames cross into the wrong VLAN.

**Where it came from.** `switching-vlans-access` told where VLANs came from. The name "native VLAN"
isn't the standard's: the Institute of Electrical and Electronics Engineers (IEEE) 802.1Q
conformance text speaks of a port's Port VLAN ID (PVID) and of which VLANs are sent untagged
([802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf)).
On Cisco switches, VLAN 1 is the native VLAN by default, and Cisco's campus design guide advises
moving it to an unused VLAN, or tagging it, to stop an attack called VLAN hopping
([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)).

**Where this lab fits.** This is the last of three VLAN labs, after `switching-vlans-access` and
`switching-vlans-trunks`. You find a native VLAN mismatch on the trunk and fix it. The next series,
starting with `switching-inter-vlan-routing-gateway`, joins the VLANs with a router.

## Before you start

- `switching-vlans-trunks`: trunks, the 802.1Q tag, and the port's own virtual LAN (VLAN), which it
  gives to untagged frames.

## Scenario

Sales and Engineering now cross the trunk tagged, and both work. But the trunk still carries one
virtual LAN (VLAN) without a tag, VLAN 1, on both ends. (A VLAN is a separate local area network
(LAN) made in software.) In this lab you see what happens when the two ends disagree about that
VLAN, and make the disagreement harmless. Every PC keeps its Internet Protocol (IP) address.

| Node | Department | VLAN | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc3` | Sales | 10 | `192.168.10.11`, `.13` | sw1 eth1, sw2 eth1 |
| `pc2`, `pc4` | Engineering | 20 | `192.168.20.12`, `.14` | sw1 eth2, sw2 eth2 |

## Concepts for this lab

In `switching-vlans-access` and `switching-vlans-trunks` you built access ports, and an 802.1Q trunk
that carries tagged frames for VLANs 10 and 20. This lab looks at the one exception on an 802.1Q
trunk: the **untagged** VLAN. For the full background, see `switching-reading-ethernet-vlans`.

**What the native VLAN is.** An 802.1Q trunk can let **one** VLAN cross the cable without a 4-byte
tag. That VLAN is the **native VLAN**. The Institute of Electrical and Electronics Engineers (IEEE)
802.1Q conformance text speaks of a port's **Port VLAN ID (PVID)** and of which VLANs are sent untagged
([802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf)), so on Linux the native VLAN is the PVID
combined with **Egress Untagged**. On Cisco switches, **VLAN 1** is the native VLAN by default
([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)).

**What the tag looks like.** The 4-byte tag sits between the source Media Access Control (MAC)
address and the EtherType:

- The first two bytes, the Tag Protocol Identifier (TPID), are `0x8100`: "a VLAN tag follows".
- The next two bytes, the Tag Control Information, hold a 3-bit priority (Priority Code Point,
  PCP, 0 to 7), a 1-bit Drop Eligible Indicator (DEI) and the 12-bit VLAN Identifier (VID). DEI
  replaced the Canonical Format Indicator bit ([Wireshark](https://wiki.wireshark.org/VLAN)).

This is pc2's Address Resolution Protocol (ARP) request on the trunk, as we captured it in this lab:

```text
02:00:00:00:00:12 > ff:ff:ff:ff:ff:ff, ethertype 802.1Q (0x8100), length 46: vlan 20, p 0, ethertype ARP (0x0806)
0x0000:  ffff ffff ffff 0200 0000 0012 8100 0014
0x0010:  0806 0001 0800 0604 0001 0200 0000 0012
```

```figure
type: header
title: The 802.1Q tag in pc2's ARP request (bytes 12-15 of the frame)
fields:
  - {name: TPID, bits: 16, value: "0x8100", about: "Where the EtherType would be: 'a VLAN tag follows'"}
  - {name: PCP, bits: 3, value: 0, about: "Priority 0 to 7; tcpdump prints it as p 0"}
  - {name: DEI, bits: 1, value: 0, about: "Drop Eligible Indicator"}
  - {name: VID, bits: 12, value: 20, highlight: true, about: "0x014 = VLAN 20, Engineering"}
  - {name: EtherType, bits: 16, value: "0x0806", about: "The real payload type, ARP, pushed 4 bytes later"}
```

The tagged frame is 4 bytes longer than the untagged ARP frame: 46 against 42 bytes. (`tcpdump`
counts without the frame check sequence, and these virtual links don't pad short frames to the
60-byte Ethernet minimum, which is 46 bytes of payload plus the 14-byte header; [Request for Comments (RFC) 894](https://www.rfc-editor.org/rfc/rfc894.html).)

An untagged frame has nothing between the source MAC and `0806`, so nothing names its VLAN. The
receiving port supplies one: its PVID. The Linux kernel documents the bridge default PVID as the
"VLAN ID applied to untagged and priority-tagged incoming packets".

**Why both ends must agree.** An untagged frame carries no VID on the wire. So the receiving switch
can't know which VLAN the sender meant. It puts every incoming untagged frame into its *own* PVID,
whatever the other end intended. The two ends of a trunk must therefore agree on the native VLAN.
The first experiment below shows what happens when they don't.

**VLAN hopping by double tagging.** Leaving a user VLAN as the native VLAN on a trunk (especially the
default VLAN 1) also opens the door to a classic Layer 2 attack ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)):

1. An attacker on an access port in the native VLAN crafts a frame with **two** 802.1Q tags. The
   outer tag matches the native VLAN. The inner tag names a target VLAN, for example VLAN 20.
2. The first switch sees that the outer tag matches the trunk's native VLAN. It strips that tag on
   the way out and sends the remaining single-tagged frame across the trunk.
3. The receiving switch reads the inner tag (`VID = 20`) and delivers the frame straight into
   VLAN 20.

```figure
type: stack
title: Double-tagged VLAN hopping frame, hop by hop
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Outer 802.1Q, bytes: 4, about: "Matches the trunk's native VLAN; stripped by sw1"}
  - {name: Inner 802.1Q, bytes: 4, highlight: true, about: "Target victim VLAN; survives across the trunk"}
  - {name: Payload, bytes: "46-1500"}
hops:
  - {at: "attacker → sw1", values: {Ethernet: "attacker → pc4", Outer 802.1Q: "VID 1 (native)", Inner 802.1Q: "VID 20", Payload: "data"}}
  - {at: "sw1 → sw2 (trunk)", values: {Ethernet: "attacker → pc4", Inner 802.1Q: "VID 20", Payload: "data"}, drop: [Outer 802.1Q]}
  - {at: "sw2 → pc4 (VLAN 20)", values: {Ethernet: "attacker → pc4", Payload: "data"}, drop: [Outer 802.1Q, Inner 802.1Q]}
```

**The hardening rule: a dedicated, unused native VLAN.** Cisco advises assigning the native VLAN to an unused ID, or tagging it, to avoid VLAN hopping ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)).

Native-VLAN leaks and double tagging both
vanish if **no user port belongs to the native VLAN**. Give the trunk an unused VLAN ID as its PVID
on both ends (such as VLAN 99), and remove VLAN 1 from the trunk. Then every real user VLAN crosses
the trunk tagged.

## The untagged VLAN on a trunk

A trunk can carry one VLAN *without* tags: the **native VLAN**. Any untagged frame that arrives on a
trunk goes into it, so devices that don't understand tags still work. In Linux the native VLAN is the
trunk's PVID: sw1's eth3 shows `1 PVID Egress Untagged`. VLAN 1 is the Linux bridge's default PVID, and Cisco's default native VLAN.

The catch: an untagged frame carries nothing that says which VLAN it came from. Each end of the trunk
*assumes* it belongs to its own native VLAN, so the two ends have to agree.

### What if the two ends disagree?

**Predict.** Make VLAN 20 the native VLAN on sw2's end only. sw1's end still says VLAN 1. What
happens to Engineering's pings?

```bash on:sw2
bridge vlan add dev eth3 vid 20 pvid untagged
bridge vlan show dev eth3
```

Run **pc2 pings pc4 (Engineering)**. Then open **Capture** on the sw1–sw2 link with the filter `arp`,
run it again, and look at sw1's MAC table.

```text
02:00:00:00:00:12 → ff:ff:ff:ff:ff:ff ARP 46 Who has 192.168.20.14? Tell 192.168.20.12
02:00:00:00:00:14 → 02:00:00:00:00:12 ARP 42 192.168.20.14 is at 02:00:00:00:00:14
```

pc2's request still crosses tagged, ID 20 (46 bytes), and reaches pc4. There's no 802.1Q line on
pc4's reply (42 bytes):

```mermaid
sequenceDiagram
  participant pc4
  participant sw2
  participant sw1
  pc4->>sw2: ARP reply
  Note over sw2: VLAN 20
  sw2->>sw1: no tag (20 is native)
  Note over sw1: no tag = VLAN 1
  Note over sw1: pc2 is in VLAN 20
```

We ran this with a capture on `sw1:eth3`. The bytes show the difference: the request has
`8100 0014` after the source MAC, the reply goes straight to the ARP EtherType.

```text
request: ffff ffff ffff 0200 0000 0012 8100 0014 0806 ...
reply:   0200 0000 0012 0200 0000 0014 0806 0001 ...
```

sw2's port list explains why. Adding VLAN 20 with `pvid untagged` moved the PVID from VLAN 1 to
VLAN 20, but VLAN 1 is still a member and still `Egress Untagged`, so sw2's trunk now sends two
VLANs untagged:

```text
port              vlan-id
eth3              1 Egress Untagged
                  10
                  20 PVID Egress Untagged
```

To watch it yourself, keep this card active and run the Engineering ping again:

```show
title: ARP on the sw1–sw2 trunk
text: Live. Keep this card active, then run pc2 pings pc4. With VLAN 20 native on sw2 only, expect the request with vlan 20 and the reply with no 802.1Q tag.
live: {link: "sw1:eth3", filter: "arp", label: "sw1–sw2 trunk", color: "#e8590c"}
```

sw2 sends VLAN 20 untagged, because that's its native VLAN. sw1 files the untagged frame in *its*
native VLAN, 1. Its MAC table shows pc4 in **VLAN 1**: `bridge fdb show br br0` on sw1 lists
`02:00:00:00:00:14 dev eth3 vlan 1`, next to `02:00:00:00:00:12 dev eth2 vlan 20`.

The reply never
reaches pc2, so pc2 asks again and the ping never starts. Engineering traffic has landed in the
wrong LAN, a leak between VLANs that nobody configured.

Here is the same leak step by step, with sw1's MAC table beside it.

```show
title: pc4's ARP reply lands in VLAN 1
text: Simulated. sw2's trunk port has native VLAN 20; sw1's still has native VLAN 1.
start:
  ports:
    sw1:eth3: {text: "native 1", tone: warn}
    sw2:eth3: {text: "native 20", tone: bad}
    sw1:eth2: "PVID 20"
tables:
  "sw1: MAC table":
    columns: [VLAN and MAC, port]
    rows: []
simulate:
  - caption: pc2's ARP request for 192.168.20.14 crossed the trunk tagged ID 20 and reached pc4. pc4 answers with a unicast ARP reply to pc2's MAC. sw2 puts it in VLAN 20 from pc4's port.
    send: [{from: pc4, to: sw2, label: "ARP: .20.14 is at …:14", color: "#2b8a3e"}]
  - caption: VLAN 20 is now sw2's native VLAN on the trunk, so sw2 sends the frame out of eth3 with no tag at all.
    send: [{from: sw2, to: sw1, label: "no tag", color: "#c92a2a"}]
  - caption: sw1 has nothing to read, so it assumes the frame is in its own native VLAN, 1, and learns pc4 in VLAN 1. It doesn't know pc2 in VLAN 1, so it floods within VLAN 1; pc2's port is in VLAN 20, so the reply never reaches pc2.
    send: [{from: sw1, to: pc2, label: "VLAN 1 frame", color: "#c92a2a", drop: "pc2 is in VLAN 20"}]
    tables: {"sw1: MAC table": {set: [["1 · pc4", eth3]]}}
  - caption: Nothing on either switch reports an error. The link is up, both ends are configured as their owners intended, and Engineering's traffic quietly leaks into VLAN 1.
```

Put VLAN 20 back to tagged before you go on:

```bash on:sw2
bridge vlan add dev eth3 vid 20
```

That makes VLAN 20 tagged again, but it doesn't give VLAN 1 its PVID back. When we ran it,
`bridge vlan show dev eth3` on sw2 showed `1 Egress Untagged` with no `PVID` anywhere on the port.
A port without a PVID doesn't accept untagged frames at all (the kernel documentation says the same
of a bridge whose default PVID is 0), so sw2 now drops what sw1 sends untagged in VLAN 1. The
tagged departments don't notice. Task 1 sets a PVID on both ends.

### An unused native VLAN

The safe design sends **no user traffic untagged on a trunk at all**: make the native VLAN one that no
port uses, and take VLAN 1 off the trunk. Then a mismatch has nothing to misfile.

**Task 1.** On both switches, make VLAN 99 (which no port uses) the trunk's native VLAN, and remove
VLAN 1 from the trunk.

```bash on:sw1
bridge vlan add dev eth3 vid 99 pvid untagged
bridge vlan del dev eth3 vid 1
bridge vlan show dev eth3
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     switchport trunk native vlan 99
     switchport trunk allowed vlan 10,20,99
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html
junos:
  cmd: |
    set vlans unused vlan-id 99
    set interfaces ge-0/0/3 native-vlan-id 99
    set interfaces ge-0/0/3 unit 0 family ethernet-switching vlan members [ sales engineering unused ]
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/topic-map/bridging-and-vlans.html#id-configuring-the-native-vlan-identifier
eos:
  cmd: |
    interface Ethernet3
     switchport trunk native vlan 99
     switchport trunk allowed vlan 10,20,99
  doc: https://www.arista.com/en/um-eos/eos-virtual-lans-vlans
```

```bash on:sw2
bridge vlan add dev eth3 vid 99 pvid untagged
bridge vlan del dev eth3 vid 1
bridge vlan show dev eth3
```

Run both ping tests again.

### What happened

Both pings still work: all user traffic crosses the trunk tagged. We captured the Engineering
ping's ARP exchange on `sw1:eth3` after Task 1: both the request and the reply are now
`ethertype 802.1Q (0x8100), length 46: vlan 20`, and sw1's MAC table lists pc4 in VLAN 20
(`02:00:00:00:00:14 dev eth3 vlan 20`).

The VLAN 1 entries learned during the mismatch were gone
as soon as VLAN 1 was removed from the port. sw1's trunk port now reads:

```text
port              vlan-id
eth3              10
                  20
                  99 PVID Egress Untagged
```

Only one VLAN can be a port's PVID. So adding 99 as PVID took that role from VLAN 1, and removing
VLAN 1 took it off the trunk. If one end were still on VLAN 1 by mistake, nothing would break now.

Step through the safe design: user traffic always tagged, and a native VLAN with nothing in it.

```show
title: Native VLAN 99, with no user traffic untagged
text: Simulated. Both trunk ends have PVID 99 and no VLAN 1; VLANs 10 and 20 are tagged.
start:
  ports:
    sw1:eth3: {text: "native 99", tone: ok}
    sw2:eth3: {text: "native 99", tone: ok}
simulate:
  - caption: pc2 pings pc4. The frame crosses the trunk tagged ID 20, as in the last lab, so the native VLAN plays no part at all.
    send: [{path: [pc2, sw1, sw2, pc4], label: "tag ID 20 on trunk", color: "#e8590c"}]
  - caption: Suppose sw2's end had been left on native VLAN 1 by mistake. VLAN 1 is gone from sw1's trunk port, and no user VLAN is untagged, so no user frame crosses untagged to be misfiled.
    ports: {sw2:eth3: {text: "native 1 (wrong)", tone: warn}}
  - caption: Even an untagged frame that does arrive at sw1 lands in VLAN 99, which has no other ports. It has nowhere to go, so a mistake costs nothing.
    send: [{from: sw2, to: sw1, label: "stray, no tag", color: "#c92a2a", drop: "VLAN 99: no ports"}]
```

```quiz
question: "sw2's trunk end has native VLAN 20 and sw1's has native VLAN 1. pc4 (VLAN 20) answers pc2 with an ARP reply. In which VLAN does sw1 learn pc4?"
choices:
  - text: "VLAN 1, because the frame arrives untagged and sw1's native VLAN is 1"
    correct: true
    why: "sw2 sent VLAN 20 untagged because it's sw2's native VLAN. An untagged frame says nothing about its VLAN, so sw1 assumes its own native VLAN."
  - text: "VLAN 20, because pc4 is in VLAN 20"
    why: "sw1 can't know that: the frame has no tag. Each end of a trunk assumes untagged frames are in its own native VLAN."
  - text: "Neither; sw1 drops untagged frames on a trunk"
    why: "A trunk port accepts untagged frames into its PVID, the native VLAN. That's exactly why the mismatch leaks instead of failing loudly."
```

```quiz
question: "Why is a native VLAN that no port uses, such as VLAN 99, safer than the default VLAN 1?"
choices:
  - text: "No user traffic is ever sent untagged, so a mismatch or a stray untagged frame has nowhere to land"
    correct: true
    why: "With VLANs 10 and 20 tagged and VLAN 99 empty, every user frame carries its VLAN on the trunk. An untagged frame lands in VLAN 99 and reaches nobody."
  - text: "VLAN 99 frames are checked for errors and VLAN 1 frames aren't"
    why: "Every VLAN is handled the same way. The safety comes from VLAN 99 having no ports, not from any special treatment."
  - text: "It makes the two ends negotiate their native VLAN"
    why: "You still have to configure both ends; the empty VLAN just makes a mistake harmless."
```

<details class="deeper"><summary>Going deeper: how real networks notice a mismatch</summary>

On the Linux bridges in this lab a native VLAN mismatch is completely silent: no log line, no
counter, no state change. Real networks add a cross-check, because the mistake is so easy to make.

- **LLDP.** The Link Layer Discovery Protocol (LLDP) has an optional IEEE 802.1 extension that
  carries the sender's **Port VLAN ID** (Type-Length-Value (TLV) type 127, subtype 1). A switch
  can compare it with its own. LLDP gets its own lab later in this module.
- **CDP.** Cisco Discovery Protocol (CDP) carries the native VLAN too, in a Native VLAN TLV
  ([Cisco white paper](https://www.cisco.com/en/US/technologies/tk652/tk701/technologies_white_paper0900aecd804cd46d.html)).
- **Per-VLAN spanning tree.** Cisco's per-VLAN spanning tree (PVST+) puts the VLAN a message came
  from inside the message. A trunk port that receives a message in a different VLAN
  from the one it names blocks that VLAN as "PVID inconsistent",
  turning a silent leak into a visible outage ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24063-pvid-inconsistency-24063.html)).

**Tagging the native VLAN too.** Cisco Catalyst switches can tag native VLAN packets going out of all 802.1Q trunk ports (on
Cisco IOS (Internetwork Operating System), `vlan dot1q tag native`; off by default)
([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/command_reference/b_1717_9500_cr/vlan_commands.html)). Cisco says tagging removes any
possibility that a double 802.1Q-tagged packet can hop VLANs ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)).

What breaks:
anything that sends untagged frames onto the trunk on purpose.

**Control traffic.** Standard spanning tree (one tree for all VLANs), the Link Aggregation Control
Protocol (LACP) and LLDP frames go to link-local group addresses, which the Linux bridge does not forward by
default ([net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c)). They belong to the
link, not to a VLAN.

</details>

## Summary

- The native VLAN is the one VLAN a trunk may carry without a tag. On a Linux bridge it is the port's PVID, sent untagged.
- An untagged frame says nothing about its VLAN, so each end of the trunk puts it into its own native VLAN. The two ends must agree.
- You made them disagree, and Engineering's replies were filed in VLAN 1 on the other switch: a leak between VLANs with no error message.
- Double tagging abuses a native VLAN that has user ports: the first switch strips the outer tag, and the inner tag carries the frame into another VLAN.
- You moved both ends to VLAN 99, which no port uses, and took VLAN 1 off the trunk.
- With all user traffic tagged and nothing in the native VLAN, a mismatch has nothing to misfile.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Native VLAN | the VLAN that crosses a trunk without a tag | The untagged VLAN on a trunk |
| Port VLAN ID (PVID) | the VLAN a port gives to untagged frames that arrive | Concepts for this lab |
| Egress Untagged | frames of this VLAN leave the port without a tag | Concepts for this lab |
| Native VLAN mismatch | two ends of a trunk with different native VLANs | What if the two ends disagree? |
| Double tagging | an attack that puts two 802.1Q tags on one frame to reach another VLAN | Concepts for this lab |
| Unused native VLAN | a native VLAN that no port uses, so stray untagged frames reach nobody | An unused native VLAN |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-vlans-native
```

## Security lens

- The native VLAN enables VLAN hopping: a machine in the trunk's native VLAN sends a frame with *two*
  tags. The first switch strips the outer one and forwards the inner one across the trunk, into the
  target VLAN.
- Notice it: a capture filter `vlan and vlan` matches frames with two tags; you would expect none
  unless you run double tagging (QinQ) on purpose.
- Stop it: an unused native VLAN with no ports in it, as in Task 1.

## Further consideration

1. Double tagging only works one way, since replies can't come back ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)). What could an attacker still do
   with one-way traffic into another VLAN?
2. Some teams tag the native VLAN too, so nothing crosses a trunk untagged. What breaks, and what
   would you check before turning that on across a campus?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): the current edition (active, published December 2022)
- [IEEE 802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf): the standard speaks of PVID and untagged VLAN sets, not "native VLAN" (Introduction; Concepts)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `pvid` and `untagged`
- [Wireshark: VLAN](https://wiki.wireshark.org/VLAN): reading 802.1Q tags in a capture; tag layout (TPID 0x8100, 3-bit priority, CFI/DEI, 12-bit ID)
- [Linux kernel: Ethernet Bridging, Bridge netlink attributes](https://docs.kernel.org/networking/bridge.html): `IFLA_BR_VLAN_DEFAULT_PVID` ("applied to untagged and priority-tagged incoming packets"; 0 means ports "will not accept VLAN-untagged traffic")
- Live output from this lab (Dec 2026): ARP frames with hex captured on `sw1:eth3` during the mismatch and after Task 1, `bridge vlan show` and `bridge fdb show` on both switches
- [lldpd `src/daemon/lldp-tlv.h`](https://github.com/lldpd/lldpd/blob/master/src/daemon/lldp-tlv.h): IEEE 802.1 organization TLV, subtype 1 Port VLAN ID (Going deeper: noticing a mismatch)
- [Cisco: Spanning Tree PVID- and Type-Inconsistencies](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24063-pvid-inconsistency-24063.html): PVST+ PVID TLV and the PVID-inconsistent state (Going deeper: noticing a mismatch)
- [Cisco Campus Network for High Availability Design Guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html): VLAN 1 is the default native VLAN; the double-tagging attack, one-way only; assign an unused native VLAN or tag it (Introduction; Concepts; Going deeper)
- [Cisco Catalyst 9500 command reference, VLAN commands](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/command_reference/b_1717_9500_cr/vlan_commands.html): the global command `vlan dot1q tag native`, which tags native VLAN packets on all 802.1Q trunk ports, disabled by default (Going deeper: tagging the native VLAN)
- [Cisco white paper, LLDP-MED and Cisco Discovery Protocol](https://www.cisco.com/en/US/technologies/tk652/tk701/technologies_white_paper0900aecd804cd46d.html): CDP's Native VLAN TLV (Going deeper: noticing a mismatch)
- [Linux net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c): link-local group-address frames are not forwarded by default (Going deeper: control traffic)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): minimum Ethernet payload of 46 bytes (The tag)
