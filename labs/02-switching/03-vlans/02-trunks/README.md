# Many VLANs on one cable: 802.1Q trunks

## Scenario

Both switches now have Sales and Engineering ports, but the cable between them only carries the
default VLAN 1 (a virtual LAN: a separate local area network in software), so nobody in room A can reach room B. One cable per VLAN would work for two VLANs; not
for fifty. In this lab you make that cable carry both. Each department keeps its
own Internet Protocol (IP) subnet.

| Node | Department | VLAN | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc3` | Sales | 10 | `192.168.10.11`, `.13` | sw1 eth1, sw2 eth1 |
| `pc2`, `pc4` | Engineering | 20 | `192.168.20.12`, `.14` | sw1 eth2, sw2 eth2 |

## Concepts for this lab

In `switching-vlans-access`, you saw how access ports isolate broadcast domains on one switch by
classifying untagged frames with a Port VLAN ID (PVID) (see `switching-reading-ethernet-vlans` for
the complete walkthrough). This lab extends VLANs across *multiple* switches over a single cable
using **802.1Q trunking**.

**Why trunks need an explicit tag.** On an access port, the switch knows a frame's VLAN from the
physical port it arrived on. On a link carrying both Sales (VLAN 10) and Engineering (VLAN 20)
between `sw1` and `sw2`, the physical port alone cannot tell the two departments apart. A **trunk**
solves this by inserting a 4-byte **802.1Q tag** into the Ethernet header immediately after the
source Media Access Control (MAC) address (Institute of Electrical and Electronics Engineers
(IEEE) 802.1Q-2022 §9.6).

**The four fields inside an 802.1Q tag.** Every tagged frame on the wire carries:

| Field | Bits | Value in this lab | Purpose |
|---|---|---|---|
| **TPID** (Tag Protocol Identifier) | 16 | `0x8100` | Signals that the next 2 bytes are an 802.1Q tag; the original EtherType (e.g. `0x0800` for IPv4) moves 4 bytes to the right |
| **PCP** (Priority Code Point) | 3 | `0` (range `0`–`7`) | Layer 2 class-of-service priority for Quality of Service (QoS) queueing |
| **DEI** (Drop Eligible Indicator) | 1 | `0` | Marks frames that may be dropped first during congestion (formerly Canonical Format Indicator (CFI)) |
| **VID** (VLAN Identifier) | 12 | `10` or `20` | Identifies the VLAN (`1`–`4094`; `0` is priority-tagged only, `4095` is reserved) |

```figure
type: header
title: 802.1Q tag (IEEE 802.1Q), carrying Engineering (VLAN 20)
fields:
  - {name: Tag Protocol Identifier, short: TPID, bits: 16, value: "0x8100", about: "Signals that the next 2 bytes are an 802.1Q tag, not the EtherType"}
  - {name: Priority Code Point, short: PCP, bits: 3, value: 0, about: "Layer 2 class-of-service priority (0–7)"}
  - {name: Drop Eligible Indicator, short: DEI, bits: 1, value: 0, about: "Marks frames eligible to be dropped first under congestion"}
  - {name: VLAN Identifier, short: VID, bits: 12, value: 20, highlight: true, about: "Identifies the VLAN (1–4094)"}
