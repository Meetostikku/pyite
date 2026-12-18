# Ethernet forwarding, VLANs and inter-VLAN routing

An Ethernet switch moves frames between hosts on a local area network (LAN) without changing the
Internet Protocol (IP) packet inside. That sounds simple until a network has hundreds of hosts,
dozens of departments and multiple switches. This lesson explains the full mechanism behind the
first three lab series:

- how a switch builds and ages its forwarding table;
- how Institute of Electrical and Electronics Engineers (IEEE) 802.1Q virtual LANs (VLANs) slice one
  physical switch into many logical ones;
- how a router or an Integrated Routing and Bridging (IRB) interface connects those VLANs back
  together.

## Inside an Ethernet frame

Every frame arriving at a switch port is an Ethernet II frame. Before the switch looks at anything
else, it reads the first 14 bytes:

- a 6-byte destination Media Access Control (MAC) address;
- a 6-byte source MAC address;
- a 2-byte EtherType that names the payload inside, such as `0x0800` for IPv4, `0x0806` for the
  Address Resolution Protocol (ARP), or `0x86dd` for IPv6.

At the very end sits a 4-byte Frame Check Sequence (FCS). It is a checksum, a cyclic redundancy
check (CRC-32), that the switch verifies so corrupted frames are dropped before they pollute the
network.

```figure
type: header
title: Ethernet II frame
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, short: Dst MAC, bits: 48, about: "6-byte MAC address of the next-hop receiver (or ff:ff:ff:ff:ff:ff for broadcast)"}
  - {name: Source MAC, short: Src MAC, bits: 48, highlight: true, about: "6-byte MAC address of the sender; switches learn from this field"}
  - {name: EtherType, bits: 16, about: "Identifies the payload protocol (e.g. 0x0800 IPv4, 0x0806 ARP, 0x86dd IPv6)"}
  - {name: Payload, bytes: "46-1500", about: "Upper-layer packet (padded to 46 bytes minimum)"}
  - {name: Frame Check Sequence, short: FCS, bits: 32, about: "Cyclic redundancy check (CRC-32) used to detect corrupted frames"}
```

A MAC address is 48 bits written as six pairs of hexadecimal digits, such as `02:00:00:00:00:11`.
Two bits in its first byte carry special meaning:

- **Bit 0 (Individual/Group bit):** `0` means a **unicast** address (one network card); `1` means a
  **multicast** address (a group of receivers). When all 48 bits are `1` (`ff:ff:ff:ff:ff:ff`), the
  frame is a **broadcast**, meant for every host on the LAN.
- **Bit 1 (Universal/Local bit):** `0` means a globally unique address burned in by the hardware
  maker, whose first three bytes are the Organizationally Unique Identifier (OUI). `1` means a
  **locally administered** address assigned in software (such as `02:...` in virtual labs).

Here is what those fields decide when frames reach a switch and its hosts: the Frame Check Sequence
decides whether the switch keeps a frame at all, and the destination address decides which network
cards keep their copy.

```show
title: Which frames survive, and which cards keep them
text: Three hosts on one switch. Watch the Frame Check Sequence and the destination address at work.
simplifies: One switch and three frames, slowed down. Addresses are shortened to their last byte.
stage:
  nodes:
    pc1: {at: [60, 40], kind: host, label: "…:11"}
    pc2: {at: [60, 230], kind: host, label: "…:12"}
    sw1: {at: [280, 135], kind: switch}
    pc3: {at: [500, 135], kind: host, label: "…:13"}
  links: [pc1-sw1, pc2-sw1, sw1-pc3]
simulate:
  - caption: A frame arrives at sw1 with one bit flipped by electrical noise. sw1 recomputes the CRC-32 over the frame, it doesn't match the Frame Check Sequence at the end, and sw1 drops the frame before it can spread.
    send: [{from: pc1, to: sw1, label: "bad FCS", color: "#c92a2a", drop: "FCS mismatch"}]
  - caption: pc1 sends a unicast frame with destination MAC …:12, which sw1 doesn't know yet, so sw1 floods it. The first bit of …:12 is 0, an individual address, so only the card that owns it keeps the frame. pc3 throws its copy away.
    send:
      - {from: pc1, to: sw1, label: "dst …:12", color: "#e8590c"}
      - {from: sw1, to: pc2, label: "dst …:12", color: "#e8590c", at: 0.7}
      - {from: sw1, to: pc3, label: "dst …:12", color: "#e8590c", at: 0.7, drop: "not my MAC"}
  - caption: pc1 sends an ARP request with destination ff:ff:ff:ff:ff:ff. The group bit is 1 and every bit is 1, a broadcast, so sw1 floods it and every card keeps its copy and hands it to its ARP code.
    send:
      - {from: pc1, to: sw1, label: "dst ff:ff:…", color: "#1c7ed6"}
      - {from: sw1, to: pc2, label: broadcast, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: pc3, label: broadcast, color: "#1c7ed6", at: 0.7}
```

```quiz
question: "A frame's destination MAC is `03:00:5e:00:00:01`. Looking only at the first byte, `03`, what kind of address is it?"
choices:
  - text: "A group (multicast) address that is locally administered"
    correct: true
    why: "`03` is binary 00000011: bit 0 (the Individual/Group bit) is 1, so it's a group address, and bit 1 (Universal/Local) is 1, so it's locally administered."
  - text: "A unicast address burned in by the maker"
    why: "A unicast address has bit 0 of the first byte set to 0. `03` has it set to 1, so this is a group address."
  - text: "A broadcast address"
    why: "Broadcast is the one group address with all 48 bits set, `ff:ff:ff:ff:ff:ff`. This one only has the group bit set."
```

```quiz
question: "Why does a switch check the Frame Check Sequence before forwarding?"
choices:
  - text: "So a frame damaged on the wire is dropped at the first switch instead of being copied across the LAN"
    correct: true
    why: "The FCS is a CRC-32 over the whole frame. If the switch's own calculation doesn't match, some bits were flipped, and forwarding the frame would only waste links and confuse receivers."
  - text: "To learn the sender's MAC address from it"
    why: "The FCS is a checksum, not an address. The switch learns from the source MAC field at the front of the frame."
  - text: "To find which VLAN the frame belongs to"
    why: "The VLAN comes from the ingress port or the 802.1Q tag. The FCS only says whether the frame arrived intact."
```

