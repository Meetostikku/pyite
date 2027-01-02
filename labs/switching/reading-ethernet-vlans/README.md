# Ethernet forwarding, VLANs and inter-VLAN routing

## Introduction

An Ethernet switch moves frames between hosts on a local area network (LAN) without changing the
Internet Protocol (IP) packet inside. That sounds simple until a network has hundreds of hosts,
dozens of departments and multiple switches. This lesson explains the full mechanism behind the
first three lab series:

- how a switch builds and ages its forwarding table;
- how Institute of Electrical and Electronics Engineers (IEEE) 802.1Q virtual LANs (VLANs) slice one
  physical switch into many logical ones;
- how a router or an Integrated Routing and Bridging (IRB) interface connects those VLANs back
  together.

**Where it came from.** The switching primer, `switching-primer`, tells where Ethernet and VLANs
came from: the 1976 Ether at Xerox, W. David Sincoskie's VLAN work at Bellcore, and the first
802.1Q standard, published in 1999. This lesson adds the story of the address itself: why a Media Access
Control (MAC) address has 48 bits, when one Ethernet of 1981 allowed at most 1,024 hosts. That story needs the address's bits
first, so the first Part, Inside an Ethernet frame, tells it from a 1981 Xerox paper.

**Where it's used today.** The tag this lesson takes apart is still the VLAN standard's: its current
edition is IEEE 802.1Q-2022, Bridges and Bridged Networks, which the Linux kernel's bridge
documentation starts from ([Linux bridge documentation](https://docs.kernel.org/networking/bridge.html)).

**Where this lesson fits.** This is the module's second lesson, after `switching-primer`, and the
deep dive behind its first three lab series: `switching-mac-learning`, `switching-mac-flooding` and
`switching-mac-ageing` for the MAC table; `switching-vlans-access`, `switching-vlans-trunks` and
`switching-vlans-native` for VLANs; and the `switching-inter-vlan-routing-*` labs for routing
between them. The spanning tree lesson, `switching-reading-spanning-tree`, comes next.

## Before you start

This lesson goes deeper into ideas from two earlier places:

- **The switching primer** (the Switching basics lesson): a switch learns source addresses, floods what it can't place, and keeps VLANs
  apart; a trunk carries several VLANs, and traffic between VLANs needs a router.
- **The network basics module:** Address Resolution Protocol (ARP), subnet masks and the default
  gateway, and hexadecimal and binary numbers.

## Inside an Ethernet frame

The frames in this lesson use the Ethernet II format. (Some protocols, such as spanning tree with its Bridge Protocol Data Units (BPDUs), use an 802.2
Logical Link Control header instead of an EtherType; see the spanning tree lesson.)

Before the switch looks at anything else, it reads the first 14 bytes:

- a 6-byte destination Media Access Control (MAC) address;
- a 6-byte source MAC address;
- a 2-byte EtherType that names the payload inside, such as `0x0800` for IPv4, `0x0806` for the
  Address Resolution Protocol (ARP), or `0x86dd` for IPv6.

At the very end sits a 4-byte Frame Check Sequence (FCS). It is a checksum, a cyclic redundancy
check (CRC), that the sender fills in and the receiver checks; a frame with a bad CRC is discarded
([Wireshark Ethernet page](https://wiki.wireshark.org/Ethernet)). A store-and-forward switch checks it before forwarding, so a corrupted
frame is dropped before it pollutes the network ([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/nexus-9000-series-switches/216239-nexus-9000-cloud-scale-asic-crc-identifi.html)).

```play
zoom: next
say: >-
  Every frame that arrives at a switch port is an Ethernet II frame. Before the switch looks at anything
  else, it reads the first 14 bytes, the header. First comes the destination MAC address, 6 bytes: the
  receiver the frame is for. Then the source MAC address, another 6 bytes: the sender. Switches learn from
  this field, which is why it's highlighted here. Then a 2-byte EtherType names the payload inside: zero
  eight zero zero for IPv4, zero eight zero six for ARP, the Address Resolution Protocol, and eight six D D
  for IPv6. After the header comes the payload, the packet being carried, from 46 to 1,500 bytes. And at the
  very end sits a 4-byte Frame Check Sequence, the FCS. It's a checksum, a CRC-32, that the switch
  verifies, so corrupted frames are dropped before they pollute the network.
mark: [(none), [Destination MAC, Source MAC, EtherType], Destination MAC, Source MAC, ~, EtherType, Payload, [Frame Check Sequence, FCS], ~]
```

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

```play
zoom: next
say: >-
  A MAC address is 48 bits, written as six pairs of hexadecimal digits. Two bits in its first byte carry
  special meaning. Bit 0 is the Individual/Group bit. A zero there means a unicast address, one network
  card; a one means a multicast address, a group of receivers. When all 48 bits are one, written F F six
  times, the frame is a broadcast, meant for every host on the LAN. Bit 1 is the Universal/Local bit. A zero
  means a globally unique address, normally assigned by the hardware maker, whose first three bytes are the
  Organizationally Unique Identifier, the OUI. A one means a locally administered address, assigned in
  software, like the addresses starting zero two in virtual labs.
mark: [(none), [Bit 0 (Individual/Group), Bit 1 (Universal/Local)], Bit 0 (Individual/Group), ["unicast: one network card", "multicast: a group of receivers"], "broadcast: every host on the LAN", Bit 1 (Universal/Local), "globally unique, normally assigned by the hardware maker; first three bytes: the OUI", "locally administered, assigned in software"]
```

A MAC address is 48 bits written as six pairs of hexadecimal digits, such as `02:00:00:00:00:11`.
Two bits in its first byte carry special meaning (the Group bit and the Local bit of [RFC 7042 §2.1](https://www.rfc-editor.org/rfc/rfc7042.html)):

- **Bit 0 (Individual/Group bit):** `0` means a **unicast** address (one network card); `1` means a
  **multicast** address (a group of receivers). When all 48 bits are `1` (`ff:ff:ff:ff:ff:ff`), the
  frame is a **broadcast**, meant for every host on the LAN.
- **Bit 1 (Universal/Local bit):** `0` means a globally unique address, normally assigned by the hardware
  maker, whose first three bytes are the Organizationally Unique Identifier (OUI). `1` means a
  **locally administered** address assigned in software (such as `02:...` in virtual labs).

The same two bits side by side:

| Bit of the first byte | When it is `0` | When it is `1` |
|---|---|---|
| Bit 0 (Individual/Group) | unicast: one network card | multicast: a group of receivers |
| All 48 bits | — | broadcast: every host on the LAN |
| Bit 1 (Universal/Local) | globally unique, normally assigned by the hardware maker; first three bytes: the OUI | locally administered, assigned in software |

Why 48 bits? In 1981 the Ethernet specification allowed at most 1,024 hosts on one Ethernet, and
10 or 11 bits can count that far. Why use so many more?

Addresses that are unique only on one network have to be handed out by someone. Each network
needed an administrator to track who had which number, often, a 1981 paper by two Xerox engineers
notes, on a piece of paper tacked to the wall. A host moved to another network might have to be renumbered, and two
hosts with the same number on one network could get each other's data, or none at all.

Their answer: **give every host one number, unique across all networks and for all time, set in
hardware by its maker.** Xerox would hand out blocks of 16,777,216 (2²⁴) numbers to manufacturers,
who number their own machines within a block. The lowest bit of the first byte marks a group
(multicast) number, and all ones means broadcast.

The authors thought 32 bits might be enough, but
carving the space into blocks per manufacturer leaves many numbers unused, so they chose 48.

Globally unique addresses still work this way: the OUI in the table above names the maker, and the maker
numbers its own cards.

```play
show: next
say: >-
  Why 48 bits, when in 1981 the Ethernet specification allowed at most 1,024 hosts on one Ethernet? Two
  Xerox engineers, Yogen Dalal and Robert Printis, wrote a paper explaining the choice. Xerox's own research network then had over
  1,200 hosts, on 35 Experimental Ethernets, and those used 8-bit addresses, unique only on their own cable.
  Here a1 on Ethernet 1 and m on Ethernet 2 are both address 5, and that's fine, because each cable has only
  one 5. Then m moves to Ethernet 1 and keeps its number. Now two hosts on one cable answer to 5, and a packet
  for a1 lands at m as well. The fix is to renumber m, and an administrator has to record it, often, the paper
  notes, on a piece of paper tacked to the wall. Dalal and Printis chose the other way: give every host one
  number, unique across all networks and for all time, set in hardware by its maker. Xerox would hand out
  blocks of numbers to manufacturers, who number their own machines within a block. Now m keeps its number
  wherever it goes, and a packet for m reaches m alone. Globally unique addresses still work this way: the OUI
  names the maker, and the maker numbers its own cards.
card: [{still: 0}, ~, ~, ~, 1, 2, 3, ~, 4, ~, ~]
mark: [(none), ~, ~, "addr 5", m, ["addr 5 · clash", m], ["addr 9", m], (none), ["maker A · #1", "maker A · #2", "maker B · #1", a1, a2, m], ["maker B · #1", m], ["maker A · #1", "maker B · #1"]]
```

```show
title: Numbers unique on one cable, then unique everywhere
text: Two Experimental Ethernet cables with 8-bit addresses, then the same hosts with 48-bit numbers.
simplifies: Two cables and three hosts stand for Xerox's internet of about 1,200 hosts. Short labels stand in for the real numbers, and routers between the cables are left out.
stage:
  nodes:
    a1: {at: [40, 60], kind: host}
    a2: {at: [480, 60], kind: host}
    e1: {at: [260, 180], icon: "M2 12h20", label: Ethernet 1}
    m: {at: [480, 400], kind: host}
    e2: {at: [260, 500], icon: "M2 12h20", label: Ethernet 2}
  links: [a1-e1, a2-e1, e1-m, e2-m]
start:
  ports:
    a1:e1: "addr 5"
    a2:e1: "addr 7"
    m:e2: "addr 5"
  links: {e1:m: none}
simulate:
  - caption: m moves from Ethernet 2 to Ethernet 1 and keeps its 8-bit number. Now two hosts on one cable answer to 5.
    links: {e2:m: none, e1:m: up}
    ports: {m:e2: null, m:e1: {text: "addr 5 · clash", tone: bad}, a1:e1: {text: "addr 5 · clash", tone: bad}}
  - caption: a2 sends a packet to address 5, meant for a1. It lands at m as well, which now holds the same number.
    send:
      - {path: [a2, e1, a1], label: "to 5", color: "#c92a2a"}
      - {path: [e1, m], color: "#c92a2a", at: 1.0}
  - caption: The fix with local numbers is to renumber m, and an administrator has to record the change, often on a piece of paper tacked to the wall.
    ports: {m:e1: {text: "addr 9", tone: warn}, a1:e1: "addr 5"}
  - caption: With 48-bit numbers, each maker numbers its machines from its own block, so no two hosts anywhere share one. m keeps its number wherever it goes, and a packet for m reaches m alone. Xerox's internets and Ethernet use these 48-bit absolute host numbers.
    ports: {a1:e1: "maker A · #1", a2:e1: "maker A · #2", m:e1: "maker B · #1"}
    send: [{path: [a2, e1, m], label: "to maker B · #1", color: "#2b8a3e"}]
```

<details class="deeper"><summary>Going deeper: the network behind the 48-bit paper</summary>

The question was asked often enough that two Xerox engineers, Yogen Dalal
and Robert Printis, wrote a paper explaining the choice (see the Reference). Xerox's own research network then had
over 1,200 hosts, on 35 Experimental Ethernets with 30 routers. Those experimental Ethernets used 8-bit addresses,
unique only on their own cable.

</details>

Here is what those fields decide when frames reach a switch and its hosts: the Frame Check Sequence
decides whether the switch keeps a frame at all, and the destination address decides which network
cards keep their copy.

```play
show: next
say: >-
  Here's what the frame's fields decide when frames reach a switch and its hosts. Three hosts share one switch,
  with their addresses shortened to the last byte. First, a frame arrives at sw1 with one bit flipped by
  electrical noise. sw1 recomputes the CRC-32 over the frame, it doesn't match the Frame Check Sequence at
  the end, and sw1 drops the frame before it can spread. Next, pc1 sends a unicast frame to the address
  ending one two, which sw1 doesn't know yet, so sw1 floods it. The first bit of that address is zero, an
  individual address, so only the card that owns it keeps the frame. pc3 throws its copy away. Last, pc1
  sends an ARP request to the broadcast address, F F six times. The group bit is one and every bit is one,
  so sw1 floods it, and every card keeps its copy and hands it to its ARP code. So the Frame Check Sequence
  decides whether the switch keeps a frame at all, and the destination address decides which network cards
  keep their copy.
card: [{still: 0}, ~, 1, ~, 2, ~, ~, 3, ~, ~]
mark: [(none), [pc1, pc2, pc3], sw1, ~, pc1, pc2, pc3, pc1, [pc2, pc3], [sw1, pc2, pc3]]
```

```show
title: Which frames survive, and which cards keep them
text: Three hosts on one switch. Watch the Frame Check Sequence and the destination address at work.
simplifies: One switch and three frames, slowed down. Addresses are shortened to their last byte.
stage:
  nodes:
    pc1: {at: [60, 20], kind: host, label: "…:11"}
    pc2: {at: [60, 340], kind: host, label: "…:12"}
    sw1: {at: [280, 180], kind: switch}
    pc3: {at: [500, 180], kind: host, label: "…:13"}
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
  - text: "A globally unique unicast address"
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

Inside the switch sits a table that IEEE 802.1Q (§8.8) calls the **filtering database** (the term appears in the standard's Annex B on shared and independent VLAN learning). Engineers
also call it the **MAC address table** or **forwarding database (FDB)**. Each entry maps a VLAN and
a MAC address to a single egress (outgoing) port, plus an age timer and a type (dynamic or static).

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
   by a *source* frame within the **aging time** (IEEE 802.1Q §8.8.3 describes aging; IEEE 802.1D-1998 recommends a default of 300 seconds, per [RFC 4188](https://www.rfc-editor.org/rfc/rfc4188.html)).

```play
zoom: next
say: >-
  Inside every switch sits a table that maps addresses to ports. The standard calls it the filtering
  database; engineers also call it the MAC address table, or the forwarding database, the FDB. Each entry
  maps a VLAN and a MAC address to a single egress port, plus an age timer and a type, dynamic or static.
  When a valid frame enters on port P, the switch runs the same loop, in hardware, for every frame. Step
  one: learn from the source. The switch reads the frame's source MAC address, records that this VLAN and
  source MAC live behind port P, and resets that entry's age timer to zero. If the address was already
  listed on a different port, the switch overwrites the entry with port P at once: that's a MAC move. Step
  two: look up the destination MAC in the table. Step three: forward, filter or flood. A broadcast, an
  unknown unicast or an unregistered multicast is flooded: a copy goes out of every other active port in
  that VLAN, except port P. A known unicast on another port, Q, goes out of port Q only. And if the
  destination sits behind the same port P it arrived on, say two hosts behind a shared hub, the switch
  filters the frame, it drops it, so it doesn't echo back. Step four runs in the background: any dynamic
  entry that no source frame has refreshed within the aging time, 300 seconds by default, is deleted.
mark: [(none), ~, "Learn: record (VLAN, src MAC) → P, reset age timer", Frame arrives on port P, "Learn: record (VLAN, src MAC) → P, reset age timer", ~, ~, "Dest MAC type?", [Flood out all other ports in this VLAN, Filter (drop), Forward out port Q only], [Broadcast or unknown unicast, Flood out all other ports in this VLAN], [Known unicast on port Q, "Q == P?", Forward out port Q only], ["Q == P?", Filter (drop)], (none)]
```

```mermaid
flowchart TD
  A["Frame arrives on port P"] --> B["Learn: record (VLAN, src MAC) → P, reset age timer"]
  B --> C{"Dest MAC type?"}
  C -- "Broadcast or unknown unicast" --> D["Flood out all other ports in this VLAN"]
  C -- "Known unicast on port Q" --> E{"Q == P?"}
  E -- yes --> F["Filter (drop)"]
  E -- no --> G["Forward out port Q only"]
```

<details class="deeper"><summary>Going deeper: where the FDB lives, in hardware and in Linux</summary>

A hardware switch has very little time per lookup. Some arithmetic shows how little. A
minimum-size frame is 64 bytes, plus 8 bytes of preamble and a 12-byte gap: 84 bytes, or 672 bits,
on the wire. A 10 Gb/s port can deliver 10,000,000,000 / 672 ≈ 14.88 million of them a second
([IEEE 10G study group message](https://grouper.ieee.org/groups/802/3/10G_study/email/msg04906.html)). Two consequences follow for the FDB's size and for learning.

- **Capacity is limited.** How many entries fit depends on the model, and on some platforms on a
  template that sets how system resources are used: a Catalyst 9400's default Access template lists
  64K MAC entries ([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-14/configuration_guide/sys_mgmt/b_1714_sys_mgmt_9400_cg/configuring_sdm_templates.html)).
  The data sheet gives the figure. Until an address is in the table, frames to that host are
  flooded as unknown unicast, which is what a MAC-flooding attack exploits.

The Linux bridge keeps its FDB in a kernel table keyed by (MAC, VLAN) (net/bridge/br_private.h). Each entry records:

- the port;
- whether it is static (typed in, never ages) or dynamic (learned);
- when the bridge last *received* a frame from that MAC (this drives aging);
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

```play
show: next
say: >-
  Now step through a worked example on two switches. pc1, ending one one, sits on sw1's port 1, and sends
  its first ping to pc3, ending one three, on sw2's port 1. The switches are joined on port 3, and both
  tables start empty. pc1 doesn't know pc3's MAC address, so it first broadcasts an ARP request, from one
  one to the broadcast address. sw1 learns that one one lives behind port 1. It floods the broadcast out of
  port 2, to pc2, and port 3, to sw2. sw2 receives it on port 3, and learns one one behind port 3. To sw2,
  pc1 lives behind its uplink: one switch port can hold thousands of MAC addresses behind it. sw2 floods
  the broadcast on, to pc3 and pc4. pc3 sees its own IP address in the request; pc4 ignores it. pc3
  answers with a unicast ARP reply, from one three to one one. sw2 learns one three behind port 1, finds
  one one behind port 3, and forwards the reply there alone, with no flooding. sw1 learns one three behind
  port 3, and forwards the reply out of port 1 alone. Now notice what neither switch knows: where pc2 and
  pc4 are. They heard the broadcast, but never sent a frame. Receiving teaches a switch nothing; only
  transmitting does.
card: [{still: 0}, ~, ~, 1, ~, 2, ~, ~, 3, ~, 4, ~, 5, ~, ~, ~]
mark: [(none), [pc1, pc3], [sw1, sw2], pc1, sw1, [pc2, sw2], sw2, ~, [pc3, pc4], ~, pc3, sw2, sw1, [pc2, pc4], ~, ~]
```

```show
title: Two switches learn from one ARP exchange
text: pc1 pings pc3 for the first time. Both forwarding databases start empty.
simplifies: Only the ARP request and reply are shown, slowed down; the ping itself then follows known entries. Addresses are shortened to their last byte.
stage:
  nodes:
    pc1: {at: [40, 30], kind: host, label: "…:11"}
    pc2: {at: [40, 290], kind: host, label: "…:12"}
    sw1: {at: [170, 160], kind: switch}
    sw2: {at: [330, 160], kind: switch}
    pc3: {at: [460, 30], kind: host, label: "…:13"}
    pc4: {at: [460, 290], kind: host, label: "…:14"}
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

The same thing happens when a router's ARP cache outlives a switch's MAC aging
timer. Cisco IOS defaults to 4 hours for ARP entries ([Cisco](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr_arp/configuration/xe-16-9/arp-xe-16-9-book/arp-config-arp.html)); the aging timer here is 300 seconds.

The switch forgets a quiet server, but the router still remembers its MAC. The
router keeps sending frames without a new ARP request, and the switch floods them for hours.

Operators fix silent receivers with a **static** FDB entry (which never ages out), or by keeping
ARP timers shorter than the MAC aging time.

This card plays the ARP-versus-aging problem: the router remembers a quiet server, the switch has
forgotten it.

```play
show: next
say: >-
  Learning only from source addresses has a catch. If a host only receives traffic, like a syslog
  collector or a passive sensor, switches never learn its MAC address. Every unicast frame sent to it is
  flooded to every port in the VLAN, wasting bandwidth and leaking the data to every other host's network
  card. The same thing happens when a router's ARP cache outlives the switch's MAC aging timer. Here, r1's
  ARP cache keeps the syslog collector's MAC for 4 hours, while sw1 ages entries after 300 seconds. srv
  only receives syslog messages, and never sends. After 300 seconds with no frame from srv, sw1 ages its
  entry out, but r1's ARP entry still has hours to run. So r1 sends the next message straight to srv's
  MAC, with no new ARP request. sw1 has no entry for that MAC, so it floods the frame, and pc2 receives a
  copy of every log message. srv never replies, so sw1 never relearns it, and the flooding goes on for
  hours. Operators fix a silent receiver with a static FDB entry, which never ages out, or by keeping ARP
  timers shorter than the MAC aging time. Now the lookup finds srv, and each message goes out of srv's
  port alone.
card: [{still: 0}, ~, ~, ~, ~, ~, 1, 2, ~, ~, 3, 4]
mark: [(none), srv, pc2, [r1, sw1], ["srv's MAC", dynamic], srv, "srv's MAC", r1, pc2, srv, sw1, [static, srv]]
```

```show
title: A quiet server, a forgetful switch and a router with a long memory
text: r1's ARP cache keeps srv's MAC for 4 hours; sw1 ages entries after 300 seconds.
simplifies: One switch, slowed down. The 300-second wait passes in a single step, and the static entry is the operator's fix.
stage:
  nodes:
    r1: {at: [40, 160], label: router}
    sw1: {at: [200, 160], kind: switch}
    srv: {at: [330, 30], kind: host, label: syslog collector}
    pc2: {at: [330, 290], kind: host}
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
per VLAN (Independent VLAN Learning, IEEE 802.1Q §8.8; see the [Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf)). A frame in VLAN 10 can only be
forwarded or flooded to other ports that belong to VLAN 10; broadcasts stop dead at the VLAN
boundary.

The spanning tree lesson shows a later idea, the Multiple Spanning Tree Protocol (IEEE 802.1s), which lets
VLANs use different spanning trees and so potentially different paths ([IEEE 802.1s](https://www.ieee802.org/1/pages/802.1s.html)).

Ports come in two roles:

- **Access port:** connects to an end host (a PC, printer or server). It belongs to one VLAN. The
  host sends and receives ordinary untagged Ethernet frames and has no idea VLANs exist. On
  ingress (as a frame arrives), the switch classifies untagged frames into the port's **Port VLAN Identifier (PVID)**.
  On egress (as it leaves), the switch sends frames out untagged.
- **Trunk port:** connects two switches, or a switch to a router or hypervisor. It carries many
  VLANs over a single cable by inserting a 4-byte **802.1Q tag** into the Ethernet header right
  after the source MAC address.

Watch one switch keep two VLANs apart, with a separate FDB for each, and a trunk carry both.

```play
show: next
say: >-
  Every port that receives a switch's floods belongs to the same broadcast domain. Putting an entire
  company in one broadcast domain creates two problems. Broadcast chatter, like ARP and DHCP, hits every
  host. And any host can sniff flooded traffic, or spoof addresses across departments. A virtual LAN, a
  VLAN, partitions one physical switch into several independent broadcast domains. Internally, the switch
  tags every frame with a 12-bit VLAN Identifier, the VID, and keeps a separate forwarding database per
  VLAN. A frame in VLAN 10 can only be forwarded or flooded to other ports in VLAN 10; broadcasts stop dead
  at the VLAN boundary. Ports come in two roles. An access port connects an end host, like a PC, a printer
  or a server, and belongs to one VLAN. The host sends and receives ordinary untagged frames, and has no
  idea VLANs exist. On the way in, the switch puts untagged frames into the port's own VLAN, its Port VLAN
  Identifier, or PVID. A trunk port connects two switches, or a switch to a router or a hypervisor. It
  carries many VLANs over one cable by inserting a 4-byte 802.1Q tag into the Ethernet header, right after
  the source MAC address. Here, Sales is VLAN 10 and Engineering is VLAN 20, on two switches joined by a
  trunk. pc2, in Engineering, broadcasts an ARP request. It sends an ordinary untagged frame, and sw1
  classifies it into port 2's PVID, VLAN 20. The only other VLAN 20 port on sw1 is the trunk, so the
  broadcast goes out tagged, with Tag Protocol Identifier eight one zero zero, and VID 20. pc1 is in VLAN
  10, and gets nothing. sw2 reads VID 20, and learns pc2 in its VLAN 20 table only. It removes the tag and
  floods the broadcast out of port 2, its one VLAN 20 access port. pc3, in Sales, is never offered it.
card: [{still: 0}, ~, ~, ~, ~, ~, ~, ~, ~, ~, ~, ~, ~, ~, 1, ~, 2, ~, 3, ~, ~]
mark: [(none), ~, [pc1, pc2, pc3, pc4], ~, [sw1, sw2], VLAN and MAC, "PVID 10", (none), ["PVID 10", "PVID 20"], [pc1, pc2, pc3, pc4], ["PVID 10", "PVID 20"], ["tagged 10,20", trunk], ~, [Sales, Engineering], pc2, "PVID 20", "tagged 10,20", pc1, sw2, pc4, pc3]
```

```show
title: VLAN 10 and VLAN 20 share two switches but not their broadcasts
text: Sales (VLAN 10) and Engineering (VLAN 20) on sw1 and sw2, joined by an 802.1Q trunk.
simplifies: Two switches and one broadcast, slowed down. The trunk carries both VLANs; the native VLAN is left out here.
stage:
  nodes:
    pc1: {at: [40, 20], kind: host, label: "Sales"}
    pc2: {at: [40, 340], kind: host, label: "Engineering"}
    sw1: {at: [180, 180], kind: switch}
    sw2: {at: [420, 180], kind: switch}
    pc3: {at: [560, 20], kind: host, label: "Sales"}
    pc4: {at: [560, 340], kind: host, label: "Engineering"}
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

Each field of the 4-byte tag (IEEE 802.1Q, Clause 9) has a specific job:

```play
zoom: next
say: >-
  Now open up that 4-byte tag. It has four fields, each with a specific job. First, the Tag Protocol
  Identifier, the TPID: 16 bits, always eight one zero zero for an 802.1Q customer tag. It tells the
  receiver that the next 2 bytes are a VLAN tag, not the EtherType. Next, the Priority Code Point, PCP: 3
  bits of Layer 2 class of service, from 0 to 7, where 0 is best effort. Then the Drop
  Eligible Indicator, DEI: 1 bit that marks frames that may be dropped first under congestion. Last, the
  VLAN Identifier, the VID: 12 bits that name the VLAN, from 1 to 4094. A VID of 0 means priority-tagged
  with no VLAN, and 4095 is reserved.
mark: [(none), [TPID (Tag Protocol Identifier), PCP (Priority Code Point), DEI (Drop Eligible Indicator), VID (VLAN Identifier)], [TPID (Tag Protocol Identifier), 16 bits], ~, [PCP (Priority Code Point), 3 bits], [DEI (Drop Eligible Indicator), 1 bit], [VID (VLAN Identifier), 12 bits], ~]
```

| Field | Size | Purpose | Worked example (VLAN 20) |
|---|---|---|---|
| **TPID** (Tag Protocol Identifier) | 16 bits | Always `0x8100` for an 802.1Q customer tag; tells the receiver "the next 2 bytes are a VLAN tag, not the EtherType" | `0x8100` |
| **PCP** (Priority Code Point) | 3 bits | Layer 2 class of service (`0`–`7`; the example below uses `0`, and a value such as `5` selects another class; [Wireshark](https://wiki.wireshark.org/VLAN)) | `0` (`000`) |
| **DEI** (Drop Eligible Indicator) | 1 bit | Marks frames that may be dropped first under congestion (formerly Canonical Format Indicator (CFI)) | `0` |
| **VID** (VLAN Identifier) | 12 bits | Names the VLAN (`1`–`4094`; `0` means priority-tagged with no VLAN, `4095` / `0xfff` is reserved) | `20` (`0x014`) |

```play
zoom: next
say: >-
  Here is the tag carrying VLAN 20, with default priority. The TPID is eight one zero zero. PCP and DEI are
  both 0. And the VID is 20, which is zero one four in hexadecimal. Together, PCP, DEI and VID form the
  16-bit Tag Control Information, the TCI. So on the wire, the 4-byte tag reads eight one, zero zero, zero
  zero, one four, followed straight away by the original EtherType, for example zero eight zero zero for
  IPv4. Those 4 extra bytes raise the largest standard Ethernet frame from 1,518 bytes, a 14-byte header, a
  1,500-byte payload and a 4-byte FCS, to 1,522 bytes.
mark: [VID, TPID, [PCP, a], VID, [PCP, a, VID], [TPID, PCP, a, VID], (none)]
```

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

Together, PCP, DEI and VID form the 16-bit **Tag Control Information (TCI)** (the Linux kernel keeps these 16 bits in a field called vlan_tci).

For VLAN 20 with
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
| trunk carrying 10 and 20, no native | 10, 20 | none | none: the port admits only tagged frames, so untagged ones are dropped |

The Linux bridge has exactly these settings per port and VLAN (it calls them `pvid` and
`untagged`). It only applies them once VLAN filtering is switched on for the bridge. Without it, a
Linux bridge ignores tags and forwards every frame as if there were one VLAN. SR Linux expresses
the same thing with subinterfaces: one per VLAN on a port, each tagged with a VLAN ID or marked
untagged ([Nokia SR Linux subinterfaces](https://documentation.nokia.com/srlinux/26-3/books/interfaces/subinterfaces.html)).

</details>

### The native VLAN and what goes wrong when ends disagree

A trunk may carry one VLAN **untagged**: its **native VLAN** (the trunk port's PVID). If a switch
sends a frame from its native VLAN across the trunk, it strips the 802.1Q tag. If an untagged
frame arrives on the trunk, the switch assigns it to its own native VLAN. On Cisco switches, VLAN 1
is the default native VLAN ([Cisco Catalyst 9300 VLAN trunks guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-9/configuration_guide/vlan/b_179_vlan_9300_cg/configuring_vlan_trunks.html)).

Because an untagged frame carries no VLAN number, both ends of a trunk *must* agree on the native
VLAN. If `sw2` sets VLAN 20 as native while `sw1` keeps VLAN 1 as native, `sw2` strips the tag
from Engineering's frames, and `sw1` files those untagged frames into VLAN 1. Engineering traffic
silently leaks into VLAN 1 and replies never return.

Worse, a native VLAN shared with user access ports enables **double-tagging VLAN hopping**. An
attacker in the native VLAN crafts a frame with *two* 802.1Q tags: the outer tag matches the native
VLAN, and the inner tag names a victim VLAN (say VLAN 20).

The first switch strips the outer tag
because it matches the trunk's native VLAN, then forwards the remaining single-tagged frame across
the trunk. The far switch sees tag 20 and delivers the frame straight into VLAN 20. The traffic goes one
way only, and the attacker must know the native VLAN ID.

Cisco's guidance is to set the native VLAN to an
obscure ID that carries no real traffic, to disable trunking on host-facing ports, and to prune
unneeded VLANs from trunks ([Cisco campus design guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html)). Here that means a dedicated, unused
VLAN ID (such as VLAN 99) with no access ports anywhere.

Two cards on the native VLAN: first two ends that disagree, then an attacker who abuses a native VLAN
shared with access ports.

```play
show: next
say: >-
  A trunk may carry one VLAN untagged: its native VLAN. Frames from the native VLAN cross the trunk with no
  tag, and an untagged frame arriving on a trunk goes into the switch's own native VLAN. On Cisco switches,
  VLAN 1 is the default native VLAN. Because an untagged frame carries no VLAN number, both ends of a trunk
  must agree on the native VLAN. Here they don't: sw1's trunk port has native VLAN 1, and sw2's has native
  VLAN 20. pc2, in VLAN 20, broadcasts an ARP request. VLAN 20 is sw2's native VLAN, so sw2 sends the frame
  across the trunk untagged. sw1 sees no tag, and files the frame into its own native VLAN, VLAN 1. It
  floods it to pc5, in VLAN 1, while pc6, the real VLAN 20 host on sw1, never hears it. Engineering's
  traffic has leaked into VLAN 1, and replies never return. The link stays up, so nothing raises an alarm
  either.
card: [{still: 0}, ~, ~, ~, ~, 1, ~, 2, ~, 3, ~]
mark: [trunk, ~, "native 1", ["native 1", "native 20"], ~, pc2, "native 20", "native 1", [pc5, pc6], "VLAN 20 · silent", trunk]
```

```show
title: Native VLAN 1 meets native VLAN 20
text: sw1's trunk port has native VLAN 1; sw2's has native VLAN 20.
simplifies: Two switches and one broadcast, slowed down.
stage:
  nodes:
    sw1: {at: [180, 165], kind: switch}
    sw2: {at: [420, 165], kind: switch}
    pc2: {at: [420, 330], kind: host, label: "Engineering, VLAN 20"}
    pc5: {at: [40, 30], kind: host, label: "VLAN 1"}
    pc6: {at: [40, 300], kind: host, label: "VLAN 20"}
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

```play
show: next
say: >-
  A native VLAN shared with user access ports opens a worse hole, called double-tagging VLAN hopping. Here
  an attacker sits on an access port in VLAN 1, which is also the trunk's native VLAN. The attacker builds a
  frame with two 802.1Q tags: an outer tag that matches the native VLAN, VLAN 1, and an inner tag that
  names a victim VLAN, VLAN 20. VLAN 1 is the trunk's native VLAN, so sw1 sends the frame across untagged,
  which strips the outer tag. The inner tag, VID 20, is now the only one. sw2 reads tag 20 and delivers the
  frame into VLAN 20, reaching pc4 without passing any router. The defense is simple. Set every trunk's
  native VLAN to a dedicated, unused VLAN, such as VLAN 99, that has no access ports anywhere, and prune
  VLAN 1 from trunks. Then no user port is ever in the native VLAN, the outer tag is never stripped, and the
  trick fails.
card: [{still: 0}, ~, 1, 2, ~, 3, 4, ~, ~]
mark: [(none), mal, ~, "native 1", ~, pc4, (none), "native 99", ~]
```

```show
title: Double tagging hops into VLAN 20
text: mal sits on an access port in VLAN 1, which is also the trunk's native VLAN. pc4 is in VLAN 20 on sw2.
simplifies: Two switches, one frame, slowed down. The attack is one-way; replies can't come back the same way.
stage:
  nodes:
    mal: {at: [40, 220], kind: host, label: "attacker, VLAN 1"}
    sw1: {at: [160, 60], kind: switch}
    sw2: {at: [360, 60], kind: switch}
    pc4: {at: [480, 220], kind: host, label: "victim, VLAN 20"}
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
    why: "802.1Q has no encryption. The defense works by removing the condition the attack depends on, not by protecting the frames."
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

```play
zoom: next
say: >-
  Each VLAN is an independent LAN with its own IP subnet: here VLAN 10 is 192.168.10.0/24, and VLAN 20 is
  192.168.20.0/24. So a switch can't bridge a frame from VLAN 10 into VLAN 20. When pc1, at 192.168.10.11,
  sends to pc2, at 192.168.20.12, it checks its subnet mask. It sees that pc2's address is outside its own
  subnet, far away, so it looks up its default gateway, 192.168.10.1. pc1 ARPs for the gateway inside VLAN
  10. It puts the gateway's MAC address as the Ethernet destination, but keeps pc2's address as the IP
  destination. When the router receives that frame, it does the core Layer 3 job, in four steps. It strips
  the incoming Ethernet header, and the 802.1Q tag if there is one. It looks up 192.168.20.12 in its routing
  table, and finds the egress interface for VLAN 20. It decrements the IP Time to Live, the TTL, by 1, and
  recomputes the IPv4 header checksum. And it wraps the packet in a brand-new Ethernet header: the source
  MAC is its own egress interface's, and the destination MAC is pc2's, found by ARP in VLAN 20. The IP
  addresses stay the same end to end; the MAC addresses are rewritten at every routed hop.
mark: [["pc1 (.10.11)", "pc2 (.20.12)"], "sw1 (switch)", "pc1 (.10.11)", "Gateway (.10.1 / .20.1)", ~, "Src MAC pc1, Dst MAC gw · IP .10.11→.20.12 · TTL 64", ["VLAN 10 (tagged on trunk)", "Strip L2, route to VLAN 20,"], "Strip L2, route to VLAN 20,", ~, "TTL 64→63, rewrite MACs", ["VLAN 20 (tagged on trunk)", "Src MAC gw, Dst MAC pc2 · IP .10.11→.20.12 · TTL 63"], ["Src MAC pc1, Dst MAC gw · IP .10.11→.20.12 · TTL 64", "Src MAC gw, Dst MAC pc2 · IP .10.11→.20.12 · TTL 63"]]
```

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

```play
show: next
say: >-
  Now step through the same packet with its headers in a table, and watch which fields change at r1, and
  which never change. pc1 already knows the gateway's MAC address, and r1 already knows pc2's. pc1 sees that
  192.168.20.12 is outside its subnet, so the frame's destination MAC is the gateway's, while the IP
  destination stays pc2. sw1 forwards it up the trunk, adding an 802.1Q tag for VLAN 10. Nothing else
  changes; a switch doesn't touch the IP packet. r1 strips the Ethernet header and the tag, looks up
  192.168.20.12, and finds VLAN 20. It lowers the TTL to 63, and writes a brand-new Ethernet header: source
  its own MAC, destination pc2. sw1 removes the tag, and delivers the frame out of pc2's access port. The IP
  addresses never changed; the MAC addresses changed once, at the router.
card: [{still: 0}, ~, 1, 2, ~, 3, ~, 4, ~]
mark: [(none), [pc1, r1], pc1, sw1, "pc1 · sw1", r1, ~, [sw1, pc2], ".10.11 · .20.12"]
```

```show
title: The headers of one routed packet, hop by hop
text: pc1 (192.168.10.11, VLAN 10) pings pc2 (192.168.20.12, VLAN 20) through r1 on a trunk.
simplifies: One switch, one router and one packet, slowed down. pc1 already knows the gateway's MAC address and r1 already knows pc2's.
stage:
  nodes:
    pc1: {at: [40, 20], kind: host, label: ".10.11"}
    pc2: {at: [40, 300], kind: host, label: ".20.12"}
    sw1: {at: [200, 160], kind: switch}
    r1: {at: [380, 160], label: ".10.1 and .20.1"}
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
  first ping across VLANs can be slow. The gateway holds the packet (or drops it) while it
  resolves the next hop.
- **TTL and checksum.** It lowers the TTL by one and recomputes the IPv4 header checksum, because
  the TTL is inside the checksummed header. A packet whose TTL reaches 0 is dropped, and an Internet
  Control Message Protocol (ICMP) Time Exceeded message is sent back
  ([RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)), which is what `traceroute`
  relies on.
- **MTU.** The egress VLAN's Maximum Transmission Unit (MTU) may be smaller than the packet. Then the
  gateway fragments it. If the Don't Fragment bit is set, it drops the packet and sends ICMP
  "Fragmentation Needed" instead. A switch has no IP layer, so it can do neither.
- **Redirects.** A packet may arrive and leave by the same interface, which is possible when two
  subnets share one VLAN. Then the router may send an ICMP Redirect telling the host about a better
  next hop ([RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2)).

On a router on a stick, every one of these happens on the router, once per packet. Depending on the
model, that is in software on its CPU or in a hardware forwarding chip.
With IRB, the same work happens inside the switch.

How fast either goes depends on the platform,
whether forwarding is in hardware or software, packet sizes and the features turned on. The
vendor's data sheet or your own measurement gives the number.

</details>

### Three ways to connect the router

```play
zoom: next
say: >-
  There are three ways to connect the router. The first is one cable per VLAN: the router has a physical
  port plugged into an access port in each VLAN. That's simple, but it burns two physical ports per VLAN,
  which is impossible at scale. The second is router on a stick: one trunk cable carries all the VLANs, and
  the router splits its physical port into logical subinterfaces, one per VLAN tag. That saves ports, but
  every inter-VLAN packet crosses the single cable twice, which is called hairpinning, so routed traffic
  shares one link and the router's forwarding capacity. The third is a Layer 3 switch, with IRB or SVI
  interfaces: Integrated Routing and Bridging, or Switched Virtual Interfaces. These virtual routed
  interfaces sit inside the switch itself, linking each VLAN's bridge table to the switch's internal routing
  table. It routes inside the switch with no external hairpin cable, though how fast depends on the model,
  and it concentrates Layer 2 and Layer 3 fate in one box.
mark: [[One cable per VLAN, Router on a stick, IRB / Switched Virtual Interface (SVI) — Layer 3 switch], [One cable per VLAN, Router has a physical port plugged into an access port in each VLAN], "Simple, but burns two physical ports per VLAN — impossible at scale", [Router on a stick, "One trunk cable carries all VLANs; the router splits its physical port into logical subinterfaces (one per VLAN tag)"], "Saves ports, but every inter-VLAN packet crosses the single cable twice (hairpinning), so routed traffic shares one link and the router's forwarding capacity", IRB / Switched Virtual Interface (SVI) — Layer 3 switch, "Virtual routed interfaces, called IRB or SVI, sit inside the switch itself, linking each VLAN's bridge table to the switch's internal routing table", "Routes inside the switch with no external hairpin cable (how fast depends on the model, and whether it routes in hardware); concentrates Layer 2 and Layer 3 fate in one box"]
```

| Design | How it works | Trade-off |
|---|---|---|
| **One cable per VLAN** | Router has a physical port plugged into an access port in each VLAN | Simple, but burns two physical ports per VLAN — impossible at scale |
| **Router on a stick** | One trunk cable carries all VLANs; the router splits its physical port into logical **subinterfaces** (one per VLAN tag) | Saves ports, but every inter-VLAN packet crosses the single cable twice (hairpinning), so routed traffic shares one link and the router's forwarding capacity |
| **IRB / Switched Virtual Interface (SVI) — Layer 3 switch** | Virtual routed interfaces, called **IRB** or **SVI**, sit inside the switch itself, linking each VLAN's bridge table to the switch's internal routing table | Routes inside the switch with no external hairpin cable (how fast depends on the model, and whether it routes in hardware); concentrates Layer 2 and Layer 3 fate in one box |

The same packet with an IRB interface instead: the router lives inside sw1, so there is no cable to
cross twice.

```play
show: next
say: >-
  Here's the same packet routed inside the switch. sw1 has an IRB interface in each VLAN, holding the
  gateway addresses 192.168.10.1 and 192.168.20.1. pc1 sends the ping to its gateway's MAC, which is now the
  IRB interface for VLAN 10 inside sw1. The VLAN 10 bridge table hands the frame to that interface. sw1's
  routing table finds 192.168.20.0/24 on the VLAN 20 IRB interface. sw1 lowers the TTL, writes a new
  Ethernet header, and bridges the frame out of pc2's access port. No packet crossed an external cable
  twice.
card: [{still: 0}, ~, 1, ~, 2, ~, ~]
mark: [sw1, ["irb .10.1", "irb .20.1"], [pc1, "irb .10.1"], "irb .10.1", "irb .20.1", pc2, (none)]
```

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

```play
zoom: next
say: >-
  Here's a forwarding database in a running lab. In the MAC learning lab, two Linux bridges, sw1 and sw2,
  connect four PCs. After pc1 pings pc3, the command `bridge fdb show` lists sw2's table. Each line is one
  MAC address and the port it sits on. The learned entries are the ones without the word permanent. pc1,
  ending one one, sits on eth3, the link to sw1, because pc1's frames arrive through sw1. pc3, ending one
  three, sits on its access port, eth1. A third learned entry on eth3 is sw1's own bridge address: sw1
  sends a few frames of its own too. The permanent lines are sw2's own port addresses, which never age out,
  and the multicast groups that the bridge listens to itself.
mark: [(none), ~, "bridge fdb show br br0", (none), ["02:00:00:00:00:11 dev eth3 master br0", "02:00:00:00:00:13 dev eth1 master br0", "aa:c1:ab:39:63:54 dev eth3 master br0"], "02:00:00:00:00:11 dev eth3 master br0", "02:00:00:00:00:13 dev eth1 master br0", "aa:c1:ab:39:63:54 dev eth3 master br0", [permanent, "33:33:00:00:00:01", "01:00:5e:00:00:6a"]]
```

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
sw1, and pc3 (`02:00:00:00:00:13`) on its access port `eth1`.

A third learned entry on `eth3`,
`aa:c1:ab:39:63:54`, is sw1's own bridge address: sw1 sends a few frames of its own too. The
`permanent` lines are sw2's own port addresses, which never age out, and some multicast group addresses
(`33:33:...`, `01:00:5e:...`).

In `switching-vlans-trunks`, the same bridges are VLAN-aware, and `bridge vlan show` on sw2 lists
each port's VLANs with the flags from the three port rules above (`PVID`, `Egress Untagged`):

```play
zoom: next
say: >-
  In the VLANs and trunks lab, the same bridges are VLAN-aware, and the bridge VLAN show command on sw2
  lists each port's VLANs. The access ports each carry one VLAN, marked PVID and Egress Untagged. PVID means
  untagged frames arriving here join this VLAN, and Egress Untagged means frames leave without a tag. So
  eth1 is in VLAN 10, and eth2 is in VLAN 20. The trunk, eth3, lists 10 and 20 with no flags, so frames of
  those VLANs cross it tagged. It also still carries VLAN 1 as its untagged native VLAN. That's the default
  every port gets when the bridge turns on VLAN filtering, and the lab's trunk task only added 10 and 20.
  Last, br0 is the bridge's own port toward the switch itself.
mark: [bridge vlan show, [10 PVID Egress Untagged, 20 PVID Egress Untagged], PVID Egress Untagged, [eth1, eth2], [eth3, "                  10", "                  20"], "eth3              1 PVID Egress Untagged", ~, br0]
```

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
and `Egress Untagged` (frames leave without a tag): `eth1` is in VLAN 10, `eth2` in VLAN 20.

The trunk
`eth3` lists 10 and 20 with no flags, so frames of those VLANs cross it tagged. It also still carries
VLAN 1 as its untagged native VLAN. That is the default every port gets when the bridge turns on VLAN
filtering, and the lab's trunk task only added 10 and 20. `br0` is the bridge's own port towards the
switch itself.

## Summary

- A switch learns from the source MAC address of each frame and looks up the destination MAC address, always within the frame's VLAN.
- It forwards a known unicast out of one port, filters a frame whose destination is behind the port it came from, and floods broadcasts, unknown unicasts and unregistered multicasts.
- Entries that no source frame refreshes age out. A host that only receives is never learned, so its frames are flooded every time.
- If a router's ARP entry outlives the switch's MAC entry, the router keeps sending to a quiet host and the switch floods those frames.
- An 802.1Q tag is 4 bytes inserted after the source MAC address. Its 12-bit VLAN Identifier names the VLAN, and it raises the largest standard frame from 1,518 to 1,522 bytes.
- Access ports send and receive untagged frames in one VLAN. Trunks carry many VLANs tagged, and at most one, the native VLAN, untagged.
- Both ends of a trunk must agree on the native VLAN, and no access port should use it: a mismatch leaks frames between VLANs, and a shared native VLAN allows double-tagging.
- A router between VLANs keeps the IP addresses, lowers the TTL by one and writes a new Ethernet header. Router on a stick crosses the trunk twice; an IRB interface routes inside the switch.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Frame Check Sequence (FCS) | a 4-byte checksum at the end of a frame; a frame that fails it is discarded | Inside an Ethernet frame |
| Forwarding database (FDB) | the table that maps a VLAN and a MAC address to one outgoing port; also called the MAC address table | The forwarding database: learn, lookup, flood, age |
| Unknown unicast | a frame to one host whose address is not in the FDB, so the switch floods it | The forwarding database: learn, lookup, flood, age |
| MAC move | a known source address arrives on a different port, and the switch overwrites the entry | The forwarding database: learn, lookup, flood, age |
| Broadcast domain | every port that receives a switch's floods | Virtual LANs and the 802.1Q tag |
| Port VLAN Identifier (PVID) | the VLAN a port gives to untagged frames that arrive | Virtual LANs and the 802.1Q tag |
| VLAN Identifier (VID) | the 12-bit field of the tag that names the VLAN | Virtual LANs and the 802.1Q tag |
| Native VLAN | the one VLAN a trunk may carry untagged; the trunk port's PVID | The native VLAN and what goes wrong when ends disagree |
| Double-tagging | an attack that hides a victim VLAN's tag behind an outer tag matching the native VLAN | The native VLAN and what goes wrong when ends disagree |
| Router on a stick | one trunk to a router whose port is split into one subinterface per VLAN | Three ways to connect the router |
| Integrated Routing and Bridging (IRB) | a virtual routed interface inside the switch, also called SVI | Three ways to connect the router |

## Check your understanding

1. A switch receives a unicast frame on port 2 whose source MAC is `02:00:00:00:00:11` and whose
   destination MAC is `02:00:00:00:00:99` (not in the FDB). What two actions does the switch take?

   <details class="deeper"><summary>Answer</summary>

   First, it learns `02:00:00:00:00:11 -> port 2` (or refreshes its timer). Second, because the
   destination is unknown unicast, it floods the frame out of every other active port in that VLAN
   except port 2.

   </details>

2. Why can a router's long ARP timeout (4 hours on Cisco IOS) cause continuous unknown unicast flooding on a
   switch whose MAC aging time is 5 minutes?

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
  learning, unknown unicast flooding, static entries and aging timers on live Linux bridges.
- `switching-vlans-access`, `switching-vlans-trunks`, `switching-vlans-native`: configuring access
  ports, capturing 802.1Q tags on a trunk, breaking the native VLAN and securing it with an unused
  VLAN ID.
- `switching-inter-vlan-routing-gateway`, `switching-inter-vlan-routing-router-on-a-stick`,
  `switching-inter-vlan-routing-irb`: adding host gateways, building 802.1Q router subinterfaces,
  and moving inter-VLAN routing into Nokia SR Linux IRB interfaces.
- `switching-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Yogen K. Dalal and Robert S. Printis, ["48-bit Absolute Internet and Ethernet Host Numbers"](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/xerox/parc/techReports/OPD-T8101_48-Bit_Absolute_Internet_and_Ethernet_Host_Numbers.pdf), Xerox OPD-T8101 (Seventh Data Communications Symposium) 1981: 1,024 hosts per Ethernet, the "why 48 bits" question, Xerox's research internet (over 1,200 hosts, 35 Experimental Ethernets, 30 routers, 8-bit addresses), the cost of network-specific numbers, unique numbers for all time, blocks of 2²⁴ per manufacturer, the multicast bit and broadcast, why 48 rather than 32 bits (Inside an Ethernet frame; Going deeper: the 48-bit paper)
- [Linux bridge documentation](https://docs.kernel.org/networking/bridge.html): IEEE 802.1Q-2022, Bridges and Bridged Networks, as the standard for bridges (Introduction)
- [Linux kernel `net/bridge/br_fdb.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): the bridge FDB, keyed by (MAC, VLAN) in br_private.h, with `updated` and `used` times (Going deeper: where the FDB lives)
- [IEEE 802.1 working group, conformance proposal (bg-pelissier-conformanceproposal-0611)](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf): Enable Ingress Filtering is 802.1Q §8.6.2 (Going deeper: three rules)
- [ip-link(8), `vlan_filtering`](https://man7.org/linux/man-pages/man8/ip-link.8.html): with filtering off the bridge ignores VLAN tags (Going deeper: three rules)
- [RFC 1812 §5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2): the router's forwarding walk-through (Going deeper: the gateway)
- [IT History Society, W. David Sincoskie](https://www.ithistory.org/node/31201): moved to the newly formed Bellcore in 1984; credited as the inventor of the VLAN (Introduction)
- [IEEE 802.1Q-1998 catalog page](https://standards.ieee.org/standard/802_1Q-1998.html): published March 1999, the first edition; [IEEE 802.1s](https://www.ieee802.org/1/pages/802.1s.html): multiple spanning trees for VLAN bridges (Virtual LANs and the 802.1Q tag; Introduction)
- [IEEE 802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf): shared and independent VLAN learning, filtering identifiers (The forwarding database)
- [RFC 7042 §2.1](https://www.rfc-editor.org/rfc/rfc7042.html): the Group and Local bits of a MAC address (Inside an Ethernet frame)
- [RFC 4188](https://www.rfc-editor.org/rfc/rfc4188.html): 802.1D-1998 recommends a 300 s aging time (The forwarding database)
- [Wireshark Ethernet page](https://wiki.wireshark.org/Ethernet) and [Wireshark VLAN page](https://wiki.wireshark.org/VLAN): CRC and frame check sequence; tag fields (Inside an Ethernet frame; the 802.1Q tag)
- [IEEE 802.3 10G study group message](https://grouper.ieee.org/groups/802/3/10G_study/email/msg04906.html): 64 + 8 + 12 = 84 bytes = 672 bits, 14.881 million frames per second (Going deeper: where the FDB lives)
- [Cisco Nexus 9000 CRC tracing](https://www.cisco.com/c/en/us/support/docs/switches/nexus-9000-series-switches/216239-nexus-9000-cloud-scale-asic-crc-identifi.html): store-and-forward checks the FCS before forwarding (Inside an Ethernet frame)
- [Cisco Catalyst 9400 SDM templates](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-14/configuration_guide/sys_mgmt/b_1714_sys_mgmt_9400_cg/configuring_sdm_templates.html): templates set resource allocation; Access template lists 64K MAC entries (Going deeper: where the FDB lives)
- [Cisco ARP configuration guide](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr_arp/configuration/xe-16-9/arp-xe-16-9-book/arp-config-arp.html): ARP cache timeout default 14400 s (4 hours) (What goes wrong)
- [Cisco Catalyst 9300 VLAN trunks configuration guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-9/configuration_guide/vlan/b_179_vlan_9300_cg/configuring_vlan_trunks.html): the native VLAN is VLAN 1 by default; untagged traffic on a trunk goes to the native VLAN.
- [Cisco Campus Network for High Availability Design Guide](https://cisco.com/c/en/us/td/docs/solutions/Enterprise/Campus/HA_campus_DG/hacampusdg.html): double 802.1Q tagging, one-way traffic, unused native VLAN, no trunking on host ports (The native VLAN)
- [Nokia SR Linux subinterfaces](https://documentation.nokia.com/srlinux/26-3/books/interfaces/subinterfaces.html): VLAN-tagged and untagged subinterfaces (Going deeper: three rules)
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1) and [§5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2): TTL decrement and ICMP Time Exceeded; ICMP Redirect (Going deeper: the gateway)
