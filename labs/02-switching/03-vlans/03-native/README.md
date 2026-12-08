# The native VLAN

## Scenario

Sales and Engineering now cross the trunk tagged, and both work. But the trunk still carries one
VLAN (virtual LAN, a separate local area network) without a tag, VLAN 1, on both ends. In this lab you see what happens when the two ends disagree
about that VLAN, and make the disagreement harmless. Every PC keeps its Internet Protocol (IP) address.

| Node | Department | VLAN | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc3` | Sales | 10 | `192.168.10.11`, `.13` | sw1 eth1, sw2 eth1 |
| `pc2`, `pc4` | Engineering | 20 | `192.168.20.12`, `.14` | sw1 eth2, sw2 eth2 |

## Concepts for this lab

In `switching-vlans-access` and `switching-vlans-trunks`, you built access ports and an 802.1Q
trunk carrying tagged frames for VLANs 10 and 20 (see `switching-reading-ethernet-vlans` for the
full background). This lab examines the one exception on an 802.1Q trunk: the **untagged** VLAN.

**What the native VLAN is.** An 802.1Q trunk can designate **one** VLAN to cross the cable without
a 4-byte tag: the **native VLAN** (in Institute of Electrical and Electronics Engineers (IEEE)
802.1Q terms, the trunk port's **Port VLAN ID (PVID)** combined with **Egress Untagged**). It
exists for backward compatibility with older devices (such as hubs or legacy management tools)
that transmit untagged frames. By default on almost every switch, **VLAN 1** is the native VLAN.

**Why both ends must agree.** Because an untagged frame carries no VLAN Identifier (VID) on the
wire, the receiving switch has no way to know which VLAN the sender meant — it blindly assigns
every incoming untagged frame to its *own* local PVID. If `sw2` treats VLAN 20 as native (sending
Engineering frames untagged) while `sw1` treats VLAN 1 as native, `sw1` files Engineering's
Address Resolution Protocol (ARP) broadcasts and Media Access Control (MAC) addresses into VLAN 1.
Traffic silently leaks across broadcast domains, and pings fail because replies go to the wrong
VLAN.

**VLAN hopping via double tagging.** Leaving a user VLAN (especially default VLAN 1) as the native
VLAN on a trunk also creates a classic Layer 2 attack. An attacker sitting on an access port in
the native VLAN crafts a frame with **two** 802.1Q tags: an outer tag matching the native VLAN and
an inner tag naming a target VLAN (for example VLAN 20). The first switch sees the outer tag
matches the trunk's native VLAN, strips it on egress, and transmits the remaining single-tagged
frame across the trunk. The receiving switch reads the inner tag (`VID = 20`) and delivers the
frame straight into VLAN 20.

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

**The hardening rule: a dedicated, unused native VLAN.** Both native-VLAN leaks and double-tagging
vanish if **no user port belongs to the native VLAN**. Assigning an unused VLAN ID (such as VLAN
99) as the trunk's PVID on both ends — and removing VLAN 1 from the trunk — guarantees that every
real user VLAN crosses the trunk tagged.

## Before you start

- `switching-vlans-trunks`: trunks and the 802.1Q tag.

## The untagged VLAN on a trunk

A trunk can carry one VLAN *without* tags: the **native VLAN**. Any untagged frame that arrives on a
trunk goes into it, so devices that don't understand tags still work. In Linux the native VLAN is the
trunk's port VLAN ID (PVID): sw1's eth3 shows `1 PVID Egress Untagged`. VLAN 1 is native on almost every switch out
of the box.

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
run it again, and look at sw1's Media Access Control (MAC) table.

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

sw2 sends VLAN 20 untagged, because that's its native VLAN. sw1 files the untagged frame in *its*
native VLAN, 1: its MAC table shows pc4 in **VLAN 1**, and the reply never reaches pc2, so pc2 asks
again and the ping never starts. Engineering
traffic has landed in the wrong local area network (LAN), a leak between VLANs that nobody configured.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/multicast-l2/topics/topic-map/bridging-and-vlans.html#id-configuring-the-native-vlan-identifier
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

Both pings still work: all user traffic crosses the trunk tagged. Only one VLAN can be a port's PVID,
so adding 99 as PVID took that role from VLAN 1, and removing VLAN 1 took it off the trunk. If one
end were still on VLAN 1 by mistake, nothing would break now.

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
    why: "802.1Q has no negotiation of the native VLAN. You still have to configure both ends; the empty VLAN just makes a mistake harmless."
```