## The forwarding database: learn, lookup, flood, age

Inside the switch sits a table that IEEE 802.1Q (§8.8) calls the **filtering database**. Engineers
also call it the **MAC address table** or **forwarding database (FDB)**. Each entry maps a VLAN and
a MAC address to a single egress port, plus an age timer and a type (dynamic or static).

When a valid frame enters on port P, the switch runs the same four-step loop in hardware for every
frame:

1. **Learn from the source.** The switch reads the frame's *source* MAC address. If it is unicast,
   the switch records `(VLAN, source MAC) -> port P` in the FDB and resets that entry's age timer to
   zero. If the MAC was already listed on a different port Q, the switch immediately overwrites the
   entry with port P — a **MAC move**.
2. **Look up the destination.** The switch searches the FDB for `(VLAN, destination MAC)`.
3. **Forward, filter, or flood.**
   - If the destination is a **known unicast** on port Q (where Q ≠ P), the switch sends the frame
     out of port Q only.
   - If the destination is on the *same* port P it arrived on (for example, two hosts behind a
     shared hub), the switch **filters** (drops) the frame so it doesn't echo back.
   - If the destination is **broadcast** (`ff:ff:ff:ff:ff:ff`), **unknown unicast** (not in the
     FDB), or unregistered **multicast**, the switch **floods**: it sends a copy out of every other
     active port in that VLAN except port P.
4. **Age idle entries.** A background timer deletes any dynamic entry that has not been refreshed
   by a *source* frame within the **ageing time** (default 300 seconds in IEEE 802.1Q §8.8.3).

```mermaid
flowchart TD
  A["Frame arrives on port P"] --> B["Learn: record (VLAN, src MAC) → P<br/>reset age timer"]
  B --> C{"Dest MAC type?"}
  C -- "Broadcast or<br/>unknown unicast" --> D["Flood out all other<br/>ports in this VLAN"]
  C -- "Known unicast<br/>on port Q" --> E{"Q == P?"}
  E -- yes --> F["Filter (drop)"]
  E -- no --> G["Forward out port Q only"]
```

<details class="deeper"><summary>Going deeper: where the FDB lives, in hardware and in Linux</summary>

A hardware switch can't search a list one entry at a time and keep up with its ports. Some
arithmetic shows why. A minimum-size frame is 64 bytes, plus 8 bytes of preamble and a 12-byte gap:
84 bytes, or 672 bits, on the wire. A 10 Gb/s port can deliver 10,000,000,000 / 672 ≈ 14.88
million of them a second. So a hardware switch keeps its FDB in dedicated memory on the switching
chip, built to answer a lookup in a fixed time however full the table is. Two consequences follow.

- **Capacity is fixed and published.** How many entries fit depends on the switch chip and model.
  Sometimes it also depends on how its shared table memory is split between MAC, route and
  access-list entries. The data sheet gives the figure. When the table is full, new addresses can't
  be learned and are flooded as unknown unicast. That is exactly what a MAC-flooding attack exploits.
- **Learning can lag forwarding.** Depending on the platform, new addresses are learned by the
  chip itself or installed by the switch's Central Processing Unit (CPU). Until an address is in the
  table, frames to that host are flooded.

The Linux bridge keeps its FDB in a kernel hash table keyed by (MAC, VLAN). Each entry records:

- the port;
- whether it is static (typed in, never ages) or dynamic (learned);
- when the bridge last *received* a frame from that MAC (this drives ageing);
- when the bridge last *used* the entry to forward.

The MAC labs show both timestamps and the static/dynamic flag. The same table also holds the
bridge's own addresses, marked as local. Frames for the bridge itself then go up to its IP stack
instead of out of a port.

</details>

### Worked example: two switches and a quiet host

Suppose `pc1` (`...:11`) on `sw1` port 1 sends its first ping to `pc3` (`...:13`) on `sw2` port 1,
with `sw1` and `sw2` joined on port 3. Both tables start empty.

1. `pc1` doesn't know `pc3`'s MAC, so it sends an ARP request (`src ...:11`, `dst ff:ff:ff:ff:ff:ff`).
2. `sw1` learns `...:11 -> port 1` and floods the broadcast out port 2 (`pc2`) and port 3 (`sw2`).
3. `sw2` receives the broadcast on port 3, learns `...:11 -> port 3`, and floods it to port 1
   (`pc3`) and port 2 (`pc4`). Notice that `sw2` files `pc1` under its uplink port: one switch port
   can hold thousands of MAC addresses behind it.
4. `pc3` replies with a unicast ARP reply (`src ...:13`, `dst ...:11`). `sw2` learns
   `...:13 -> port 1`, finds `...:11` on port 3, and forwards without flooding. `sw1` learns
   `...:13 -> port 3` and forwards straight to port 1.
5. `pc2` and `pc4` heard the broadcast but never sent a frame, so neither switch knows where they
   are. Receiving teaches a switch nothing; only transmitting does.

Step through the same worked example on two switches, with both tables filling in as the frames
pass.

