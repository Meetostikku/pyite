# Ethernet forwarding, VLANs and inter-VLAN routing

An Ethernet switch moves frames between hosts on a local area network (LAN) without changing the
Internet Protocol (IP) packet inside. That sounds simple until a network has hundreds of hosts,
dozens of departments and multiple switches. This lesson explains the full mechanism behind the
first three lab series: how a switch builds and ages its forwarding table, how Institute of
Electrical and Electronics Engineers (IEEE) 802.1Q virtual LANs (VLANs) slice one physical switch
into many logical ones, and how a router or an Integrated Routing and Bridging (IRB) interface
connects those VLANs back together.

## Inside an Ethernet frame

Every frame arriving at a switch port is an Ethernet II frame. Before the switch looks at anything
else, it reads the first 14 bytes: a 6-byte destination Media Access Control (MAC) address, a
6-byte source MAC address and a 2-byte EtherType that names the payload inside (such as `0x0800`
for IPv4, `0x0806` for the Address Resolution Protocol (ARP), or `0x86dd` for IPv6). At the very
end sits a 4-byte Frame Check Sequence (FCS), a checksum the switch verifies so corrupted frames are
dropped before they pollute the network.

```figure
type: header
title: Ethernet II frame (IEEE 802.3)
fields:
  - {name: Destination MAC, short: Dst MAC, bits: 48, about: "6-byte MAC address of the next-hop receiver (or ff:ff:ff:ff:ff:ff for broadcast)"}
  - {name: Source MAC, short: Src MAC, bits: 48, highlight: true, about: "6-byte MAC address of the sender; switches learn from this field"}
  - {name: EtherType, bits: 16, about: "Identifies the payload protocol (e.g. 0x0800 IPv4, 0x0806 ARP, 0x86dd IPv6)"}
  - {name: Payload, bytes: "46-1500", about: "Upper-layer packet (padded to 46 bytes minimum)"}
  - {name: Frame Check Sequence, short: FCS, bits: 32, about: "CRC-32 checksum used to detect corrupted frames"}
```

A MAC address is 48 bits written as six pairs of hexadecimal digits, such as `02:00:00:00:00:11`.
Two bits in its first byte carry special meaning:

- **Bit 0 (Individual/Group bit):** `0` means a **unicast** address (one network card); `1` means a
  **multicast** address (a group of receivers). When all 48 bits are `1` (`ff:ff:ff:ff:ff:ff`), the
  frame is a **broadcast**, meant for every host on the LAN.
- **Bit 1 (Universal/Local bit):** `0` means a globally unique address burned in by the hardware
  maker, whose first three bytes are the Organizationally Unique Identifier (OUI). `1` means a
  **locally administered** address assigned in software (such as `02:...` in virtual labs).

## The forwarding database: learn, lookup, flood, age

Inside the switch sits a table IEEE 802.1Q (§8.8) calls the **filtering database** — engineers also
call it the **MAC address table** or **forwarding database (FDB)**. Each entry maps a VLAN and a
MAC address to a single egress port, plus an age timer and a type (dynamic or static).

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

### What goes wrong: unknown unicast flooding and ARP-vs-MAC mismatch

If a host only *receives* traffic (a syslog collector or passive sensor), switches never learn its
MAC address. Every unicast frame sent to it is flooded to every port in the VLAN, wasting
bandwidth and leaking the data to every other host's network card. The same thing happens when a
router's ARP cache (often 4 hours) outlives a switch's MAC ageing timer (300 seconds): the switch
forgets a quiet server while the router still remembers its MAC and keeps sending frames without
re-ARPing, causing hours of asymmetric flooding. Operators fix silent receivers with a **static**
FDB entry (which never ages out) or by keeping ARP timers shorter than the MAC ageing time.

## Virtual LANs and the 802.1Q tag

Every port that receives a switch's floods belongs to the same **broadcast domain**. Putting an
entire company in one broadcast domain creates two problems: broadcast chatter (ARP, Dynamic Host
Configuration Protocol (DHCP)) hits every host, and any host can sniff flooded traffic or spoof
addresses across departments.

A **VLAN** partitions one physical switch into multiple independent broadcast domains. Internally,
the switch tags every frame with a 12-bit VLAN Identifier (VID) and maintains an independent FDB
per VLAN (Independent VLAN Learning, IEEE 802.1Q §8.8.10). A frame in VLAN 10 can only be
forwarded or flooded to other ports that belong to VLAN 10; broadcasts stop dead at the VLAN
boundary.

