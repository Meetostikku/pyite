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
02:00:00:00:00:14 → 02:00:00:00:00:12 ARP 42 Who has 192.168.20.12? Tell 192.168.20.14
```

There's no 802.1Q line on pc4's frames now:

```mermaid
sequenceDiagram
  participant pc4
  participant sw2
  participant sw1
  pc4->>sw2: ARP
  Note over sw2: VLAN 20
  sw2->>sw1: no tag (20 is native)
  Note over sw1: no tag = VLAN 1
  Note over sw1: pc2 is in VLAN 20
```

sw2 sends VLAN 20 untagged, because that's its native VLAN. sw1 files the untagged frame in *its*
native VLAN, 1: its MAC table shows pc4 in **VLAN 1**, and the reply never comes back. Engineering
traffic has landed in the wrong local area network (LAN), a leak between VLANs that nobody configured.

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

<details class="deeper"><summary>Going deeper: noticing a mismatch</summary>

A mismatched native VLAN is silent here. Many switches announce each port's native VLAN in Link
Layer Discovery Protocol (LLDP) messages, so the neighbour can warn about a mismatch. LLDP gets its
own lab later in this module.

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