```show
title: Two switches learn from one ARP exchange
text: pc1 pings pc3 for the first time. Both forwarding databases start empty.
simplifies: Only the ARP request and reply are shown, slowed down; the ping itself then follows known entries. Addresses are shortened to their last byte.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: "…:11"}
    pc2: {at: [40, 230], kind: host, label: "…:12"}
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    pc3: {at: [660, 40], kind: host, label: "…:13"}
    pc4: {at: [660, 230], kind: host, label: "…:14"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: port1}
    - {a: pc2, b: sw1, a_if: eth0, b_if: port2}
    - {a: sw1, b: sw2, a_if: port3, b_if: port3}
    - {a: pc3, b: sw2, a_if: eth0, b_if: port1}
    - {a: pc4, b: sw2, a_if: eth0, b_if: port2}
tables:
  "sw1: FDB":
    columns: [MAC, port]
    rows: []
  "sw2: FDB":
    columns: [MAC, port]
    rows: []
simulate:
  - caption: pc1 doesn't know pc3's MAC, so it broadcasts an ARP request, source …:11, destination ff:ff:ff:ff:ff:ff. sw1 learns …:11 behind port1.
    send: [{from: pc1, to: sw1, label: ARP request, color: "#1c7ed6"}]
    tables: {"sw1: FDB": {set: [["…:11", port1]]}}
  - caption: sw1 floods the broadcast out of port2 and port3. sw2 receives it on port3 and learns …:11 behind port3. To sw2, pc1 lives behind its uplink.
    send:
      - {from: sw1, to: pc2, label: broadcast, color: "#1c7ed6"}
      - {from: sw1, to: sw2, label: broadcast, color: "#1c7ed6"}
    tables: {"sw2: FDB": {set: [["…:11", port3]]}}
  - caption: sw2 floods it on, out of port1 and port2. pc3 sees its own IP address in the request; pc4 ignores it.
    send:
      - {from: sw2, to: pc3, label: broadcast, color: "#1c7ed6"}
      - {from: sw2, to: pc4, label: broadcast, color: "#1c7ed6"}
  - caption: pc3 answers with a unicast ARP reply, source …:13, destination …:11. sw2 learns …:13 behind port1, finds …:11 behind port3 and forwards it there alone.
    send: [{path: [pc3, sw2, sw1], label: ARP reply, color: "#c2255c"}]
    tables: {"sw2: FDB": {set: [["…:13", port1]]}}
  - caption: sw1 learns …:13 behind port3 and forwards the reply out of port1 alone. pc2 and pc4 only ever received, so neither switch knows where they are.
    send: [{from: sw1, to: pc1, label: ARP reply, color: "#c2255c"}]
    tables: {"sw1: FDB": {set: [["…:13", port3]]}}
```

### What goes wrong: unknown unicast flooding and ARP-vs-MAC mismatch

If a host only *receives* traffic (a syslog collector or passive sensor), switches never learn its
MAC address. Every unicast frame sent to it is flooded to every port in the VLAN, wasting
bandwidth and leaking the data to every other host's network card.

The same thing happens when a router's ARP cache (often 4 hours) outlives a switch's MAC ageing
timer (300 seconds). The switch forgets a quiet server, but the router still remembers its MAC. The
router keeps sending frames without a new ARP request, and the switch floods them for hours.
Operators fix silent receivers with a **static** FDB entry (which never ages out), or by keeping
ARP timers shorter than the MAC ageing time.

This card plays the ARP-versus-ageing problem: the router remembers a quiet server, the switch has
forgotten it.

```show
title: A quiet server, a forgetful switch and a router with a long memory
text: r1's ARP cache keeps srv's MAC for 4 hours; sw1 ages entries after 300 seconds.
simplifies: One switch, slowed down. The 300-second wait passes in a single step, and the static entry is the operator's fix.
stage:
  nodes:
    r1: {at: [60, 135], label: router}
    sw1: {at: [280, 135], kind: switch}
    srv: {at: [500, 40], kind: host, label: syslog collector}
    pc2: {at: [500, 230], kind: host}
  links: [r1-sw1, sw1-srv, sw1-pc2]
tables:
  "sw1: FDB":
    columns: [MAC, port, type]
    rows:
      - [srv, "toward srv", dynamic]
  "r1: ARP cache":
    columns: [IP address, MAC]
    rows:
      - [srv's IP, srv's MAC]
simulate:
  - caption: srv only receives syslog messages and never sends. After 300 seconds without a frame whose source is srv, sw1 ages the entry out. r1's ARP entry still has hours to run.
    tables: {"sw1: FDB": {del: [srv]}}
  - caption: r1 sends the next message straight to srv's MAC, with no new ARP request. sw1 has no entry for that MAC, so it floods the frame; pc2 receives a copy of every log message.
    send:
      - {from: r1, to: sw1, label: "dst srv MAC", color: "#e8590c"}
      - {from: sw1, to: srv, label: flooded, color: "#e8590c", at: 0.7}
      - {from: sw1, to: pc2, label: flooded, color: "#c92a2a", at: 0.7, drop: "not my MAC"}
  - caption: srv never replies, so sw1 never relearns it, and every message is flooded for hours. The operator adds a static FDB entry for srv, which never ages out.
    tables: {"sw1: FDB": {set: [[srv, "toward srv", static]]}}
  - caption: Now the lookup finds srv, and each message goes out of srv's port alone.
    send:
      - {from: r1, to: sw1, label: "dst srv MAC", color: "#e8590c"}
      - {from: sw1, to: srv, label: known, color: "#2b8a3e", at: 0.7}
```

```quiz
question: "A frame arrives on port 2 whose destination MAC is listed in the FDB behind port 2 as well. What does the switch do?"
choices:
  - text: "Filters it: the destination is on the same side as the sender, so the frame is dropped"
    correct: true
    why: "Both hosts are behind port 2 (for example on a hub), so the destination already heard the frame. Sending it back out of its ingress port would only echo it."
  - text: "Floods it out of every other port"
    why: "Flooding is for unknown destinations and broadcasts. This destination is known; it just happens to be behind the ingress port."
  - text: "Sends it back out of port 2"
    why: "A switch never forwards a frame out of the port it arrived on. That's exactly the case the filter step exists for."
```

```quiz
question: "pc4 has received hundreds of flooded frames but has never sent one. Where does sw2's FDB say pc4 is?"
choices:
  - text: "Nowhere: sw2 has no entry for pc4"
    correct: true
    why: "Learning reads only source addresses. Receiving frames teaches the switch nothing, so a host that never transmits is never in the FDB."
  - text: "Behind port2, because that's where sw2 delivered the floods"
    why: "Flooding sends copies out of every port precisely because the switch doesn't know where the destination is; it doesn't conclude anything from that."
  - text: "Behind every port in the VLAN"
    why: "An FDB entry maps one MAC to one port. An unknown MAC has no entry at all, which is why frames for it are flooded."
```

## Virtual LANs and the 802.1Q tag

Every port that receives a switch's floods belongs to the same **broadcast domain**. Putting an
entire company in one broadcast domain creates two problems: broadcast chatter (ARP, Dynamic Host
Configuration Protocol (DHCP)) hits every host, and any host can sniff flooded traffic or spoof
addresses across departments.