Ports come in two roles:

- **Access port:** connects to an end host (a PC, printer or server). It belongs to one VLAN. The
  host sends and receives ordinary untagged Ethernet frames and has no idea VLANs exist. On
  ingress, the switch classifies untagged frames into the port's **Port VLAN ID (PVID)**; on
  egress, the switch sends frames out untagged.
- **Trunk port:** connects two switches, or a switch to a router or hypervisor. It carries many
  VLANs over a single cable by inserting a 4-byte **802.1Q tag** into the Ethernet header right
  after the source MAC address.

Each field of the 4-byte tag (IEEE 802.1Q-2022 §9.6) has a specific job:

| Field | Size | Purpose | Worked example (VLAN 20) |
|---|---|---|---|
| **TPID** (Tag Protocol Identifier) | 16 bits | Always `0x8100` for an 802.1Q customer tag; tells the receiver "the next 2 bytes are a VLAN tag, not the EtherType" | `0x8100` |
| **PCP** (Priority Code Point) | 3 bits | Layer 2 class of service (`0`–`7`, where `0` is best-effort and `5` is often voice) | `0` (`000`) |
| **DEI** (Drop Eligible Indicator) | 1 bit | Marks frames that may be dropped first under congestion (formerly Canonical Format Indicator (CFI)) | `0` |
| **VID** (VLAN Identifier) | 12 bits | Names the VLAN (`1`–`4094`; `0` means priority-tagged with no VLAN, `4095` / `0xfff` is reserved) | `20` (`0x014`) |

```figure
type: header
title: 802.1Q tag (IEEE 802.1Q), carrying VLAN 20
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

### The native VLAN and what goes wrong when ends disagree

A trunk may carry one VLAN **untagged**: its **native VLAN** (the trunk port's PVID). If a switch
sends a frame from its native VLAN across the trunk, it strips the 802.1Q tag; if an untagged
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
simple: set every trunk's native VLAN to a dedicated, unused VLAN ID (such as VLAN 99) that has no
access ports anywhere, and prune VLAN 1 from trunks.

## Routing between VLANs

Because each VLAN is an independent LAN with its own IP subnet (for example VLAN 10 =
`192.168.10.0/24` and VLAN 20 = `192.168.20.0/24`), a switch cannot bridge a frame from VLAN 10 to
VLAN 20. When `pc1` (`192.168.10.11`) sends to `pc2` (`192.168.20.12`), it checks its subnet mask,
sees that `192.168.20.12` is **far** (outside `192.168.10.0/24`), and looks up its **default
gateway** (`192.168.10.1`).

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

### Three ways to connect the router

| Design | How it works | Trade-off |
|---|---|---|
| **One cable per VLAN** | Router has a physical port plugged into an access port in each VLAN | Simple, but burns two physical ports per VLAN — impossible at scale |
| **Router on a stick** | One trunk cable carries all VLANs; the router splits its physical port into logical **subinterfaces** (one per VLAN tag) | Saves ports, but every inter-VLAN packet crosses the single cable twice (hairpinning), creating a bottleneck |
| **IRB / SVI (Layer 3 switch)** | Virtual routed interfaces — called **Integrated Routing and Bridging (IRB)** or **Switched Virtual Interface (SVI)** — sit inside the switch itself, linking each VLAN's bridge table to the switch's internal routing table | Routes at wire speed inside the switch with no external hairpin cable; concentrates Layer 2 and Layer 3 fate in one box |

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
   receives the untagged frame and assigns it to its own native VLAN (VLAN 1), leaking Engineering
   traffic into VLAN 1 and never delivering it to VLAN 20 ports on `sw1`.

   </details>

5. When `pc1` (VLAN 10) pings `pc2` (VLAN 20) through a router, which header fields change at the
   router and which stay the same?

   <details class="deeper"><summary>Answer</summary>

   The source and destination IP addresses stay the same end to end. At the router, the Ethernet
   source and destination MAC addresses are rewritten for the new hop (from `pc1 -> gw` to
   `gw -> pc2`), the VLAN tag changes from 10 to 20 (on a trunk), and the IP TTL decrements by 1.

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
- `switching-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
