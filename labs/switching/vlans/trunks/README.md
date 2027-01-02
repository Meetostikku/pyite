# Many VLANs on one cable: 802.1Q trunks

## Introduction

**The problem.** Two switches each have Sales and Engineering ports, in two virtual LANs (VLANs).
One cable per VLAN between them would work for two VLANs, but not for fifty.

**Why trunks need a tag.** On an access port, the switch knows a frame's VLAN from the port it
arrived on. But one link between `sw1` and `sw2` carries both Sales (VLAN 10) and Engineering
(VLAN 20). The port alone can't tell the two departments apart. A **trunk** solves this by
inserting a 4-byte **802.1Q tag** into the Ethernet header, right after the source Media Access
Control (MAC) address (Institute of Electrical and Electronics Engineers (IEEE) 802.1Q; layout in [Wireshark's VLAN page](https://wiki.wireshark.org/VLAN)).

**Where it came from.** `switching-vlans-access` told where VLANs came from: W. David Sincoskie's
work at Bellcore in the 1980s, and the first 802.1Q standard, published in 1999. The tag changed
Ethernet itself too: IEEE 802.3ac-1998 added VLAN tagging to the Ethernet standard, 802.3, in 1998, and the largest standard frame grew from 1,518 to 1,522 bytes
([IEEE 802.3ac-1998](https://standards.ieee.org/standard/802_3ac-1998.html);
[802.3as overview](https://www.ieee802.org/3/as/public/0607/802.3as_overview.pdf)).

**Where this lab fits.** This is the second of three VLAN labs. `switching-vlans-access` put each
host's port in one VLAN; here you make the cable between the switches carry both, tagged.
`switching-vlans-native` then looks at the one VLAN a trunk may carry without a tag.

## Before you start

- `switching-vlans-access`: virtual LANs (VLANs), access ports, and the Port VLAN ID that a port gives to
  untagged frames.

## Scenario

Both switches now have Sales and Engineering ports. But the cable between them only carries the
default VLAN, VLAN 1. (A VLAN is a separate local area network (LAN) made in
software.) So nobody in room A can reach room B. One cable per VLAN would work for two VLANs, but
not for fifty. In this lab you make that cable carry both. Each department keeps its own Internet
Protocol (IP) subnet.

| Node | Department | VLAN | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc3` | Sales | 10 | `192.168.10.11`, `.13` | sw1 eth1, sw2 eth1 |
| `pc2`, `pc4` | Engineering | 20 | `192.168.20.12`, `.14` | sw1 eth2, sw2 eth2 |

## Concepts for this lab

In `switching-vlans-access` you saw access ports keep broadcast domains apart on one switch. Each
port puts untagged frames into its Port VLAN ID (PVID). This lab stretches VLANs across *several*
switches over a single cable, with **802.1Q trunking**. For the complete walkthrough, see
`switching-reading-ethernet-vlans`.

**The four fields inside an 802.1Q tag.** Every tagged frame on the wire carries:

| Field | Bits | Value in this lab | Purpose |
|---|---|---|---|
| **TPID** (Tag Protocol Identifier) | 16 | `0x8100` | Signals that the next 2 bytes are an 802.1Q tag; the original EtherType (e.g. `0x0800` for IPv4) moves 4 bytes to the right |
| **PCP** (Priority Code Point) | 3 | `0` (range `0`–`7`) | Layer 2 class-of-service priority for Quality of Service (QoS) queueing |
| **DEI** (Drop Eligible Indicator) | 1 | `0` | Marks frames that may be dropped first during congestion (formerly Canonical Format Indicator (CFI)) |
| **VID** (VLAN Identifier) | 12 | `10` or `20` | Identifies the VLAN (`1`–`4094`; `0` is priority-tagged only, `4095` is reserved; [IEEE presentation](https://www.ieee802.org/1/files/public/docs2009/ba-cgunther-vlan-tagging-0309.pdf)) |

```figure
type: header
title: 802.1Q tag, carrying Engineering (VLAN 20)
note: "Layout from IEEE 802.1Q."
fields:
  - {name: Tag Protocol Identifier, short: TPID, bits: 16, value: "0x8100", about: "Signals that the next 2 bytes are an 802.1Q tag, not the EtherType"}
  - {name: Priority Code Point, short: PCP, bits: 3, value: 0, about: "Layer 2 class-of-service priority (0–7)"}
  - {name: Drop Eligible Indicator, short: DEI, bits: 1, value: 0, about: "Marks frames eligible to be dropped first under congestion"}
  - {name: VLAN Identifier, short: VID, bits: 12, value: 20, highlight: true, about: "Identifies the VLAN (1–4094)"}
```

PCP, DEI and VID together form the 16-bit **Tag Control Information (TCI)**. The tag adds 4 bytes,
so the largest standard Ethernet frame grows from 1,518 bytes to **1,522 bytes** ([IEEE 802.3as overview](https://www.ieee802.org/3/as/public/0607/802.3as_overview.pdf)). (1,518 is a
14-byte header, a 1,500-byte payload and a 4-byte Frame Check Sequence (FCS).)

**Tagging on the way out, removing on the way in.** Follow one frame from pc2 to pc4:

1. pc2 sends an untagged frame to `sw1` `eth2`, whose PVID is 20.
2. `sw1` forwards it out of the trunk `eth3` and **pushes** a tag with `VID = 20`.
3. `sw2` receives the tagged frame on `eth3`. It checks that VLAN 20 is allowed on `eth3`, and drops
   the frame if not.
4. `sw2` looks up the destination in VLAN 20's MAC table.
5. `sw2` **strips** the tag as the frame leaves the access port `eth2` for pc4.

**Independent VLAN Learning (IVL).** Each VLAN keeps its own forwarding database (FDB)
([802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf)). So every
entry in the Linux bridge is keyed by `(VLAN, MAC)`. The same MAC address can appear in two
different VLANs on different ports without clashing.

## Trunks and tags

Frames crossing a shared cable carry a small label saying which VLAN they belong to. A link that
carries several VLANs this way is a **trunk**, and the label is a **tag**. IEEE defines the tag in
802.1Q. It's 4 bytes, inserted into the Ethernet frame right after the source MAC address.

**Predict.** Once the trunk is up, where will you find a tag: on the sw1–sw2 cable, on pc2's cable,
or both? Then compare with the figure:

```figure
type: stack
title: pc2's echo request to pc4, cable by cable (sizes from this lab's captures, FCS not counted)
layers:
  - {name: Ethernet, bytes: 14, about: "Destination MAC, source MAC, EtherType"}
  - {name: 802.1Q tag, bytes: 4, highlight: true}
  - {name: IPv4 + ICMP, bytes: 84}
hops:
  - {at: "pc2 → sw1", values: {Ethernet: "98 B frame", IPv4 + ICMP: "192.168.20.12 → .14"}, drop: [802.1Q tag]}
  - {at: "sw1 → sw2", values: {Ethernet: "102 B frame", 802.1Q tag: "VID 20", IPv4 + ICMP: "192.168.20.12 → .14"}}
  - {at: "sw2 → pc4", values: {Ethernet: "98 B frame", IPv4 + ICMP: "192.168.20.12 → .14"}, drop: [802.1Q tag]}
```

The VID is 12 bits, so a network can have up to 4094 VLANs (0 and 4095 are reserved). The PCP bits
are for quality of service, and the DEI bit marks a frame that may be dropped first.

The switch adds the tag as a frame leaves through a trunk and removes it as the frame leaves through
an access port, so the PCs never see one. In Linux, a VLAN listed on a port *without* "Egress
Untagged" is carried tagged: sw1's eth3 lists VLANs 10 and 20 with no flags.

```show
title: Each department's broadcasts stay in its own VLAN
text: Once the trunk carries both VLANs, a Sales broadcast reaches only Sales, and an Engineering one only Engineering.
simulate:
  - caption: "pc1, in Sales (VLAN 10), sends a broadcast into sw1. sw1 floods it only to ports in VLAN 10. That includes the trunk, so the frame crosses to sw2 with an 802.1Q tag saying VLAN 10. pc2, in VLAN 20 on the same switch, gets nothing."
    send:
      - path: [pc1, sw1, sw2]
        label: "Sales broadcast · tag 10"
        color: "#1c7ed6"
        pdu: {proto: Ethernet broadcast, Destination MAC: ff:ff:ff:ff:ff:ff, 802.1Q VLAN: 10 (on the trunk only)}
        tag: [802.1Q VLAN]
  - caption: "sw2 reads the tag, removes it and floods the frame only to VLAN 10's access port. pc3 gets it untagged; pc4, in VLAN 20, does not."
    send:
      - {from: sw2, to: pc3, label: "Sales broadcast", color: "#1c7ed6"}
  - caption: "The same happens for Engineering. pc2's broadcast crosses the trunk tagged VLAN 20 and reaches only pc4. Two departments share both switches and the cable, but not their broadcasts."
    send:
      - path: [pc2, sw1, sw2, pc4]
        label: "Engineering broadcast"
        color: "#e8590c"
        pdu: {proto: Ethernet broadcast, Destination MAC: ff:ff:ff:ff:ff:ff, 802.1Q VLAN: 20 (on the trunk only)}
        tag: [802.1Q VLAN]
```

**Before Task 1.** sw1's eth3 already carries VLANs 10 and 20 tagged. sw2's eth3 is only in VLAN 1
(`bridge vlan show` on sw2: `eth3  1 PVID Egress Untagged`).

Run **pc2 pings pc4 (Engineering)** now and capture on both of sw2's ports. pc2 first needs pc4's MAC
address, so it broadcasts an Address Resolution Protocol (ARP) request. On sw2's eth3 the request
arrives, already tagged:

```text
02:00:00:00:00:12 > ff:ff:ff:ff:ff:ff, ethertype 802.1Q (0x8100), length 46: vlan 20, p 0, ethertype ARP (0x0806), Request who-has 192.168.20.14 tell 192.168.20.12, length 28
```

On sw2's eth2, towards pc4, nothing at all. sw2 receives the frame and discards it at once. This is
**ingress filtering**: a VLAN-aware bridge accepts a tagged frame only on a port that is a member of
the frame's VLAN. In the Linux bridge the check is `br_allowed_ingress()` (`net/bridge/br_vlan.c`).

It drops the frame when the port has no entry for VLAN 20. No error is sent back to anyone; pc2 just
never gets an ARP reply.

**Task 1.** Make sw2's eth3 a trunk that carries VLANs 10 and 20, tagged, to match sw1.

```bash on:sw2
bridge vlan add dev eth3 vid 10
bridge vlan add dev eth3 vid 20
bridge vlan show dev eth3
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     switchport mode trunk
     switchport trunk allowed vlan 10,20
    show interfaces trunk
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html
junos:
  cmd: |
    set interfaces ge-0/0/3 unit 0 family ethernet-switching interface-mode trunk vlan members [ sales engineering ]
    show ethernet-switching interface ge-0/0/3
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/topic-map/bridging-and-vlans.html#id-example-connecting-access-switches-with-els-support-to-a-distribution-switch-with-els-support
eos:
  cmd: |
    interface Ethernet3
     switchport mode trunk
     switchport trunk allowed vlan 10,20
    show interfaces trunk
  doc: https://www.arista.com/en/um-eos/eos-virtual-lans-vlans
```

Run both ping tests. Then open **Capture** on the sw1–sw2 link with the filter `icmp`, run **pc2
pings pc4 (Engineering)** and click a packet:

```text
802.1Q Virtual LAN, PRI: 0, DEI: 0, ID: 20
    .... 0000 0001 0100 = ID: 20
    Type: IPv4 (0x0800)
```

Those three lines are the tag, decoded:

| Wireshark shows | Field |
|---|---|
| `PRI: 0` | the 3-bit PCP (default priority) |
| `DEI: 0` | the 1-bit Drop Eligible Indicator |
| `ID: 20` (`0000 0001 0100` in binary, `0x014` in hex) | the 12-bit VID |
| `Type: IPv4 (0x0800)` | the original EtherType, after the 4-byte tag |

The same four bytes in the raw frame, from `tcpdump -xx` on sw2's eth3, sit right after the two
6-byte MAC addresses:

```text
0x0000:  0200 0000 0014 0200 0000 0012 8100 0014
0x0010:  0800 4500 ...
```

`8100` is the TPID. `0014` is the TCI: PCP `000`, DEI `0`, VID `0000 0001 0100` = 20. And `0800` is
the IPv4 EtherType, pushed back by the tag.

Capture the same ping on the pc2–sw1 link: no 802.1Q line at all.

Compare the frame lengths, too. A default `ping` packet is 84 bytes of IP: a 20-byte IP header, an
8-byte Internet Control Message Protocol (ICMP) header and 56 bytes of data. With the 14-byte
Ethernet header it is a 98-byte frame on pc2's cable, and 102 bytes on the trunk. The 4 extra bytes
are the tag. (Captures leave out the FCS.)

### What happened

Both pings work. sw1 tags pc2's frame with ID 20 as it leaves eth3. sw2 accepts it, because eth3 is
now in VLAN 20, and strips the tag as the frame leaves eth2 for pc4.

The MAC tables in the **Switch**
views now show a VLAN for every entry: each VLAN has its own table, so one MAC address could appear
in two VLANs on two different ports. On sw2, `bridge fdb show br br0` (the learned entries only)
reads like this after the Engineering ping:

```text
02:00:00:00:00:12 dev eth3 vlan 20 master br0
aa:c1:ab:02:06:c7 dev eth3 vlan 1 master br0
02:00:00:00:00:14 dev eth2 vlan 20 master br0
```

pc2 (`…:12`) was learned on the trunk in VLAN 20, and pc4 (`…:14`) on its access port in VLAN 20.
The VLAN 1 entry is sw1's own bridge address (br0 borrows eth3's MAC), heard untagged in VLAN 1 over
the trunk.

The lab gives the PCs locally administered MACs (`02:` first byte) so they are easy to
tell apart.

Step through pc2's ping to pc4 again, watching where the tag appears and disappears, and how sw2
files what it learns.

```show
title: The tag lives only on the trunk
text: Simulated. Both ends of the sw1–sw2 cable now carry VLANs 10 and 20 tagged.
start:
  ports:
    sw1:eth3: "10,20 tagged"
    sw2:eth3: "10,20 tagged"
    sw1:eth2: {text: "PVID 20", tone: warn}
    sw2:eth2: {text: "PVID 20", tone: warn}
tables:
  "sw2: MAC table":
    columns: [VLAN and MAC, port]
    rows: []
simulate:
  - caption: pc2 sends the echo request as an ordinary frame, with no tag; that's why your capture on pc2's cable had no 802.1Q line. sw1 puts it in VLAN 20 from eth2's PVID.
    send: [{from: pc2, to: sw1, label: "no tag", color: "#e8590c"}]
  - caption: The egress interface eth3 carries VLAN 20 tagged, so sw1 inserts the 4-byte tag, TPID 0x8100 and VID 20, after the source MAC. That is the line you read in the capture.
    send: [{from: sw1, to: sw2, label: "tag ID 20", color: "#e8590c"}]
  - caption: sw2's eth3 is now a member of VLAN 20, so the frame is allowed in. sw2 learns pc2's MAC in its VLAN 20 table, then removes the tag as the frame leaves eth2, an access port, for pc4.
    send: [{from: sw2, to: pc4, label: "no tag", color: "#e8590c"}]
    tables: {"sw2: MAC table": {set: [["20 · pc2", eth3]]}}
  - caption: pc4's reply makes the same trip the other way, tagged ID 20 only on the trunk. A Sales frame would cross the same cable tagged ID 10 and be looked up in a separate VLAN 10 table.
    send: [{path: [pc4, sw2, sw1, pc2], label: "reply", color: "#c2255c"}]
    tables: {"sw2: MAC table": {set: [["20 · pc4", eth2]]}}
```

```quiz
question: "pc2 pings pc4. On which cables does the echo request carry an 802.1Q tag?"
choices:
  - text: "Only on the sw1–sw2 trunk"
    correct: true
    why: "sw1 adds the tag as the frame leaves its trunk port and sw2 removes it as the frame leaves the access port. The PCs' own cables carry plain frames."
  - text: "On every cable, so each switch knows the VLAN"
    why: "On an access port the switch knows the VLAN from the port's PVID, so no tag is needed there, and PCs don't expect one."
  - text: "On pc2's cable and the trunk, because pc2 is in VLAN 20"
    why: "pc2 doesn't know it is in VLAN 20; it sends untagged. Your capture on the pc2–sw1 link showed no 802.1Q line."
```

```quiz
question: "Before Task 1, sw2's eth3 was only in VLAN 1. Why does adding VLANs 10 and 20 to it, with no PVID change, make both pings work?"
choices:
  - text: "A port must be a member of a VLAN to accept that VLAN's tagged frames, and sw1 was already sending them tagged"
    correct: true
    why: "sw1's eth3 already carried 10 and 20 tagged. Making sw2's eth3 a member of both lets the tagged frames in, and the tag tells sw2 which VLAN each belongs to."
  - text: "It makes VLAN 10 the native VLAN of the trunk"
    why: "The commands added VLANs 10 and 20 without `pvid` or `untagged`, so they are carried tagged. The native VLAN is still 1."
  - text: "It merges VLANs 10 and 20 into one LAN on the trunk"
    why: "The tag keeps them apart on the shared cable, and each VLAN still has its own MAC table. Sales and Engineering remain separate LANs."
```

<details class="deeper"><summary>Going deeper: access and trunk on other switches</summary>

Linux has no "access" or "trunk" mode: a port's role follows from its VLAN list. Cisco's
command lines, for example, say `access` and `trunk` ([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html)), but the switch ends up in the same state. The tag
also makes a frame 4 bytes longer, which is why 1522 bytes is the maximum for a tagged frame instead of 1518.

</details>

<details class="deeper"><summary>Going deeper: how trunks go wrong in production</summary>

Trunks fail in a handful of well-known ways, and each looks different from the switch.

- **Allowed-list mismatch.** One end carries VLAN 30, the other doesn't. Frames tagged 30 are
  dropped by ingress filtering at the far end, silently. You saw exactly this in the last lab: a
  VLAN that works on each switch but not across. Compare both ends' VLAN lists.
- **Maximum Transmission Unit (MTU) on the path.** A 1500-byte packet becomes a 1522-byte frame
  once tagged. IEEE 802.3 has allowed that size since 802.3ac, published in 1998 ([IEEE](https://standards.ieee.org/standard/802_3ac-1998.html)). But a device in the middle
  that only allows 1518 drops full-size tagged frames, while small pings pass. The symptom: ping
  works, file copies hang.
- **Trunk negotiation.** Cisco ports can negotiate trunking, so Cisco's design guide advises
  disabling trunking and negotiation on host ports (`switchport nonegotiate`, trunk mode set by hand)
  ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)). A PC left able to negotiate could end up with a trunk and
  reach many VLANs. bridge(8) lists no trunk negotiation for the Linux bridge.
- **VLAN sprawl.** Carrying every VLAN on every trunk means every broadcast in every VLAN reaches
  every switch. Cisco advises manually pruning all VLANs except those needed ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)). The Multiple VLAN Registration Protocol (MVRP) can restrict frames to a subset of
  each topology ([802.1Q clause 13 draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf)), or you list each trunk's VLANs by hand.

**Why a capture on Linux still shows the tag.** Linux network cards (and veth pairs) can hand the
tag to the kernel as metadata rather than leaving it in the bytes, so the packet data the bridge
works on has no tag in it. sw1's trunk port has both directions of this offload on
(`ethtool -k eth3`: `rx-vlan-offload: on`, `tx-vlan-offload: on`).

The capture library (libpcap) rebuilds
the tag from that metadata, as its handling of the VLAN tci field shows. That is why Wireshark still shows the 802.1Q line on the trunk.

</details>

## Summary

- A trunk carries many VLANs over one cable by adding a 4-byte 802.1Q tag to each frame, right after the source MAC address.
- The tag holds a 16-bit type (TPID), a 3-bit priority, a 1-bit drop flag and the 12-bit VLAN number.
- The sending switch adds the tag as the frame leaves the trunk port, and the receiving switch removes it as the frame leaves an access port. PCs never see it.
- A port accepts a tagged frame only if it is a member of that VLAN. Otherwise the frame is dropped without any message.
- You added VLANs 10 and 20 to the second switch's trunk port, and both departments reached across the cable.
- In your capture the tag was visible on the trunk and absent on the PC's cable, where the frame was 4 bytes shorter.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Trunk | a link that carries several VLANs, marking each frame with its VLAN | Trunks and tags |
| 802.1Q tag | the 4-byte label that says which VLAN a frame belongs to | Trunks and tags |
| Tag Protocol Identifier (TPID) | the first 16 bits, which signal that a tag follows | Concepts for this lab |
| Priority Code Point (PCP) | the 3-bit priority, for quality of service | Concepts for this lab |
| Drop Eligible Indicator (DEI) | the bit that marks a frame that may be dropped first | Concepts for this lab |
| VLAN Identifier (VID) | the 12 bits that name the VLAN, 1 to 4094 | Concepts for this lab |
| Ingress filtering | accepting a tagged frame only on a port that is a member of its VLAN | Trunks and tags |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-vlans-trunks
```

## Security lens

- A trunk accepts tagged frames for every VLAN it carries. If a PC's port is left as a trunk, the PC
  can send tagged frames straight into any of those VLANs.
- Notice it: `bridge vlan show` lists more than one VLAN on a port where a single machine is
  plugged in.
- Stop it: PC ports are access ports, and a trunk carries only the VLANs the far switch needs.

## Further consideration

1. A trunk can carry every VLAN everywhere, or only what each switch needs. What do you gain and lose
   each way as a campus grows to hundreds of VLANs?
2. 4094 VLANs is plenty for a building, not for a cloud provider with a hundred thousand customers.
   What would you put in place of a 12-bit ID? (The data center module answers this with Virtual Extensible LAN, VXLAN.)

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): the current edition (active, published December 2022) of the standard that defines the tag
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): tagged VLANs on a port
- [Linux net/bridge/br_vlan.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/bridge/br_vlan.c): `br_allowed_ingress()`, a tagged frame for a VLAN the port isn't in is dropped
- [IEEE 802.3ac-1998 catalog page](https://standards.ieee.org/standard/802_3ac-1998.html) and [802.3as overview](https://www.ieee802.org/3/as/public/0607/802.3as_overview.pdf): VLAN tagging added to 802.3 in 1998; 1518-byte and 1522-byte maximum frames (Introduction; Concepts; Going deeper: MTU)
- Live output from this lab: `bridge vlan show` and `bridge fdb show` on sw2, `tcpdump -e` and `-xx` on sw2's eth3 and eth2 before and after Task 1, `ethtool -k eth3` on sw1
- [Wireshark: VLAN](https://wiki.wireshark.org/VLAN): capturing and reading 802.1Q tags
- [Cisco Campus Network for High Availability Design Guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html): disable trunking and negotiation on host ports with switchport nonegotiate; manually prune VLANs (Going deeper: trunks in production)
- [IEEE 802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf): independent VLAN learning (Concepts)
- [IEEE presentation on VLAN tagging (Gunther, 2009)](https://www.ieee802.org/1/files/public/docs2009/ba-cgunther-vlan-tagging-0309.pdf): VID 1 to 4094, 4095 reserved (Concepts)
- [Cisco Catalyst 9000 VLAN trunk guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan-trunks.html): trunk and access command lines (Going deeper: other switches)
- [IEEE 802.1Q clause 13 text](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): MVRP filtering of frames to a subset of the topology (Going deeper: trunks in production)
- [libpcap `pcap-linux.c`](https://github.com/the-tcpdump-group/libpcap/blob/master/pcap-linux.c): rebuilding the VLAN tag from `PACKET_AUXDATA` metadata (Going deeper: trunks in production)