A **VLAN** partitions one physical switch into multiple independent broadcast domains. Internally,
the switch tags every frame with a 12-bit VLAN Identifier (VID) and maintains an independent FDB
per VLAN (Independent VLAN Learning, IEEE 802.1Q §8.8). A frame in VLAN 10 can only be
forwarded or flooded to other ports that belong to VLAN 10; broadcasts stop dead at the VLAN
boundary.

Ports come in two roles:

- **Access port:** connects to an end host (a PC, printer or server). It belongs to one VLAN. The
  host sends and receives ordinary untagged Ethernet frames and has no idea VLANs exist. On
  ingress, the switch classifies untagged frames into the port's **Port VLAN Identifier (PVID)**.
  On egress, the switch sends frames out untagged.
- **Trunk port:** connects two switches, or a switch to a router or hypervisor. It carries many
  VLANs over a single cable by inserting a 4-byte **802.1Q tag** into the Ethernet header right
  after the source MAC address.

Watch one switch keep two VLANs apart, with a separate FDB for each, and a trunk carry both.

```show
title: VLAN 10 and VLAN 20 share two switches but not their broadcasts
text: Sales (VLAN 10) and Engineering (VLAN 20) on sw1 and sw2, joined by an 802.1Q trunk.
simplifies: Two switches and one broadcast, slowed down. The trunk carries both VLANs; the native VLAN is left out here.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: "Sales"}
    pc2: {at: [40, 230], kind: host, label: "Engineering"}
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    pc3: {at: [660, 40], kind: host, label: "Sales"}
    pc4: {at: [660, 230], kind: host, label: "Engineering"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: port1}
    - {a: pc2, b: sw1, a_if: eth0, b_if: port2}
    - {a: sw1, b: sw2, a_if: port3, b_if: port3, label: trunk}
    - {a: pc3, b: sw2, a_if: eth0, b_if: port1}
    - {a: pc4, b: sw2, a_if: eth0, b_if: port2}
start:
  ports:
    sw1:port1: "PVID 10"
    sw1:port2: {text: "PVID 20", tone: warn}
    sw2:port1: "PVID 10"
    sw2:port2: {text: "PVID 20", tone: warn}
    sw1:port3: "tagged 10,20"
    sw2:port3: "tagged 10,20"
tables:
  "sw2: FDB":
    columns: [VLAN and MAC, port]
    rows: []
simulate:
  - caption: pc2, in Engineering, broadcasts an ARP request. It sends an ordinary untagged frame; sw1 classifies it into port2's PVID, VLAN 20.
    send: [{from: pc2, to: sw1, label: untagged, color: "#1c7ed6"}]
  - caption: The only other port in VLAN 20 on sw1 is the trunk, so the broadcast goes out tagged, with Tag Protocol Identifier (TPID) 0x8100 and VID 20. pc1 is in VLAN 10 and gets nothing.
    send:
      - {from: sw1, to: sw2, label: "tag 81 00 00 14", color: "#1c7ed6"}
      - {from: sw1, to: pc1, label: broadcast, color: "#1c7ed6", drop: "port in VLAN 10"}
  - caption: sw2 reads VID 20 and learns pc2 in its VLAN 20 table only. It removes the tag and floods the broadcast out of port2, its one VLAN 20 access port. pc3 is never offered it.
    send:
      - {from: sw2, to: pc4, label: untagged, color: "#1c7ed6"}
      - {from: sw2, to: pc3, label: broadcast, color: "#1c7ed6", drop: "port in VLAN 10"}
    tables: {"sw2: FDB": {set: [["20 · pc2's MAC", port3]]}}
```

```quiz
question: "On sw1, port2 is an access port with PVID 20 and port3 is a trunk. pc2 sends an untagged broadcast into port2. How does it leave sw1?"
choices:
  - text: "Out of port3 only, with an 802.1Q tag carrying VID 20"
    correct: true
    why: "The broadcast is flooded inside VLAN 20 only. The trunk is the one other VLAN 20 port on sw1, and frames leave a trunk tagged so the far end knows their VLAN."
  - text: "Out of port1 and port3, untagged"
    why: "port1 is in VLAN 10, so a VLAN 20 broadcast never goes there. And a frame leaving a trunk is tagged unless it belongs to the native VLAN."
  - text: "Out of port3 untagged, because pc2 sent it untagged"
    why: "Whether the host tagged it doesn't matter. The switch classified the frame into VLAN 20, and on the trunk it must say so with a tag."
```

```quiz
question: "What is the maximum size of a standard Ethernet frame once it carries an 802.1Q tag, counting the Frame Check Sequence?"
choices:
  - text: "1,522 bytes"
    correct: true
    why: "The untagged maximum is 1,518 bytes (14-byte header, 1,500-byte payload, 4-byte FCS). The tag adds 4 bytes inside the header, giving 1,522."
  - text: "1,518 bytes, because the tag replaces the EtherType"
    why: "The tag doesn't replace the EtherType: the TPID sits where the EtherType was, and the original EtherType follows the tag. The frame grows by 4 bytes."
  - text: "1,504 bytes"
    why: "That adds the tag to the payload size alone and forgets the 14-byte header and 4-byte FCS that every frame has."
```

Each field of the 4-byte tag (IEEE 802.1Q-2022 §9.6) has a specific job:

| Field | Size | Purpose | Worked example (VLAN 20) |
|---|---|---|---|
| **TPID** (Tag Protocol Identifier) | 16 bits | Always `0x8100` for an 802.1Q customer tag; tells the receiver "the next 2 bytes are a VLAN tag, not the EtherType" | `0x8100` |
| **PCP** (Priority Code Point) | 3 bits | Layer 2 class of service (`0`–`7`, where `0` is best-effort and `5` is often voice) | `0` (`000`) |
| **DEI** (Drop Eligible Indicator) | 1 bit | Marks frames that may be dropped first under congestion (formerly Canonical Format Indicator (CFI)) | `0` |
| **VID** (VLAN Identifier) | 12 bits | Names the VLAN (`1`–`4094`; `0` means priority-tagged with no VLAN, `4095` / `0xfff` is reserved) | `20` (`0x014`) |