<details class="deeper"><summary>Going deeper: how real networks notice a mismatch</summary>

On the Linux bridges in this lab a native VLAN mismatch is completely silent: no log line, no
counter, no state change. Real networks add a cross-check, because the mistake is so easy to make.

- **LLDP.** The Link Layer Discovery Protocol (LLDP) has an optional IEEE 802.1 extension that
  carries the sender's **Port VLAN ID** (Type-Length-Value (TLV) type 127, subtype 1). A switch that receives a PVID
  different from its own can log a warning. LLDP gets its own lab later in this module.
- **CDP.** Cisco Discovery Protocol (CDP) carries the native VLAN too, and Cisco switches log a
  "native VLAN mismatch" message for every mismatched neighbour.
- **Per-VLAN spanning tree.** Cisco's per-VLAN spanning tree (PVST+) puts the VLAN a message came
  from inside the message (a PVID TLV). A trunk port that receives a message in a different VLAN
  from the one it names knows the ends disagree and blocks that VLAN as "PVID inconsistent",
  turning a silent leak into a visible outage.

**Tagging the native VLAN too.** Many vendors can tag every VLAN on a trunk, native included (on
Cisco IOS, `vlan dot1q tag native`), and drop untagged data frames that arrive. That kills double tagging outright, because the first switch
never strips a tag. What breaks: anything that sends untagged frames onto the trunk on purpose, such
as a server's management port or an IP phone's PC passthrough expecting an untagged data VLAN.

**Control traffic.** Standard spanning tree (one tree for all VLANs), the Link Aggregation Control
Protocol (LACP) and LLDP frames are sent untagged, whatever the native VLAN is. They belong to the link, not to a VLAN, so removing VLAN 1 from a trunk does not
stop them, and they keep working in Task 1.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-vlans-native
```

## Security lens

- The native VLAN enables VLAN hopping: a machine in the trunk's native VLAN sends a frame with *two*
  tags. The first switch strips the outer one and forwards the inner one across the trunk, into the
  target VLAN.
- Notice it: a capture filter `vlan and vlan` matches frames with two tags; on a campus there should
  be none.
- Stop it: an unused native VLAN with no ports in it, as in Task 1.

## Further consideration

1. Double tagging only works one way, since replies can't come back. What could an attacker still do
   with one-way traffic into another VLAN?
2. Some teams tag the native VLAN too, so nothing crosses a trunk untagged. What breaks, and what
   would you check before turning that on across a campus?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): PVID and untagged frames on a
  VLAN-aware bridge
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `pvid` and `untagged`
- [Wireshark: VLAN](https://wiki.wireshark.org/VLAN): reading 802.1Q tags in a capture
- [lldpd `src/daemon/lldp-tlv.h`](https://github.com/lldpd/lldpd/blob/master/src/daemon/lldp-tlv.h): IEEE 802.1 organisation TLV, subtype 1 Port VLAN ID (Going deeper: noticing a mismatch)
- [Cisco: Spanning Tree PVID- and Type-Inconsistencies](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24063-pvid-inconsistency-24063.html): PVST+ PVID TLV and the PVID-inconsistent state (Going deeper: noticing a mismatch)
- [VLAN hopping](https://en.wikipedia.org/wiki/VLAN_hopping): `vlan dot1q tag native` against double tagging (Going deeper: noticing a mismatch)