```

PCP, DEI and VID together form the 16-bit **Tag Control Information (TCI)**. Adding 4 bytes raises
the maximum standard Ethernet frame size from 1,518 bytes (14-byte header + 1,500-byte payload +
4-byte Frame Check Sequence (FCS)) to **1,522 bytes**.

**Tagging on egress, stripping on ingress.** End hosts never see 802.1Q tags. When `pc2` sends an
untagged frame to `sw1` `eth2` (PVID 20), `sw1` forwards it out trunk `eth3` and **pushes** a tag
with `VID = 20`. When `sw2` receives that tagged frame on `eth3`, it checks whether VLAN 20 is
allowed on `eth3` (dropping the frame if not), looks up the destination in VLAN 20's MAC table,
and **strips** the tag as the frame exits access port `eth2` to `pc4`.

**Independent VLAN Learning (IVL).** Because each VLAN keeps its own forwarding database (FDB),
every entry in a VLAN-aware switch is keyed by `(VLAN, MAC)`. The same MAC address can legally
appear in two different VLANs on different ports without colliding.

## Before you start

- `switching-vlans-access`: VLANs and access ports.

## Trunks and tags

Frames crossing a shared cable carry a small label saying which VLAN they belong to. A link that
carries several VLANs this way is a **trunk**, and the label is a **tag**. The tag is defined by the
Institute of Electrical and Electronics Engineers (IEEE) in 802.1Q (§9). It's 4 bytes, inserted into
the Ethernet frame right after the source Media Access Control (MAC) address:

```figure
type: header
title: 802.1Q tag fields (IEEE 802.1Q §9.6)
fields:
  - {name: Tag Protocol Identifier, short: TPID, bits: 16, value: "0x8100", about: "Marks the next 2 bytes as an 802.1Q tag"}
  - {name: Priority Code Point, short: PCP, bits: 3, about: "Layer 2 class-of-service priority (0–7)"}
  - {name: Drop Eligible Indicator, short: DEI, bits: 1, about: "Marks frames that may be dropped first under congestion"}
  - {name: VLAN Identifier, short: VID, bits: 12, highlight: true, about: "Identifies the VLAN (1–4094; 0 and 4095 reserved)"}
```

The VLAN ID is 12 bits, so a network can have up to 4094 VLANs (0 and 4095 are reserved). The
priority bits are for quality of service, and `D` marks a frame that may be dropped first.

The switch adds the tag as a frame leaves through a trunk and removes it as the frame leaves through
an access port, so the PCs never see one. In Linux, a VLAN listed on a port *without* "Egress
Untagged" is carried tagged: sw1's eth3 lists VLANs 10 and 20 with no flags.

```show
title: Each department's broadcasts stay in its own VLAN
text: Once the trunk carries both VLANs, a Sales broadcast reaches only Sales, and an Engineering one only Engineering.
simulate:
  - {path: [pc1, sw1, sw2, pc3], label: "Sales broadcast", color: "#1c7ed6"}
  - {path: [pc2, sw1, sw2, pc4], label: "Engineering broadcast", color: "#e8590c", at: 2.5}
```

**Predict.** Once the trunk is up, where will you find a tag: on the sw1–sw2 cable, on pc2's cable,
or both?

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
  doc: https://www.juniper.net/documentation/en_US/junos/topics/task/configuration/bridging-vlans-ex-series-cli-els.html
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

Read those three Wireshark lines: `PRI: 0` is the 3-bit PCP field (default priority); `DEI: 0` is
the 1-bit Drop Eligible Indicator; `ID: 20` (`0000 0001 0100` in binary, `0x014` in hex) is the
12-bit VID; and `Type: IPv4 (0x0800)` is the original EtherType that follows the 4-byte tag.

Capture the same ping on the pc2–sw1 link: no 802.1Q line at all.

### What happened

Both pings work. sw1 tags pc2's frame with ID 20 as it leaves eth3. sw2 accepts it, because eth3 is
now in VLAN 20, and strips the tag as the frame leaves eth2 for pc4. The MAC tables in the **Switch**
views now show a VLAN for every entry: each VLAN has its own table, so one MAC address could appear
in two VLANs on two different ports.

<details class="deeper"><summary>Going deeper: access and trunk on other switches</summary>

Linux has no "access" or "trunk" mode: a port's role follows from its VLAN list. Most vendors'
command lines say `access` and `trunk` instead, but the switch ends up in the same state. The tag
also makes a frame 4 bytes longer, which is why 1522 bytes is sometimes quoted as Ethernet's maximum
frame size instead of 1518.

</details>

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

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): §9 the tag format
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): tagged VLANs on a port
- [Wireshark: VLAN](https://wiki.wireshark.org/VLAN): capturing and reading 802.1Q tags