```figure
type: header
title: 802.1Q tag, carrying VLAN 20
note: "Layout from IEEE 802.1Q."
fields:
  - {name: TPID, bits: 16, value: "0x8100", about: "Tag Protocol Identifier: sits where the EtherType would be"}
  - {name: PCP, bits: 3, value: 0, about: Priority Code Point}
  - {name: DEI, bits: 1, value: 0, about: Drop Eligible Indicator}
  - {name: VID, bits: 12, value: 20, highlight: true, about: VLAN Identifier}
```

Together, PCP, DEI and VID form the 16-bit **Tag Control Information (TCI)**. For VLAN 20 with
default priority, the 4-byte tag on the wire is `81 00 00 14`, followed immediately by the
original EtherType (for example `08 00` for IPv4). Adding 4 bytes raises the maximum standard
Ethernet frame size from 1,518 bytes (14-byte header + 1,500-byte payload + 4-byte FCS) to
**1,522 bytes**.

<details class="deeper"><summary>Going deeper: the three rules a VLAN-aware port follows</summary>

802.1Q describes every port, access or trunk, with the same three settings. "Access" and "trunk"
are just two common combinations of them.

1. **Ingress classification.** A tagged frame belongs to the VLAN in its tag. An untagged (or
   priority-tagged, VID 0) frame belongs to the port's PVID.
2. **Ingress filtering.** If the frame's VLAN is not one the port is a member of, the frame is
   dropped on arrival (802.1Q §8.6.2). This is why a tagged VLAN 30 frame arriving on a trunk that
   only allows 10 and 20 goes nowhere.
3. **Egress tagging.** For each VLAN a port is a member of, the port sends that VLAN's frames either
   tagged or untagged. An access port is a member of one VLAN, sent untagged. A trunk is a member of
   many, all tagged except (optionally) the native one.

| Port | Member of | PVID | Untagged on egress |
|---|---|---|---|
| access port in VLAN 10 | 10 | 10 | 10 |
| trunk carrying 10 and 20, native 1 | 1, 10, 20 | 1 | 1 |
| trunk carrying 10 and 20, no native | 10, 20 | none | none: untagged frames are dropped |

The Linux bridge has exactly these settings per port and VLAN (it calls them `pvid` and
`untagged`). It only applies them once VLAN filtering is switched on for the bridge. Without it, a
Linux bridge ignores tags and forwards every frame as if there were one VLAN. SR Linux expresses
the same thing with subinterfaces: one per VLAN on a port, each tagged with a VLAN ID or marked
untagged.

</details>

### The native VLAN and what goes wrong when ends disagree

A trunk may carry one VLAN **untagged**: its **native VLAN** (the trunk port's PVID). If a switch
sends a frame from its native VLAN across the trunk, it strips the 802.1Q tag. If an untagged
frame arrives on the trunk, the switch assigns it to its own native VLAN. On most switches, VLAN 1
is the default native VLAN.

Because an untagged frame carries no VLAN number, both ends of a trunk *must* agree on the native
VLAN. If `sw2` sets VLAN 20 as native while `sw1` keeps VLAN 1 as native, `sw2` strips the tag
from Engineering's frames, and `sw1` files those untagged frames into VLAN 1. Engineering traffic
silently leaks into VLAN 1 and replies never return.

Worse, a native VLAN shared with user access ports enables **double-tagging VLAN hopping**. An
attacker in the native VLAN crafts a frame with *two* 802.1Q tags: the outer tag matches the native
VLAN, and the inner tag names a victim VLAN (say VLAN 20). The first switch strips the outer tag
because it matches the trunk's native VLAN, then forwards the remaining single-tagged frame across
the trunk. The far switch sees tag 20 and delivers the frame straight into VLAN 20. The defence is
simple. Set every trunk's native VLAN to a dedicated, unused VLAN ID (such as VLAN 99) that has no
access ports anywhere. Then prune VLAN 1 from trunks.

Two cards on the native VLAN: first two ends that disagree, then an attacker who abuses a native VLAN
shared with access ports.

```show
title: Native VLAN 1 meets native VLAN 20
text: sw1's trunk port has native VLAN 1; sw2's has native VLAN 20.
simplifies: Two switches and one broadcast, slowed down.
stage:
  nodes:
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    pc2: {at: [660, 135], kind: host, label: "Engineering, VLAN 20"}
    pc5: {at: [40, 40], kind: host, label: "VLAN 1"}
    pc6: {at: [40, 230], kind: host, label: "VLAN 20"}
  links: [pc5-sw1, pc6-sw1, {sw1-sw2: trunk}, sw2-pc2]
start:
  ports:
    sw1:sw2: {text: "native 1", tone: warn}
    sw2:sw1: {text: "native 20", tone: warn}
simulate:
  - caption: pc2 in VLAN 20 broadcasts an ARP request. VLAN 20 is sw2's native VLAN, so sw2 sends the frame across the trunk untagged.
    send: [{path: [pc2, sw2, sw1], label: untagged, color: "#1c7ed6"}]
  - caption: sw1 sees no tag and files the frame into its own native VLAN, VLAN 1. It floods it to pc5, in VLAN 1; pc6, the real VLAN 20 host on sw1, never hears it.
    send:
      - {from: sw1, to: pc5, label: "now VLAN 1", color: "#c92a2a"}
      - {from: sw1, to: pc6, label: broadcast, color: "#1c7ed6", drop: "frame is in VLAN 1"}
  - caption: Engineering's traffic has leaked into VLAN 1, and nothing comes back to VLAN 20 on sw2. The link stays up, so nothing alarms either.
    ports: {sw1:pc6: {text: "VLAN 20 · silent", tone: bad}}
```

```show
title: Double tagging hops into VLAN 20
text: mal sits on an access port in VLAN 1, which is also the trunk's native VLAN. pc4 is in VLAN 20 on sw2.
simplifies: Two switches, one frame, slowed down. The attack is one-way; replies can't come back the same way.
stage:
  nodes:
    mal: {at: [40, 135], kind: host, label: "attacker, VLAN 1"}
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    pc4: {at: [660, 135], kind: host, label: "victim, VLAN 20"}
  links: [mal-sw1, {sw1-sw2: native 1}, sw2-pc4]
simulate:
  - caption: mal builds a frame with two 802.1Q tags, outer VID 1 and inner VID 20, and sends it into its access port in VLAN 1.
    send: [{from: mal, to: sw1, label: "tags 1 + 20", color: "#c92a2a"}]
  - caption: VLAN 1 is the trunk's native VLAN, so sw1 sends the frame across untagged, which strips the outer tag. The inner tag, VID 20, is now the only one.
    send: [{from: sw1, to: sw2, label: "tag 20", color: "#c92a2a"}]
  - caption: sw2 reads tag 20 and delivers the frame into VLAN 20. mal has reached pc4 without passing any router.
    send: [{from: sw2, to: pc4, label: "VLAN 20", color: "#c92a2a"}]
  - caption: The fix is a native VLAN with no access ports, such as VLAN 99. Then mal's port is never in the native VLAN, its outer tag is never stripped, and the trick fails.
    ports: {sw1:sw2: {text: "native 99", tone: ok}, sw2:sw1: {text: "native 99", tone: ok}}
```

```quiz
question: "Why does setting every trunk's native VLAN to an unused VLAN 99 stop double-tagging?"
choices:
  - text: "The attack needs the attacker's access VLAN to be the native VLAN, so the first switch strips the outer tag; with no access ports in VLAN 99 that never happens"
    correct: true
    why: "The outer tag is removed only because it matches the native VLAN. If no user port is in the native VLAN, the attacker's frame keeps its outer tag across the trunk and lands in the attacker's own VLAN."
  - text: "VLAN 99 frames are encrypted on the trunk"
    why: "802.1Q has no encryption. The defence works by removing the condition the attack depends on, not by protecting the frames."
  - text: "Switches refuse any frame with a VLAN number above 4094"
    why: "Both 1 and 20 are valid VLAN numbers, and VLAN 99 is too. The VLAN range has nothing to do with this attack."
```

## Routing between VLANs

Each VLAN is an independent LAN with its own IP subnet, for example VLAN 10 = `192.168.10.0/24`
and VLAN 20 = `192.168.20.0/24`. So a switch cannot bridge a frame from VLAN 10 to VLAN 20. When
`pc1` (`192.168.10.11`) sends to `pc2` (`192.168.20.12`), it checks its subnet mask. It sees that
`192.168.20.12` is **far** (outside `192.168.10.0/24`), and looks up its **default gateway**
(`192.168.10.1`).

`pc1` ARPs for `192.168.10.1` inside VLAN 10, puts the gateway's MAC address as the Ethernet
destination, and keeps `192.168.20.12` as the IP destination. When the router receives that frame,
it performs the core Layer 3 operation (Request for Comments (RFC) 1812 §5.3.1):

1. **Strip** the incoming Layer 2 Ethernet header (and 802.1Q tag, if any).
2. **Look up** `192.168.20.12` in the routing table and find the egress interface for VLAN 20.
3. **Decrement** the IP Time to Live (TTL) by 1 (and recompute the IPv4 header checksum).
4. **Encapsulate** the packet in a brand-new Ethernet header whose source MAC is the router's
   egress interface MAC and whose destination MAC is `pc2`'s MAC (found via ARP in VLAN 20).

The IP addresses stay unchanged end to end; the Ethernet MAC addresses are rewritten at every
routed hop.

```mermaid
sequenceDiagram
  participant pc1 as pc1 (.10.11)
  participant sw1 as sw1 (switch)
  participant r1 as Gateway (.10.1 / .20.1)
  participant pc2 as pc2 (.20.12)
  pc1->>sw1: Src MAC pc1, Dst MAC gw · IP .10.11→.20.12 · TTL 64
  sw1->>r1: VLAN 10 (tagged on trunk)
  Note over r1: Strip L2, route to VLAN 20,<br/>TTL 64→63, rewrite MACs
  r1->>sw1: VLAN 20 (tagged on trunk)
  sw1->>pc2: Src MAC gw, Dst MAC pc2 · IP .10.11→.20.12 · TTL 63
```

Step through the same packet with the headers in a table. Watch which fields change at r1 and which
never change.

```show
title: The headers of one routed packet, hop by hop
text: pc1 (192.168.10.11, VLAN 10) pings pc2 (192.168.20.12, VLAN 20) through r1 on a trunk.
simplifies: One switch, one router and one packet, slowed down. pc1 already knows the gateway's MAC address and r1 already knows pc2's.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: ".10.11"}
    pc2: {at: [40, 230], kind: host, label: ".20.12"}
    sw1: {at: [260, 135], kind: switch}
    r1: {at: [500, 135], label: ".10.1 and .20.1"}
  links: [pc1-sw1, pc2-sw1, {sw1-r1: trunk}]
tables:
  "headers on each hop":
    columns: [hop, src MAC, dst MAC, VLAN tag, IP src · dst, TTL]
    rows: []
simulate:
  - caption: pc1 sees that 192.168.20.12 is outside 192.168.10.0/24, so the frame's destination MAC is its gateway's, while the IP destination stays pc2.
    send: [{from: pc1, to: sw1, label: "dst MAC gw", color: "#e8590c"}]
    tables: {"headers on each hop": {set: [["pc1 · sw1", pc1, gw, none, ".10.11 · .20.12", "64"]]}}
  - caption: sw1 forwards it up the trunk, adding an 802.1Q tag for VLAN 10. Nothing else changes; a switch doesn't touch the IP packet.
    send: [{from: sw1, to: r1, label: "VID 10", color: "#e8590c"}]
    tables: {"headers on each hop": {set: [["sw1 · r1", pc1, gw, "10", ".10.11 · .20.12", "64"]]}}
  - caption: r1 strips the Ethernet header and tag, looks up 192.168.20.12 and finds VLAN 20, lowers the TTL to 63 and writes a brand-new Ethernet header, source its own MAC, destination pc2.
    send: [{from: r1, to: sw1, label: "VID 20 · TTL 63", color: "#e8590c"}]
    tables: {"headers on each hop": {set: [["r1 · sw1", gw, pc2, "20", ".10.11 · .20.12", "63"]]}}
  - caption: sw1 removes the tag and delivers the frame out of pc2's access port. The IP addresses never changed; the MAC addresses changed once, at the router.
    send: [{from: sw1, to: pc2, label: "TTL 63", color: "#e8590c"}]
    tables: {"headers on each hop": {set: [["sw1 · pc2", gw, pc2, none, ".10.11 · .20.12", "63"]]}}
```

```quiz
question: "pc1 (192.168.10.11) pings pc2 (192.168.20.12) through a router. When the echo request reaches pc2, which source addresses does it carry?"
choices:
  - text: "Source IP 192.168.10.11, source MAC the router's"
    correct: true
    why: "IP addresses stay the same end to end, so pc2 still sees pc1's IP. The Ethernet header was rebuilt at the router, so its source MAC is the router's egress interface."
  - text: "Source IP 192.168.10.11, source MAC pc1's"
    why: "pc1's MAC only travels as far as the router. The router strips that header and writes a new one with its own MAC as the source."
  - text: "Source IP 192.168.20.1, source MAC the router's"
    why: "That would be address translation, which a plain router doesn't do. The router rewrites the Ethernet header, not the IP addresses."
```

<details class="deeper"><summary>Going deeper: what the gateway does that a switch never does</summary>

Routing between VLANs is ordinary IPv4 forwarding (RFC 1812 §5.2), so all of a router's per-packet
work happens at the gateway and nowhere else in the path:

- **ARP on both sides.** The gateway answers ARP for `192.168.10.1` in VLAN 10, and itself sends an
  ARP request for `192.168.20.12` in VLAN 20 the first time it routes to `pc2`. That is why the very
  first ping across VLANs is often lost or slow. The gateway holds the packet (or drops it) while it
  resolves the next hop.
- **TTL and checksum.** It lowers the TTL by one and recomputes the IPv4 header checksum, because
  the TTL is inside the checksummed header. A packet whose TTL reaches 0 is dropped. An Internet
  Control Message Protocol (ICMP) Time Exceeded message is sent back, which is what `traceroute`
  relies on.
- **MTU.** The egress VLAN's Maximum Transmission Unit (MTU) may be smaller than the packet. Then the
  gateway fragments it. If the Don't Fragment bit is set, it drops the packet and sends ICMP
  "Fragmentation Needed" instead. A switch can't do either: it drops an oversized frame silently.
- **Redirects.** A packet may arrive and leave by the same interface, which is possible when two
  subnets share one VLAN. Then the router may send an ICMP Redirect telling the host about a better
  next hop.

On a router on a stick, every one of these happens on the router, once per packet. Depending on the
model, that is in software on its CPU or in a hardware forwarding chip.
With IRB, the same work happens inside the switch. How fast either goes depends on the platform,
whether forwarding is in hardware or software, packet sizes and the features turned on. The
vendor's data sheet or your own measurement gives the number.

</details>

### Three ways to connect the router

| Design | How it works | Trade-off |
|---|---|---|
| **One cable per VLAN** | Router has a physical port plugged into an access port in each VLAN | Simple, but burns two physical ports per VLAN — impossible at scale |
| **Router on a stick** | One trunk cable carries all VLANs; the router splits its physical port into logical **subinterfaces** (one per VLAN tag) | Saves ports, but every inter-VLAN packet crosses the single cable twice (hairpinning), so routed traffic shares one link and the router's forwarding capacity |
| **IRB / Switched Virtual Interface (SVI) — Layer 3 switch** | Virtual routed interfaces, called **IRB** or **SVI**, sit inside the switch itself, linking each VLAN's bridge table to the switch's internal routing table | Routes inside the switch with no external hairpin cable (how fast depends on the model, and whether it routes in hardware); concentrates Layer 2 and Layer 3 fate in one box |

The same packet with an IRB interface instead: the router lives inside sw1, so there is no cable to
cross twice.

```show
title: The same packet routed inside the switch
text: sw1 has an IRB interface in each VLAN, with the gateway addresses 192.168.10.1 and 192.168.20.1.
simplifies: One switch and one packet, slowed down. Inside sw1 the bridge tables and the routing table are joined by the IRB interfaces, drawn here as chips.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: ".10.11, VLAN 10"}
    pc2: {at: [40, 230], kind: host, label: ".20.12, VLAN 20"}
    sw1: {at: [300, 135], kind: switch, label: "Layer 3 switch"}
  links: [pc1-sw1, pc2-sw1]
start:
  ports:
    sw1:pc1: "irb .10.1"
    sw1:pc2: "irb .20.1"
simulate:
  - caption: pc1 sends the ping to its gateway's MAC, which is now the IRB interface for VLAN 10 inside sw1. The VLAN 10 bridge table hands the frame to that interface.
    send: [{from: pc1, to: sw1, label: "dst MAC irb10", color: "#e8590c"}]
  - caption: sw1's routing table finds 192.168.20.0/24 on the VLAN 20 IRB interface. sw1 lowers the TTL, writes a new Ethernet header and bridges the frame out of pc2's access port. No packet crossed an external cable twice.
    send: [{from: sw1, to: pc2, label: "TTL 63", color: "#e8590c"}]
```

```quiz
question: "Router on a stick and IRB both route between VLAN 10 and VLAN 20. What does IRB avoid?"
choices:
  - text: "Every inter-VLAN packet crossing one trunk cable twice"
    correct: true
    why: "With router on a stick the packet goes up the trunk in VLAN 10 and back down in VLAN 20. With IRB the routing happens inside the switch, so no external cable is used twice."
  - text: "The TTL decrement"
    why: "IRB is still routing, so the TTL still drops by one and the MACs are still rewritten. Only where the routing happens changes."
  - text: "The need for a default gateway on the hosts"
    why: "Hosts still send far traffic to a gateway; with IRB the gateway address simply lives on the switch."
```

## Seen in a running lab

In `switching-mac-learning`, two Linux bridges, sw1 and sw2, connect four PCs. After pc1 pings
pc3, sw2's forwarding database holds a learned entry for each of the two hosts, pc1's on the port
towards sw1 and pc3's on its access port, next to the bridge's own permanent entries:

```text
pc1# ping -c 2 192.168.1.13
...
sw2# bridge fdb show br br0
33:33:00:00:00:01 dev br0 self permanent
01:00:5e:00:00:6a dev br0 self permanent
...
02:00:00:00:00:11 dev eth3 master br0
aa:c1:ab:39:63:54 dev eth3 master br0
aa:c1:ab:5f:e0:36 dev eth3 vlan 1 master br0 permanent
aa:c1:ab:5f:e0:36 dev eth3 master br0 permanent
...
02:00:00:00:00:13 dev eth1 master br0
aa:c1:ab:39:39:c5 dev eth1 vlan 1 master br0 permanent
aa:c1:ab:39:39:c5 dev eth1 master br0 permanent
...
```

Each line is one MAC address and the port it sits on. The learned entries are the ones without
`permanent`: pc1 (`02:00:00:00:00:11`) on `eth3`, the link to sw1, because pc1's frames arrive through
sw1, and pc3 (`02:00:00:00:00:13`) on its access port `eth1`. A third learned entry on `eth3`,
`aa:c1:ab:39:63:54`, is sw1's own bridge address: sw1 sends a few frames of its own too. The
`permanent` lines are sw2's own port addresses, which never age out, and the multicast groups
(`33:33:...`, `01:00:5e:...`) that the bridge listens to itself.

In `switching-vlans-trunks`, the same bridges are VLAN-aware, and `bridge vlan show` on sw2 lists
each port's VLANs with the flags from the three port rules above (`PVID`, `Egress Untagged`):

```text
sw2# bridge vlan show
port              vlan-id
eth3              1 PVID Egress Untagged
                  10
                  20
eth1              10 PVID Egress Untagged
eth2              20 PVID Egress Untagged
br0               1 PVID Egress Untagged
```

The access ports each carry one VLAN, marked `PVID` (untagged frames arriving here join this VLAN)
and `Egress Untagged` (frames leave without a tag): `eth1` is in VLAN 10, `eth2` in VLAN 20. The trunk
`eth3` lists 10 and 20 with no flags, so frames of those VLANs cross it tagged. It also still carries
VLAN 1 as its untagged native VLAN. That is the default every port gets when the bridge turns on VLAN
filtering, and the lab's trunk task only added 10 and 20. `br0` is the bridge's own port towards the
switch itself.

## Check your understanding

1. A switch receives a unicast frame on port 2 whose source MAC is `02:00:00:00:00:11` and whose
   destination MAC is `02:00:00:00:00:99` (not in the FDB). What two actions does the switch take?

   <details class="deeper"><summary>Answer</summary>

   First, it learns `02:00:00:00:00:11 -> port 2` (or refreshes its timer). Second, because the
   destination is unknown unicast, it floods the frame out of every other active port in that VLAN
   except port 2.

   </details>

2. Why can a router's long ARP timeout (4 hours) cause continuous unknown unicast flooding on a
   switch whose MAC ageing time is 5 minutes?

   <details class="deeper"><summary>Answer</summary>

   If a server stops sending frames for 5 minutes, the switch ages out its MAC entry. Because the
   router still has the server's MAC cached in its ARP table, it keeps sending unicast frames
   without sending a new ARP request. The server doesn't reply, so the switch never re-learns its
   MAC and floods every frame to the entire VLAN.

   </details>

3. An Ethernet frame carries an 802.1Q tag whose 4 bytes are `81 00 00 0a`. Which VLAN does it
   belong to, and what is the maximum frame size including FCS?

   <details class="deeper"><summary>Answer</summary>

   `0x8100` is the 802.1Q TPID, and `0x00a` in decimal is **VLAN 10**. Adding the 4-byte tag raises
   the maximum standard Ethernet frame size from 1,518 bytes to **1,522 bytes**.

   </details>

4. Two switches are connected by a trunk. `sw1` has native VLAN 1 and `sw2` has native VLAN 20.
   What happens when a host in VLAN 20 on `sw2` sends a broadcast?

   <details class="deeper"><summary>Answer</summary>

   `sw2` transmits the frame untagged across the trunk because VLAN 20 is its native VLAN. `sw1`
   receives the untagged frame and assigns it to its own native VLAN (VLAN 1). Engineering traffic
   leaks into VLAN 1 and never reaches the VLAN 20 ports on `sw1`.

   </details>

5. When `pc1` (VLAN 10) pings `pc2` (VLAN 20) through a router, which header fields change at the
   router and which stay the same?

   <details class="deeper"><summary>Answer</summary>

   The source and destination IP addresses stay the same end to end. At the router, three things
   change:

   - the Ethernet source and destination MAC addresses are rewritten for the new hop (from
     `pc1 -> gw` to `gw -> pc2`);
   - the VLAN tag changes from 10 to 20 (on a trunk);
   - the IP TTL decrements by 1.

   </details>

## Where you'll see this

- `switching-mac-learning`, `switching-mac-flooding`, `switching-mac-ageing`: watching MAC
  learning, unknown unicast flooding, static entries and ageing timers on live Linux bridges.
- `switching-vlans-access`, `switching-vlans-trunks`, `switching-vlans-native`: configuring access
  ports, capturing 802.1Q tags on a trunk, breaking the native VLAN and securing it with an unused
  VLAN ID.
- `switching-inter-vlan-routing-gateway`, `switching-inter-vlan-routing-router-on-a-stick`,
  `switching-inter-vlan-routing-irb`: adding host gateways, building 802.1Q router subinterfaces,
  and moving inter-VLAN routing into Nokia SR Linux IRB interfaces.
- `switching-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [Linux kernel `net/bridge/br_fdb.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): the bridge FDB, keyed by (MAC, VLAN), with `updated` and `used` times (Going deeper: where the FDB lives)
- [IEEE 802.1 working group, conformance proposal (bg-pelissier-conformanceproposal-0611)](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf): Enable Ingress Filtering is 802.1Q §8.6.2 (Going deeper: three rules)
- [ip-link(8), `vlan_filtering`](https://man7.org/linux/man-pages/man8/ip-link.8.html): with filtering off the bridge ignores VLAN tags (Going deeper: three rules)
- [RFC 1812 §5.2](https://www.rfc-editor.org/rfc/rfc1812#section-5.2): the router's forwarding walk-through (Going deeper: the gateway)
