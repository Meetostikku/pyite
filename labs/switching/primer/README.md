# Switching basics

## Introduction

A switch is the box that joins the hosts in one room, floor or rack into a local area network
(LAN). It looks simple: frames in, frames out. This module opens it up. You'll watch a switch learn,
cut it into several LANs, join those LANs with a router, stop cables from forming loops, bundle
cables together and defend it against hosts that lie. This lesson gives you the ideas first, with
no commands.

**The problem it solves.** The first Ethernet was one shared cable. Every packet passed every
station, and each new station divided the same bandwidth more finely. A switch fixes that by keeping
each frame on the part of the network where its destination is. The first Part, How a switch learns,
tells that story with the 1976 paper's own numbers.

**Where it came from.** Robert Metcalfe and David Boggs described the first Ethernet in 1976, from the Xerox Palo Alto
Research Center: an operating Ethernet of 100 nodes along a kilometer of coaxial cable, which they
called the **Ether** ([Metcalfe and Boggs, abstract](https://www.cs.cornell.edu/courses/cs414/2004fa/papers/ethernet/ethernet.htm)).
Their paper also sketched the packet filter between two segments of cable.

The idea of virtual LANs (VLANs) is older than the standard. W. David Sincoskie, who moved to the newly formed
Bellcore in 1984, is credited as the inventor of the VLAN
([IT History Society](https://www.ithistory.org/node/31201)); he and Chase Cotton published "Extended
Bridge Algorithms for Large Networks" in IEEE Network in 1988 ([IEEE Xplore](https://doi.org/10.1109/65.3233)).
The first edition of the VLAN standard, IEEE 802.1Q-1998, was published in March 1999
([IEEE](https://standards.ieee.org/standard/802_1Q-1998.html)). The reading
lesson on Ethernet and VLANs tells the rest of the story.

**Where it's used today.** The standards still call a switch a **bridge**. The current standard,
IEEE 802.1Q-2022 (Bridges and Bridged Networks), defines how a bridge filters and forwards frames by
their destination Media Access Control (MAC) address; the Linux kernel's bridge documentation starts from that standard
([Linux bridge documentation](https://docs.kernel.org/networking/bridge.html)). Containers use that
bridge too: Docker's bridge networks are Linux bridges, which let containers on the same network
talk to each other and keep them apart from containers on other bridges
([Docker, bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/)). In data
centers, VLANs keep broadcasts apart. Their 12-bit ID limits them to 4094, too few for clouds
with many tenants, and that limit is one reason Virtual eXtensible LAN (VXLAN) was written, as its Request for Comments (RFC) says
([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3));
`dc-reading-vxlan-evpn-l2` picks up there.

**Where this lesson fits.** This is the first lesson of the switching module, right after the
network basics module. Next, `switching-reading-ethernet-vlans` takes frames, the MAC table and
VLAN tags apart in depth, and `switching-mac-learning` is the first hands-on lab. The lesson's last
section, Where you'll see this, maps every lab in the module.

## Before you start

This lesson builds on the network basics module. It assumes you know:

- **Frames and addresses:** a frame carries a packet across one LAN, from one Media Access Control
  (MAC) address to another.
- **Near or far:** a host compares Internet Protocol (IP) subnets, sends to a near destination
  directly, and hands a packet for a far one to its gateway, a router.
- **Address Resolution Protocol (ARP):** a host finds a neighbor's MAC address by broadcasting a
  question.
- **Dynamic Host Configuration Protocol (DHCP):** a new host asks a server for its address and
  gateway.

No switch knowledge is assumed.

## How a switch learns

Picture one long cable running through an office, with every computer clipped onto it. That was
the first Ethernet, described in 1976 and called the **Ether**. It was designed to run at 3 megabits
per second (Mbit/s), shared by everyone on it. Every packet travels past every station, and each
station's interface normally keeps only the packets addressed to it
([Metcalfe and Boggs, §3.3](https://www.cs.cornell.edu/courses/cs414/2004fa/papers/ethernet/ethernet.htm)).

Sharing has a second cost. When two stations start sending at the same moment, their signals
**collide**; each one notices, waits a random time and tries again. And because everyone shares
the same 3 Mbit/s, the 1976 paper notes that once the Ether is busy enough, additional stations only
divide the already inadequate bandwidth more finely (§5.2).

The same paper already sketched the way out: a **packet filter** between two segments of
cable, which passes a packet across only if its destination station is on the other segment. That
is the rule every switch port follows today: **forward a frame only toward the part of the network
where its destination is, and keep everything else local.**

To do that, a switch has to know where
each destination is, and the rest of this Part shows how it finds out.

```play
show: next
say: >-
  Picture one long cable running through an office, with every computer clipped onto it. That was the first
  Ethernet, described in 1976 by Robert Metcalfe and David Boggs, of Xerox's Palo Alto Research Center. About
  100 stations shared a kilometer of coaxial cable, which they called the Ether, designed to run at 3 megabits
  per second for everyone on it. Here a repeater joins two segments of that cable into one Ether. pc1 sends a
  packet to pc2, and it travels past every station. pc3 and pc4 hear it too, and their interfaces throw it
  away, because it isn't addressed to them. Sharing has a second cost. When pc1 and pc3 start sending at the
  same moment, their signals collide on the cable, and each station waits a random time before trying again.
  And since everyone shares the same 3 megabits, the paper warns that once the Ether is busy, adding stations
  only divides the bandwidth more finely. Metcalfe and Boggs already sketched the way out: replace the
  repeater with a packet filter, which passes a packet to the other segment only if its destination station
  is there. Now pc1's packet for pc2 stays on Ether A. And pc3 can send to pc4 on Ether B at the same time,
  without a collision. That is the rule every switch port follows today: forward a frame only toward the part
  of the network where its destination is, and keep everything else local. To do that, a switch has to know
  where each destination is.
card: [{still: 0}, ~, ~, ~, 1, ~, ~, 2, ~, 3, 4, 5, ~, ~]
mark: [[Ether A, Ether B], ~, ~, repeater, [pc1, pc2], [pc3, pc4], (none), [pc1, pc3], (none), [packet filter, between segments], [pc1, pc2], [pc3, pc4], [Ether A, Ether B], (none)]
```

```show
title: One shared Ether, then a packet filter
text: Four stations on two segments of cable, first joined by a repeater, then by a packet filter.
simplifies: Two short segments and four stations stand for an Ether of about 100 stations. Signals, timing and the random wait after a collision are not drawn.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    pc2: {at: [40, 480], kind: host}
    segA: {at: [220, 260], icon: "M2 12h20", label: Ether A}
    mid: {at: [440, 260], icon: "⇄", label: between segments}
    segB: {at: [660, 260], icon: "M2 12h20", label: Ether B}
    pc3: {at: [860, 40], kind: host}
    pc4: {at: [860, 480], kind: host}
  links: [pc1-segA, pc2-segA, segA-mid, mid-segB, segB-pc3, segB-pc4]
start:
  ports: {mid:segA: {text: repeater, tone: warn}}
simulate:
  - caption: With a repeater in the middle, both segments are one shared Ether. pc1 sends a packet to pc2, and it travels past every station. pc3 and pc4 hear it too and throw it away, because it isn't addressed to them.
    send:
      - {path: [pc1, segA, pc2], label: "to pc2", color: "#e8590c"}
      - {path: [segA, mid, segB, pc3], color: "#e8590c", at: 1.0, drop: not mine}
      - {path: [segB, pc4], color: "#e8590c", at: 3.2, drop: not mine}
  - caption: pc1 and pc3 start sending at the same moment. Their signals collide on the shared cable, and each station waits a random time before trying again.
    send:
      - {path: [pc1, segA], label: "pc1's packet", color: "#c92a2a", drop: collision}
      - {path: [pc3, segB], label: "pc3's packet", color: "#c92a2a", at: 1.0, drop: collision}
  - caption: The repeater is replaced by a packet filter. It passes a packet to the other segment only if the destination station is there.
    ports: {mid:segA: {text: packet filter, tone: ok}}
  - caption: pc1 sends to pc2 again. pc2 is on Ether A, so the filter keeps the packet off Ether B, and pc3 and pc4 never see it.
    send:
      - {path: [pc1, segA, pc2], label: "to pc2", color: "#e8590c"}
      - {path: [segA, mid], color: "#e8590c", at: 1.0, drop: stays on A}
  - caption: While pc1 talks to pc2, pc3 sends to pc4 on Ether B at the same time, without a collision. Forwarding only toward the destination is the rule every switch port follows today.
    send:
      - {path: [pc1, segA, pc2], label: "to pc2", color: "#e8590c"}
      - {path: [pc3, segB, pc4], label: "to pc4", color: "#2b8a3e", at: 1.0}
```

A switch has a **MAC table**, also called its forwarding database: a list of which Media Access
Control (MAC) address lives behind which port. Nobody types it in. The switch fills it by reading
the **source** address of every frame that arrives. A frame from `aa:00:00:00:00:01` on port
`eth1` means that host is down `eth1`.

To forward, the switch looks up the **destination** address. If it's in the table, the frame goes
out of that one port and no other. It's like a new receptionist who learns where everybody sits by
noticing which corridor each person walks in from.

```play
zoom: next
say: >-
  A switch keeps a list called its MAC table, also called its forwarding database. Each line says which Media
  Access Control address, or MAC address, lives behind which port. Nobody types it in. The switch fills it by
  reading the source address of every frame that arrives. A frame from the address ending zero one, arriving
  on port eth1, means that host is down eth1. To forward, the switch looks up the destination address. If
  it's in the table, the frame goes out of that one port and no other. It's like a new receptionist who
  learns where everybody sits, by noticing which corridor each person walks in from.
mark: [[MAC address, Port], ~, ~, MAC address, ["aa:00:00:00:00:01", eth1], "(none)", Port, "(none)"]
```

| MAC address | Port | Age |
|---|---|---|
| `aa:00:00:00:00:01` | `eth1` | 12 s |
| `aa:00:00:00:00:02` | `eth2` | 40 s |
| `aa:00:00:00:00:03` | `eth3` | 3 s |

```play
zoom: next
say: >-
  Every frame goes through the same two steps. First the switch learns: the source MAC is behind the port the
  frame arrived on. Then it looks up the destination. Is it in the table? If it is, the frame is sent out of
  that port only. If not, or if the frame is a broadcast, the switch floods it: it sends it out of every
  other port.
mark: ["frame arrives on a port", "learn: source MAC is behind this port", "destination in the table?", ~,
  ["yes", send out of that port only], ["no, or broadcast", "flood: send out of every other port"]]
```

```mermaid
flowchart LR
  A["frame arrives on a port"] --> B["learn: source MAC is behind this port"]
  B --> C{"destination in the table?"}
  C -- yes --> D["send out of that port only"]
  C -- "no, or broadcast" --> E["flood: send out of every other port"]
```

<details class="deeper"><summary>Going deeper: the Ethernet frame a switch reads</summary>

A switch only needs the first 14 bytes of a frame to make its decision. Everything after them is
cargo it carries without reading.

| Field | Size | What it holds |
|---|---|---|
| Preamble and start-of-frame delimiter | 7 + 1 bytes | a synchronization pattern that comes before the frame proper and is not counted in the frame size ([IEEE 802.3as overview](https://www.ieee802.org/3/as/public/0607/802.3as_overview.pdf)) |
| Destination MAC | 6 bytes | who the frame is for; the switch **looks this up** |
| Source MAC | 6 bytes | who sent it; the switch **learns this** |
| EtherType | 2 bytes | what the payload is: `0x0800` IPv4, `0x0806` Address Resolution Protocol (ARP), `0x86DD` IPv6, `0x8100` an 802.1Q Virtual LAN (VLAN) tag follows |
| Payload | 46–1500 bytes | the packet; padded up to 46 bytes if shorter ([RFC 894](https://www.rfc-editor.org/rfc/rfc894.html)) |
| Frame Check Sequence (FCS) | 4 bytes | a cyclic redundancy check (CRC-32) over the frame; a frame that fails it is dropped, never forwarded |

So the smallest frame on the wire is 64 bytes (14 + 46 + 4) and the largest untagged one is 1518.

**Unicast, multicast, broadcast.** The lowest bit of the first byte of an address is the
Individual/Group (I/G) bit. `0` means one card (unicast); `1` means a group (multicast), and
`ff:ff:ff:ff:ff:ff`, all ones, is the broadcast.

The next bit, Universal/Local (U/L), says whether
the address is globally unique, from the maker's registered prefix (`0`), or locally assigned, for example by software (`1`). The random addresses Linux
gives virtual interfaces have it set. So do the lab hosts' `02:…` addresses (`0x02` is
`00000010`) and the `aa:…` addresses on these cards (`0xaa` is `10101010` in binary: I/G `0`,
U/L `1`).

The two bits are called the Group bit (01) and the Local bit (02) in
[RFC 7042 §2.1](https://www.rfc-editor.org/rfc/rfc7042.html). The Linux bridge drops a frame whose
source address is not a valid unicast address, so a switch only learns unicast addresses.

**The table's real name and key.** The Institute of Electrical and Electronics Engineers (IEEE)
standard 802.1Q calls the MAC table the **Filtering Database
(FDB)**. With independent VLAN learning, each VLAN has its own filtering database, so the same MAC
can be learned on different ports in different VLANs ([802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf)).

IEEE 802.1D-1998 recommends an aging time of
300 seconds, settable from 10 s to 1,000,000 s. The bridge management information base (MIB) in
Request for Comments (RFC) 4188 records that range ([RFC 4188](https://www.rfc-editor.org/rfc/rfc4188.html)). The Linux bridge used in these labs
defaults to the same 300 s (its source comment says "default 5 minutes"; see the Reference).

**Store-and-forward or cut-through.** A store-and-forward switch receives the whole frame and checks
the FCS before sending it on. A cut-through switch starts sending as soon as it has read the
destination address, which saves time but means the frame check sequence (FCS) can only be
checked after most of the frame has already left; what happens to a bad frame then depends on the
platform ([Cisco, Nexus 9000 CRC tracing](https://www.cisco.com/c/en/us/support/docs/switches/nexus-9000-series-switches/216239-nexus-9000-cloud-scale-asic-crc-identifi.html)).

The Linux bridge works on whole frames handed up by the kernel's network stack, so it is store-and-forward.

</details>

```play
show: next
think: 4
wait: 1
say: >-
  Now step through one switch filling its table from nothing. Three hosts sit on a freshly booted switch, sw1,
  and its table starts empty. pc1 sends a frame to pc2. It arrives on eth1, so sw1 notes that pc1's address
  lives behind eth1. It learned that from the source address alone. Next, sw1 looks up the destination,
  pc2's address, and it isn't in the table. Where does sw1 send the frame?
card: [0, ~, 1, ~, ~, ~, ~]
mark: ["(none)", [pc1, pc2, pc3], pc1, sw1, ~, pc2, ~]
```

Step through one switch filling its MAC table from nothing. Watch which address it learns from and
which ports each frame leaves by.

```show
title: sw1 learns from source addresses
text: Three hosts on a freshly booted switch. The table starts empty.
simplifies: One switch, three hosts and two frames, slowed down. MAC addresses are shortened to their last byte in the labels.
stage:
  nodes:
    pc1: {at: [60, 40], kind: host, label: "aa:…:01"}
    pc2: {at: [60, 230], kind: host, label: "aa:…:02"}
    sw1: {at: [280, 135], kind: switch}
    pc3: {at: [500, 135], kind: host, label: "aa:…:03"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: eth1}
    - {a: pc2, b: sw1, a_if: eth0, b_if: eth2}
    - {a: pc3, b: sw1, a_if: eth0, b_if: eth3}
tables:
  "sw1: MAC table":
    columns: [MAC address, port]
    rows: []
simulate:
  - caption: pc1 sends a frame with source MAC aa:…:01 and destination MAC aa:…:02. It arrives on sw1's eth1, so sw1 notes that aa:…:01 lives behind eth1. It learned that from the source address alone.
    send: [{from: pc1, to: sw1, label: "src 01 · dst 02", color: "#e8590c"}]
    tables: {"sw1: MAC table": {set: [["aa:…:01", eth1]]}}
  - caption: sw1 looks up the destination, aa:…:02. It isn't in the table, so sw1 floods the frame out of every port except its ingress interface eth1. pc3's network card sees a destination that isn't its own and throws the frame away.
    send:
      - {from: sw1, to: pc2, label: "dst 02 (flooded)", color: "#e8590c"}
      - {from: sw1, to: pc3, label: "dst 02 (flooded)", color: "#e8590c", drop: "not my MAC"}
  - caption: pc2 replies, with source MAC aa:…:02 and destination MAC aa:…:01. The reply arrives on eth2, so sw1 learns that aa:…:02 lives behind eth2.
    send: [{from: pc2, to: sw1, label: "src 02 · dst 01", color: "#c2255c"}]
    tables: {"sw1: MAC table": {set: [["aa:…:02", eth2]]}}
  - caption: This time the destination aa:…:01 is in the table, behind eth1. sw1 sends the reply out of eth1 alone. pc3 never sees it, and from now on frames between pc1 and pc2 go out of one port only.
    send: [{from: sw1, to: pc1, label: "dst 01 (known)", color: "#c2255c"}]
```

```play
show: sw1 learns from source addresses
say: >-
  It floods the frame out of every port except eth1, the one it came in on. pc3's network card sees a
  destination that isn't its own, and throws the frame away. pc2 replies. The reply arrives on eth2, so sw1
  learns that pc2 lives behind eth2. This time the destination, pc1, is in the table, behind eth1. sw1 sends
  the reply out of eth1 alone. pc3 never sees it, and from now on, frames between pc1 and pc2 go out of one
  port only.
card: [2, ~, 3, ~, 4, ~, ~]
mark: [[pc2, pc3], pc3, pc2, sw1, ["aa:…:01", eth1], pc1, [pc1, pc2]]
```

```quiz
question: "pc1's first frame was flooded. pc2 has replied, and pc1 now sends a second frame with destination MAC aa:…:02. Which ports of sw1 does it leave by?"
choices:
  - text: "eth2 only"
    correct: true
    why: "pc2's reply taught sw1 that aa:…:02 lives behind eth2, so the lookup finds it and the frame goes out of that one port."
  - text: "eth2 and eth3, like the first frame"
    why: "The first frame was flooded only because aa:…:02 was unknown. Once the reply arrived the address is in the table, so there is nothing to flood."
  - text: "eth1, eth2 and eth3"
    why: "A switch never sends a frame back out of its ingress interface, even when it floods; pc1 is behind eth1 and already has the frame."
```

```quiz
question: "Which address does sw1 use to fill its MAC table?"
choices:
  - text: "The source MAC of each frame that arrives"
    correct: true
    why: "The source address says who sent the frame, and the ingress port says where that sender is. That pair is exactly one table entry."
  - text: "The destination MAC of each frame that arrives"
    why: "The destination is who the frame is for, and the switch doesn't know yet where that is; it looks the destination up, it doesn't learn it."
  - text: "Addresses that an administrator types in"
    why: "Static entries exist, but a switch fills its table by itself, from the traffic it sees. Nobody has to type anything for the lookup in this card to work."
```

## Flooding and forgetting

When the destination isn't in the table yet, the switch can't know where it is, so it **floods**:
it sends the frame out of every port except the one it came in on. A **broadcast**, sent to
`ff:ff:ff:ff:ff:ff`, is always flooded, because it's meant for everyone. The reply then teaches the
switch where the other host is, and the next frame goes out of one port only.

The set of hosts a broadcast reaches is the **broadcast domain**, and it's exactly one LAN. Every
Address Resolution Protocol (ARP) question and every address request from a new laptop is heard by
all of it.

Entries also expire. If a switch hears nothing from an address for a while (802.1D-1998 recommends
300 seconds), it **ages** the entry out. That keeps the table small and lets a laptop move to another port without
being sent to the wrong one for ever. A host that never talks is never learned, so frames for it
are flooded every time.

<details class="deeper"><summary>Going deeper: three kinds of flooded traffic, and when tables are flushed</summary>

A switch floods three different things, and engineers name them separately because each has its own
cause and its own fix.

- **Unknown unicast**: a unicast destination the FDB has no entry for. Caused by silent hosts, by
  aging, or by an FDB that is full. Fixed by the host talking (or a static entry).
- **Broadcast**: `ff:ff:ff:ff:ff:ff`. ARP requests, Dynamic Host Configuration Protocol (DHCP)
  Discovers. Always flooded within the
  VLAN; that's what broadcast means.
- **Multicast**: a group address such as `01:00:5e:…` for IPv4 multicast ([RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.4)).
  A switch without multicast awareness floods it
  like a broadcast. A switch doing Internet Group Management Protocol (IGMP) snooping listens to
  hosts joining groups. It sends each group only to the ports that asked ([RFC 4541](https://www.rfc-editor.org/rfc/rfc4541.html)).

Together they are called **Broadcast, Unknown unicast and Multicast (BUM) traffic**, because the
switch handles all three by flooding: each BUM frame costs a copy per port.

**Flushes.** Aging is not the only way entries disappear. When spanning tree reports a topology
change, the old 802.1D protocol shortens the aging time to the forward delay (15 s by default) for a while.
The Linux bridge does this too: its hold_time() function uses the forward delay while a topology change is
in effect (see the Reference). The Rapid Spanning Tree Protocol (RSTP) instead removes the
affected ports' entries at once ([802.1Q clause 13 draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf)).

A burst of
unknown-unicast flooding right after a link change is therefore normal, not a fault.

**MAC moves.** If the same source MAC arrives on a different port, the switch simply overwrites the
entry: the newest frame wins.

</details>

```play
show: next
say: >-
  When the destination isn't in the table yet, the switch can't know where it is, so it floods: it sends the
  frame out of every port except the one it came in on. Here the table already knows pc1 and pc2, but pc3 is
  a printer that has never sent a frame. pc1 sends it a print job. sw1 has never learned the printer, so it
  floods the job out of eth2 and eth3, and pc2 throws its copy away. A host that never talks is never
  learned, so frames for it are flooded every time. A broadcast, sent to the all-ones address, is always
  flooded, because it's meant for everyone. When pc1 sends an ARP broadcast, sw1 floods it out of every port
  but eth1. The set of hosts a broadcast reaches is the broadcast domain, and it's exactly one LAN. Every ARP
  question, and every address request from a new laptop, is heard by all of it. Entries also expire. If a
  switch hears nothing from an address for a while, 300 seconds by default on a Linux bridge, it ages the entry out. Here pc2 goes
  quiet, and nothing refreshes its entry, so sw1 ages it out. That keeps the table small, and lets a laptop
  move to another port without being sent to the wrong one forever. Now pc1 sends to pc2 again. With no
  entry, sw1 floods once more, and pc2's next reply will teach sw1 where it is.
card: [0, ~, 1, ~, ~, 2, ~, ~, ~, ~, ~, 3, ~, 4, ~]
mark: [sw1, [pc1, pc2, pc3], pc1, [pc2, pc3], pc3, "(none)", [pc2, pc3], [pc1, pc2, pc3], ~, ["2 s", "5 s"], ~, pc2,
  "(none)", pc1, [pc2, pc3]]
```

Here are flooding and forgetting on the same switch: an address nobody has heard, a broadcast, and an
entry that goes quiet for too long.

```show
title: Flooding the unknown and forgetting the quiet
text: The table already knows pc1 and pc2. pc3 is a printer that has never sent a frame.
simplifies: One switch, slowed down. The 300-second aging time passes in a single step.
stage:
  nodes:
    pc1: {at: [60, 40], kind: host, label: "aa:…:01"}
    pc2: {at: [60, 230], kind: host, label: "aa:…:02"}
    sw1: {at: [280, 135], kind: switch}
    pc3: {at: [500, 135], kind: host, label: "printer, aa:…:03"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: eth1}
    - {a: pc2, b: sw1, a_if: eth0, b_if: eth2}
    - {a: pc3, b: sw1, a_if: eth0, b_if: eth3}
tables:
  "sw1: MAC table":
    columns: [MAC address, port, age]
    rows:
      - ["aa:…:01", eth1, 2 s]
      - ["aa:…:02", eth2, 5 s]
simulate:
  - caption: pc1 sends a print job with destination MAC aa:…:03. The printer has never sent a frame, so sw1 has never learned it. sw1 floods the frame out of eth2 and eth3; pc2 throws its copy away.
    send:
      - {from: pc1, to: sw1, label: "dst 03", color: "#e8590c"}
      - {from: sw1, to: pc3, label: "dst 03 (flooded)", color: "#e8590c", at: 0.7}
      - {from: sw1, to: pc2, label: "dst 03 (flooded)", color: "#e8590c", at: 0.7, drop: "not my MAC"}
  - caption: pc1 sends an ARP broadcast, destination MAC ff:ff:ff:ff:ff:ff. A broadcast is meant for everyone, so sw1 always floods it out of every port but eth1. All three hosts form one broadcast domain.
    send:
      - {from: pc1, to: sw1, label: "ARP broadcast", color: "#1c7ed6"}
      - {from: sw1, to: pc2, label: "broadcast", color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: pc3, label: "broadcast", color: "#1c7ed6", at: 0.7}
  - caption: pc2 goes quiet. Each second its entry gets older, and nothing refreshes it. After 300 seconds sw1 ages it out, so pc2 could now move to any port without being sent to the wrong one.
    tables: {"sw1: MAC table": {set: [["aa:…:01", eth1, 1 s]], del: ["aa:…:02"]}}
  - caption: pc1 sends to pc2 again. With no entry for aa:…:02, sw1 floods once more. pc2's next reply will teach sw1 where it is, as in the first card.
    send:
      - {from: pc1, to: sw1, label: "dst 02", color: "#e8590c"}
      - {from: sw1, to: pc2, label: "dst 02 (flooded)", color: "#e8590c", at: 0.7}
      - {from: sw1, to: pc3, label: "dst 02 (flooded)", color: "#e8590c", at: 0.7, drop: "not my MAC"}
```

```quiz
question: "The printer pc3 only ever receives print jobs and never sends a frame. What happens to every job pc1 sends it?"
choices:
  - text: "sw1 floods it out of every port except eth1, every time"
    correct: true
    why: "sw1 learns only from source addresses. A host that never sends is never learned, so its destination is unknown on every lookup and the frame is flooded."
  - text: "sw1 floods the first job, then learns the printer and sends the rest out of eth3"
    why: "Learning comes from a frame the printer sends. Delivering a frame to it teaches sw1 nothing, so the second job is flooded just like the first."
  - text: "sw1 drops the jobs because the printer isn't in its table"
    why: "An Ethernet switch never drops a frame just because the destination is unknown. Flooding is how it makes sure the frame still arrives."
```

```quiz
question: "Why does a switch age out entries instead of keeping them for ever?"
choices:
  - text: "So a host that moves to another port isn't sent frames down the old port for ever, and the table stays small"
    correct: true
    why: "An old entry that is never refreshed may be wrong. Once it ages out, frames for that host are flooded until it sends again, and the switch learns its new port."
  - text: "To save power on ports that are not in use"
    why: "Aging changes the MAC table, not the ports. A port with no entries behind it is still up and still receives flooded frames."
  - text: "Because a MAC address changes every 300 seconds"
    why: "A host's MAC address normally stays the same. Aging guards against the host moving or leaving, not against its address changing."
```

## VLANs: one switch, many LANs

Sales and Engineering share one switch, but you'd rather they didn't share a LAN: their broadcasts
reach each other, and a curious PC can see the other team's traffic. Buying a second switch for
every team doesn't scale.

A **Virtual LAN (VLAN)** cuts one switch into several LANs in software. Each port is given a VLAN
number, and the switch keeps a separate MAC table for each one. A frame from a port in VLAN 10 can
only leave by other ports in VLAN 10; broadcasts stay inside it too. It's like one office building
with several companies on separate floors, sharing the elevators but not the mail room.

A port that belongs to one VLAN and leads to one host is an **access port**. The host has no idea
VLANs exist: it sends ordinary frames, and the switch knows which VLAN they belong to from the port.

```play
zoom: next
say: >-
  Sales and Engineering share one switch, but you'd rather they didn't share a LAN. Their broadcasts reach
  each other, and a curious PC can see the other team's traffic. Buying a second switch for every team doesn't
  scale. A Virtual LAN, or VLAN, cuts one switch into several LANs in software. Each port is given a VLAN
  number, and the switch keeps a separate MAC table for each one. A frame from a port in VLAN 10 can only
  leave by other ports in VLAN 10, and broadcasts stay inside it too. It's like one office building with
  several companies on separate floors, sharing the elevators but not the mail room. A port that belongs to
  one VLAN and leads to one host is an access port. Here eth1 leads to pc1, in Sales, in VLAN 10, and eth2
  leads to pc2, in Engineering, in VLAN 20. The host has no idea VLANs exist. It sends ordinary frames, and
  the switch knows which VLAN they belong to from the port.
mark: [["pc1, Sales", "pc2, Engineering"], ~, "(none)", VLAN, [Port, VLAN], "10", "(none)", [eth1, eth2],
  [eth1, "pc1, Sales", "10", eth2, "pc2, Engineering", "20"], "(none)", [Port, VLAN]]
```

| Port | Leads to | VLAN |
|---|---|---|
| `eth1` | `pc1`, Sales | 10 |
| `eth2` | `pc2`, Engineering | 20 |
| `eth3` | `sw2` | trunk: 10 and 20 |

```play
show: next
say: >-
  Watch a broadcast stay inside its VLAN. pc1 and pc3 are Sales, in VLAN 10, and pc2 is Engineering, in
  VLAN 20, all on sw1. pc1 sends an ARP broadcast, asking for pc3's IP address. pc1 knows nothing about VLANs;
  it sends an ordinary frame. sw1 knows the frame is in VLAN 10, because eth1 is an access port in VLAN 10,
  and it learns pc1 in VLAN 10. sw1 floods the broadcast, but only out of other ports in VLAN 10, so eth3
  gets a copy. eth2 is in VLAN 20, a different LAN, so the broadcast never leaves by it. pc3 answers, and sw1
  sends the reply out of eth1. pc2 heard none of this conversation, as if it were on another switch.
card: [0, ~, 1, ~, ~, 2, ~, 3, ~]
mark: ["(none)", [pc1, pc3, pc2], pc1, ~, sw1, pc3, ["VLAN 20", pc2], [pc3, pc1], pc2]
```

Watch a broadcast stay inside its VLAN. Three hosts share sw1, but only two of them share VLAN 10.

```show
title: A broadcast stays inside VLAN 10
text: pc1 and pc3 are Sales, in VLAN 10. pc2 is Engineering, in VLAN 20.
simplifies: One switch with three access ports; the frames are ordinary untagged Ethernet frames, slowed down.
stage:
  nodes:
    pc1: {at: [60, 40], kind: host, label: "Sales"}
    pc2: {at: [60, 230], kind: host, label: "Engineering"}
    sw1: {at: [280, 135], kind: switch}
    pc3: {at: [500, 135], kind: host, label: "Sales"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: eth1}
    - {a: pc2, b: sw1, a_if: eth0, b_if: eth2}
    - {a: pc3, b: sw1, a_if: eth0, b_if: eth3}
start:
  ports:
    sw1:eth1: "VLAN 10"
    sw1:eth2: {text: "VLAN 20", tone: warn}
    sw1:eth3: "VLAN 10"
tables:
  "sw1: MAC table":
    columns: [MAC address, VLAN, port]
    rows: []
simulate:
  - caption: pc1 sends an ARP broadcast asking for pc3's IP address. pc1 knows nothing about VLANs; it sends an ordinary frame. sw1 knows the frame is in VLAN 10 because eth1 is an access port in VLAN 10, and learns pc1 in VLAN 10.
    send: [{from: pc1, to: sw1, label: "ARP broadcast", color: "#1c7ed6"}]
    tables: {"sw1: MAC table": {set: [["aa:…:01", "10", eth1]]}}
  - caption: sw1 floods the broadcast, but only out of other ports in VLAN 10. eth3 gets a copy. eth2 is in VLAN 20, a different LAN, so the broadcast never leaves by it.
    send:
      - {from: sw1, to: pc3, label: "broadcast, VLAN 10", color: "#1c7ed6"}
      - {from: sw1, to: pc2, label: "broadcast, VLAN 10", color: "#1c7ed6", drop: "port in VLAN 20"}
  - caption: pc3 answers with an ARP reply. sw1 learns pc3 in VLAN 10 and sends the reply out of eth1. pc2 heard none of this conversation, as if it were on another switch.
    send:
      - {from: pc3, to: sw1, label: "ARP reply", color: "#c2255c"}
      - {from: sw1, to: pc1, label: "ARP reply", color: "#c2255c", at: 0.7}
    tables: {"sw1: MAC table": {set: [["aa:…:03", "10", eth3]]}}
```

```quiz
question: "pc1 (VLAN 10) and pc2 (VLAN 20) are plugged into the same switch. pc1 sends an ARP broadcast. Does pc2 get it?"
choices:
  - text: "No: each VLAN is its own broadcast domain, so sw1 floods it only out of VLAN 10 ports"
    correct: true
    why: "The switch keeps the VLANs apart as if they were separate switches. A broadcast in VLAN 10 never leaves by a port in VLAN 20."
  - text: "Yes: a broadcast goes out of every port of the switch"
    why: "That is true on a switch with one VLAN. With VLANs, 'every port' means every port in the frame's VLAN."
  - text: "Yes, but pc2 ignores it because it's in another VLAN"
    why: "pc2 can't ignore it by VLAN: on an access port a host doesn't even know which VLAN it is in. The switch has to keep the frame away, and it does."
```

```quiz
question: "How does sw1 know which VLAN pc1's frame belongs to?"
choices:
  - text: "From the port it arrived on: eth1 is an access port in VLAN 10"
    correct: true
    why: "On an access port the VLAN belongs to the port. The host sends plain frames and the switch assigns them to the port's VLAN."
  - text: "From a VLAN number pc1 writes in the frame"
    why: "Hosts on access ports send ordinary, untagged frames. Only trunks carry a VLAN number in the frame."
  - text: "From pc1's IP address"
    why: "A switch forwards by MAC address and port; it doesn't read the IP header to choose a VLAN."
```

## Trunks: many VLANs on one cable

Two switches each carry VLANs 10 and 20. One cable per VLAN between them would run out of ports
fast. A **trunk** carries every VLAN over one cable, and marks each frame with its VLAN as it goes.
The standard for the mark is 802.1Q: a 4-byte **tag** slipped into the Ethernet header, after the
source address, holding a 12-bit VLAN number (1 to 4094; see [Wireshark's VLAN page](https://wiki.wireshark.org/VLAN) for the layout).

```play
zoom: next
say: >-
  Two switches each carry VLANs 10 and 20. One cable per VLAN between them would run out of ports fast. A
  trunk carries every VLAN over one cable, and marks each frame with its VLAN as it goes. The standard for the
  mark is 802.1Q: a 4-byte tag, slipped into the Ethernet header after the source address. It
  holds a 12-bit VLAN number, from 1 to 4094.
mark: ["(none)", ~, "802.1Q tag, VLAN 10", [source MAC, "802.1Q tag, VLAN 10"], "802.1Q tag, VLAN 10"]
```

```mermaid
block-beta
  columns 5
  D["destination MAC"] S["source MAC"] T["802.1Q tag, VLAN 10"] Y["type"] P["packet"]
```

<details class="deeper"><summary>Going deeper: the 802.1Q tag, bit by bit</summary>

The tag is 4 bytes inserted between the source MAC and the original EtherType. A receiver spots it
because the 2 bytes where it expects the EtherType hold `0x8100` instead.

| Field | Bits | What it holds |
|---|---|---|
| Tag Protocol Identifier (TPID) | 16 | `0x8100`: "an 802.1Q tag follows" |
| Priority Code Point (PCP) | 3 | a class-of-service value 0–7, used by the quality of service (QoS) module |
| Drop Eligible Indicator (DEI) | 1 | 1 = this frame may be dropped first under congestion (the bit was once the Canonical Format Indicator (CFI); [Wireshark](https://wiki.wireshark.org/VLAN)) |
| VLAN Identifier (VID) | 12 | the VLAN, 0–4095 |

Twelve bits give 4096 values, but two are reserved: VID `0` means "no VLAN, this tag only carries a
priority" (a priority-tagged frame), and `4095` is reserved. That leaves 1–4094
([IEEE 802.1 presentation](https://www.ieee802.org/1/files/public/docs2009/ba-cgunther-vlan-tagging-0309.pdf)).

On a Linux bridge with VLAN
filtering on, VLAN 1 is the default Port VLAN Identifier (PVID, explained below) unless you change vlan_default_pvid ([ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html)).

The tag makes the frame 4 bytes longer, so a full-size tagged frame is 1522 bytes. IEEE 802.3ac,
published in November 1998, added the tag to 802.3
([IEEE](https://standards.ieee.org/standard/802_3ac-1998.html)); the 1522-byte limit is in the
[802.3as overview](https://www.ieee802.org/3/as/public/0607/802.3as_overview.pdf).

Two tags stacked (Q-in-Q, IEEE 802.1ad) use TPID `0x88A8` on the outer one
([RFC 7042](https://www.rfc-editor.org/rfc/rfc7042.html)), so a provider can carry a customer's VLANs inside its own.

**Native VLAN, in the standard's words.** The 802.1Q conformance requirements speak of a **Port VLAN
Identifier (PVID)** for untagged frames and of the VLANs whose untagged set includes a port, not of a
"native VLAN" ([802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf)).

The PVID is the VLAN given to untagged frames that arrive. Separately, each
VLAN on each port is sent either tagged or untagged. "Native VLAN 1" is shorthand for "PVID 1, and
VLAN 1 leaves untagged". The Linux bridge uses exactly these two settings (`pvid` and `untagged`),
which you'll configure in the VLAN labs.

</details>

The receiving switch reads the tag, removes it and sends the frame on in that VLAN. One VLAN on a
trunk may travel **untagged**: the **native VLAN**. Both ends must agree which one it is. If they
don't, frames sent untagged in VLAN 1 at one end land in VLAN 99 at the other, and two LANs leak
into each other.

```play
show: next
think: 4
wait: 1
say: >-
  Follow one frame across a trunk. pc1 and pc3 are in VLAN 10, on different switches, and pc2 is in VLAN 20,
  on sw2. pc1 sends an ordinary frame to pc3. sw1 places it in VLAN 10, because eth1 is an access port in
  VLAN 10. The egress interface is the trunk, which carries two VLANs. So sw1 slips a tag into the header,
  VLAN ID 10, so sw2 can tell which LAN the frame is in. The receiving switch reads the tag, removes it, and
  sends the frame on in that VLAN. It goes out of pc3's access port as a plain frame, and pc2, in VLAN 20,
  never gets a copy. One VLAN on a trunk may travel untagged: the native VLAN. Both ends must agree which one
  it is. What if they don't?
card: [0, ~, 1, ~, 2, ~, 3, ~, ~, ~, ~]
mark: ["(none)", [pc1, pc3, pc2], pc1, sw1, trunk, ~, sw2, [pc3, pc2], trunk, [sw1, sw2], ~]
```

Follow one frame across a trunk: tagged as it leaves sw1, untagged again as sw2 delivers it. The last
step shows what a native VLAN mismatch does.

```show
title: A VLAN 10 frame crosses the trunk
text: pc1 and pc3 are in VLAN 10 on different switches; pc2 is in VLAN 20 on sw2.
simplifies: Two switches and one frame, slowed down. The last step is a separate what-if with a mismatched native VLAN.
stage:
  nodes:
    pc1: {at: [60, 40], kind: host, label: "VLAN 10"}
    sw1: {at: [140, 240], kind: switch}
    sw2: {at: [400, 240], kind: switch}
    pc3: {at: [480, 40], kind: host, label: "VLAN 10"}
    pc2: {at: [480, 420], kind: host, label: "VLAN 20"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: eth1}
    - {a: sw1, b: sw2, a_if: eth3, b_if: eth3, label: trunk}
    - {a: pc3, b: sw2, a_if: eth0, b_if: eth1}
    - {a: pc2, b: sw2, a_if: eth0, b_if: eth2}
start:
  ports:
    sw1:eth1: "access 10"
    sw1:eth3: "trunk 10,20"
    sw2:eth3: "trunk 10,20"
    sw2:eth1: "access 10"
    sw2:eth2: "access 20"
simulate:
  - caption: pc1 sends an ordinary frame with destination pc3. sw1 places it in VLAN 10 because eth1 is an access port in VLAN 10.
    send: [{from: pc1, to: sw1, label: untagged, color: "#e8590c"}]
  - caption: The egress interface is the trunk, which carries two VLANs. sw1 slips a 4-byte 802.1Q tag into the header, VLAN ID 10, so sw2 can tell which LAN the frame is in.
    send: [{from: sw1, to: sw2, label: "802.1Q tag, VID 10", color: "#e8590c"}]
  - caption: sw2 reads the tag, removes it and treats the frame as VLAN 10. It goes out of eth1, pc3's access port, as a plain frame. pc2's port is in VLAN 20, so it never gets a copy.
    send: [{from: sw2, to: pc3, label: untagged, color: "#e8590c"}]
  - caption: "What if: sw1's native VLAN is 1 and sw2's is 99. sw1 sends a VLAN 1 frame untagged on the trunk. sw2 sees no tag, so it puts the frame in its own native VLAN, 99. Two LANs now leak into each other."
    send: [{from: sw1, to: sw2, label: "untagged (VLAN 1)", color: "#c92a2a"}]
    ports:
      sw1:eth3: {text: "native 1", tone: warn}
      sw2:eth3: {text: "native 99", tone: bad}
```

```play
show: A VLAN 10 frame crosses the trunk
say: >-
  Say sw1's native VLAN is 1, and sw2's is 99. Frames sent untagged in VLAN 1 at sw1 land in VLAN 99 at sw2.
  Two LANs now leak into each other. Tagged frames still cross correctly, whatever the native VLAN is; only
  untagged traffic is affected.
card: [4, ~, ~, ~]
mark: ["native 1", "native 99", [sw1, sw2], trunk]
```

```quiz
question: "pc1's frame crosses the trunk tagged with VLAN ID 10. In what form does pc3 receive it?"
choices:
  - text: "Untagged: sw2 removes the tag before sending it out of an access port"
    correct: true
    why: "The tag only matters between switches. sw2 reads it to choose VLAN 10, then sends a plain frame out of the access port, because hosts there don't expect tags."
  - text: "Tagged with VLAN ID 10, so pc3 knows which VLAN it is in"
    why: "A host on an access port doesn't know about VLANs and may drop a tagged frame. The access port sends frames untagged."
  - text: "Tagged with VLAN ID 1, the default VLAN"
    why: "The tag carries the frame's own VLAN, 10, and is removed at the access port. VLAN 1 plays no part in this frame."
```

```quiz
question: "sw1's native VLAN on the trunk is 1 and sw2's is 99. What goes wrong?"
choices:
  - text: "Untagged frames from VLAN 1 on sw1 arrive in VLAN 99 on sw2, so the two LANs leak into each other"
    correct: true
    why: "An untagged frame carries no VLAN number. Each end assumes its own native VLAN, so a mismatch silently joins two different VLANs."
  - text: "The trunk goes down until both ends agree"
    why: "An untagged frame gives the other end nothing to check, so the link stays up and the leak can go unnoticed. Some vendors log a warning, but that is extra."
  - text: "Tagged frames in VLAN 10 stop working"
    why: "Tagged frames carry their VLAN number, so VLAN 10 crosses correctly whatever the native VLAN is. Only untagged traffic is affected."
```

## Between VLANs: a router

VLANs are separate LANs, so a host in VLAN 10 sending to VLAN 20 finds the destination is **far**,
and hands the Internet Protocol (IP)
packet to its gateway, exactly as in the basics module. Something has to be that
gateway, with one address in each VLAN.

Two common ways. **Router on a stick**: one router port on a trunk, split into a logical
**subinterface** per VLAN, each with its VLAN's gateway address. Or route inside the switch itself:
a virtual router port per VLAN, called Integrated Routing and Bridging (IRB) on some vendors and a
Switched Virtual Interface (SVI) on others. Both do the same job; the second avoids sending every
packet up and down one cable.

```play
zoom: next
say: >-
  VLANs are separate LANs. So a host in VLAN 10 sending to VLAN 20 finds the destination is far, and hands
  the IP packet to its gateway, exactly as in the basics module. Something has to be that gateway, with one
  address in each VLAN. There are two common ways. The first is router on a stick: one router port on a
  trunk, split into a logical subinterface per VLAN, each with its VLAN's gateway address. The second is to
  route inside the switch itself, with a virtual router port per VLAN. Some vendors call that Integrated
  Routing and Bridging, or IRB, and others a Switched Virtual Interface, or SVI. Both do the same job, but the
  second avoids sending every packet up and down one cable.
mark: ["(none)", ["pc1, VLAN 10, 192.168.10.11", "pc2, VLAN 20, 192.168.20.12"], "router, .10.1 and .20.1",
  "(none)", ["trunk: 10, 20", "router, .10.1 and .20.1"], switch, ~, "trunk: 10, 20"]
```

```mermaid
flowchart LR
  P1["pc1, VLAN 10, 192.168.10.11"] --> SW["switch"]
  P2["pc2, VLAN 20, 192.168.20.12"] --> SW
  SW -->|"trunk: 10, 20"| R["router, .10.1 and .20.1"]
```

```play
show: next
say: >-
  Here is router on a stick, one packet at a time. pc1 is 192.168.10.11 in VLAN 10, pc2 is 192.168.20.12 in
  VLAN 20, and r1 has a subinterface in each VLAN. pc1 compares 192.168.20.12 with its own subnet,
  192.168.10.0/24, and finds it is far. So it addresses the frame to its gateway's MAC address, r1's, while
  the IP destination stays pc2. sw1 sends the frame up the trunk with a tag for VLAN 10. r1 receives it on
  subinterface eth1.10, the one with the gateway address 192.168.10.1. r1 looks up 192.168.20.12, and finds
  192.168.20.0/24 directly connected on eth1.20. It writes new Ethernet addresses, source r1 and destination
  pc2, and sends the packet back down the same cable, tagged for VLAN 20. sw1 removes the tag, and sends the
  frame out of eth2, pc2's access port. Notice that the packet crossed the trunk twice: up in VLAN 10, and
  back down in VLAN 20. The IP packet is the same one pc1 sent; only its Ethernet header changed at r1.
card: [0, ~, 1, ~, 2, ~, 3, ~, 4, ~, ~]
mark: ["(none)", [pc1, pc2, r1], pc1, r1, trunk, r1, ~, trunk, pc2, trunk, [pc1, pc2]]
```

Here is router on a stick, one packet at a time. Notice that it crosses the trunk twice: up in
VLAN 10, back down in VLAN 20.

```show
title: pc1 reaches pc2 through a router on a stick
text: pc1 is 192.168.10.11 in VLAN 10; pc2 is 192.168.20.12 in VLAN 20. r1 has a subinterface in each VLAN.
simplifies: One switch, one router and one packet, slowed down. pc1 already knows r1's MAC address from an earlier ARP exchange.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: ".10.11, VLAN 10"}
    pc2: {at: [40, 230], kind: host, label: ".20.12, VLAN 20"}
    sw1: {at: [260, 135], kind: switch}
    r1: {at: [500, 135], label: ".10.1 and .20.1"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: eth1}
    - {a: pc2, b: sw1, a_if: eth0, b_if: eth2}
    - {a: sw1, b: r1, a_if: eth3, b_if: eth1, label: trunk}
start:
  ports:
    r1:eth1: "eth1.10 · eth1.20"
simulate:
  - caption: pc1 compares 192.168.20.12 with its own subnet, 192.168.10.0/24, and finds it is far. So it addresses the frame to its gateway's MAC address, r1, while the IP destination stays pc2.
    send: [{from: pc1, to: sw1, label: "MAC r1 · IP .20.12", color: "#e8590c"}]
  - caption: sw1 sends the frame up the trunk with an 802.1Q tag for VLAN 10. r1 receives it on subinterface eth1.10, the one with the gateway address 192.168.10.1.
    send: [{from: sw1, to: r1, label: "VID 10", color: "#e8590c"}]
  - caption: r1 looks up 192.168.20.12 and finds 192.168.20.0/24 directly connected on eth1.20. It writes new Ethernet addresses (source r1, destination pc2) and sends the packet back down the same cable, tagged for VLAN 20.
    send: [{from: r1, to: sw1, label: "VID 20 · MAC pc2", color: "#e8590c"}]
  - caption: sw1 removes the tag and sends the frame out of eth2, pc2's access port in VLAN 20. The IP packet is the same one pc1 sent; only its Ethernet header changed at r1.
    send: [{from: sw1, to: pc2, label: "IP .20.12", color: "#e8590c"}]
```

```quiz
question: "pc1 (VLAN 10) sends a packet with destination pc2 (VLAN 20) through r1, a router on a stick. How many times does the packet cross the sw1–r1 trunk?"
choices:
  - text: "Twice: up to r1 in VLAN 10, then back down in VLAN 20"
    correct: true
    why: "r1 has one cable with a subinterface per VLAN. Every routed packet arrives on one subinterface and leaves by another, on the same cable."
  - text: "Once: r1 routes it straight to pc2"
    why: "r1 has no cable to pc2; its only link is the trunk. The routed packet has to come back down that trunk to sw1."
  - text: "Never: sw1 sees the VLAN 20 address and switches it directly"
    why: "sw1 is a plain switch here. It keeps the VLANs apart and doesn't read IP addresses, so only the router can carry the packet between VLANs."
```

```quiz
question: "pc1 sends a packet whose IP destination is pc2, 192.168.20.12. What destination MAC address does pc1 put in the frame?"
choices:
  - text: "r1's MAC address, because pc2 is on another subnet"
    correct: true
    why: "pc1 sees that 192.168.20.12 is outside 192.168.10.0/24, so it hands the packet to its gateway. The frame goes to the gateway's MAC; the IP header keeps pc2 as the destination."
  - text: "pc2's MAC address"
    why: "pc1 can't learn pc2's MAC: an ARP broadcast in VLAN 10 never reaches VLAN 20. A host only uses a destination's own MAC when the destination is on its subnet."
  - text: "The broadcast address, so the switch can find pc2"
    why: "Data isn't sent as a broadcast. The broadcast is only for ARP, and here pc1 would ARP for its gateway, not for pc2."
```

## Loops, and why they melt a LAN

People add a second cable between switches so one failure doesn't cut the network. But two paths
make a **loop**, and Ethernet has no defense against one. A frame carries no counter that runs out,
so a broadcast that goes round the loop is copied at every switch and keeps circling, in ever greater
numbers, until the links are full.

Perlman's 1985 paper describes the result as "infinitely
circulating packets" ([Perlman](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf)).

That's a **broadcast storm**, and Cisco notes a network without
spanning tree "can melt down in a fraction of a second"
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html)). MAC tables thrash too, as the same source appears on two ports at once.

```play
zoom: next
say: >-
  People add a second cable between switches, so one failure doesn't cut the network. But two paths make a
  loop, and Ethernet has no defense against one. Three switches cabled in a triangle make exactly such a loop.
mark: [[sw1, sw2], ~, [sw1, sw2, sw3]]
```

```mermaid
flowchart LR
  S1["sw1"] --- S2["sw2"]
  S2 --- S3["sw3"]
  S3 --- S1
```

```play
show: next
say: >-
  Watch one broadcast go round the triangle, with no spanning tree. pc1 sends one ARP broadcast. sw1 floods
  it out of every other port, so one copy goes toward sw2, and one toward sw3. sw2 and sw3 flood too, each out
  of its other port, so copy A goes on toward sw3, and copy B toward sw2. Both copies come back round to sw1,
  still with pc1's source MAC. sw1 now believes pc1 is behind its sw3 port, then behind its sw2 port. The MAC
  table thrashes, as the same source appears on two ports at once. And sw1 floods both copies again, back
  toward pc1 and round the loop. A frame carries no counter that runs out, so the copies keep circling, faster
  and faster, and every new broadcast adds more. Within seconds the links are full. That's a broadcast storm,
  and it takes the whole LAN down.
card: [0, 1, ~, 2, 3, ~, ~, ~, 4, ~, ~]
mark: ["(none)", pc1, [sw2, sw3], [sw2, sw3], sw1, "toward sw2 (wrong)", ~, pc1, "(none)", ~, ~]
```

Watch one broadcast go round a triangle with no spanning tree. Nothing ever stops it.

```show
title: One broadcast becomes a storm
text: Three switches cabled in a triangle, with no spanning tree. pc1 sends one ARP broadcast.
simplifies: Only the first rounds are drawn; a real storm multiplies thousands of times a second.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    sw1: {at: [200, 130], kind: switch}
    sw2: {at: [440, 40], kind: switch}
    sw3: {at: [440, 230], kind: switch}
  links: [pc1-sw1, sw1-sw2, sw2-sw3, sw3-sw1]
tables:
  "sw1: where is pc1's MAC?":
    columns: [MAC address, port]
    rows:
      - ["pc1", "toward pc1"]
simulate:
  - caption: pc1 sends one ARP broadcast. sw1 floods it out of every other port, so one copy goes toward sw2 and one toward sw3.
    send:
      - {from: pc1, to: sw1, label: broadcast, color: "#1c7ed6"}
      - {from: sw1, to: sw2, label: copy A, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: sw3, label: copy B, color: "#1c7ed6", at: 0.7}
  - caption: sw2 and sw3 flood too, each out of its other port. Copy A goes on toward sw3 and copy B toward sw2.
    send:
      - {from: sw2, to: sw3, label: copy A, color: "#1c7ed6"}
      - {from: sw3, to: sw2, label: copy B, color: "#1c7ed6"}
  - caption: Both copies come back round to sw1, still with pc1's source MAC. sw1 now believes pc1 is behind its sw3 port, then behind its sw2 port. Its MAC table thrashes, and it floods both copies again, back out toward pc1 and round the loop.
    send:
      - {from: sw3, to: sw1, label: copy A, color: "#c92a2a"}
      - {from: sw2, to: sw1, label: copy B, color: "#c92a2a"}
    tables: {"sw1: where is pc1's MAC?": {set: [["pc1", "toward sw2 (wrong)"]]}}
  - caption: An Ethernet frame has no hop counter that runs out, so the copies circle for ever, and every new broadcast adds more. Within seconds the links are full and the LAN stops working.
    send:
      - {from: sw1, to: sw2, label: copy B again, color: "#c92a2a"}
      - {from: sw1, to: sw3, label: copy A again, color: "#c92a2a"}
    links: {sw1:sw2: blocked, sw1:sw3: blocked, sw2:sw3: blocked}
```

```quiz
question: "An IP packet caught in a routing loop eventually disappears. Why does a broadcast frame caught in a switching loop not?"
choices:
  - text: "The Ethernet header has no hop counter, so nothing ever tells a switch to drop the frame"
    correct: true
    why: "Routers lower the IP Time to Live at each hop and drop the packet at zero. Ethernet has no such field, so a looping frame is copied for ever."
  - text: "Switches retransmit broadcasts until every host acknowledges them"
    why: "Ethernet has no acknowledgments. The copies multiply only because each switch floods what it receives, and nothing removes them."
  - text: "The broadcast address is never aged out of the MAC table"
    why: "Broadcasts are never in the MAC table; they're always flooded. The storm comes from the loop, not from a table entry."
```

## Spanning tree: agree on a tree

The Spanning Tree Protocol (STP) keeps the spare cables but switches them off until they're needed.
The switches exchange messages called Bridge Protocol Data Units (BPDUs) and agree on a tree: one
path between any two switches, with every extra link **blocked**.

```play
show: Three switches agree on a tree
say: >-
  The Spanning Tree Protocol, or STP, keeps the spare cables, but switches them off until they're needed. The
  switches exchange messages called Bridge Protocol Data Units, or BPDUs, and agree on a tree: one path
  between any two switches, with every extra link blocked. Here is the same triangle again, now with spanning
  tree. Every switch starts by claiming to be the root, and sends BPDUs carrying its own bridge ID. A bridge
  ID is a priority, 32768 by default, then the switch's MAC address. The lowest wins, and becomes the root
  bridge, the trunk of the tree. Here all three priorities tie, so the lowest MAC address wins. sw2 and sw3
  hear BPDUs with sw1's better bridge ID, and accept sw1 as root. Next, each switch picks its best way to the
  root. That port is its root port. The cost of a path adds up per link, and faster links cost less. Here
  every link costs 4, so the direct link to sw1 costs 4, and going round through the other switch costs 8. So
  each one's port facing sw1 becomes its root port. Last, the switches pick one sender per link. On each
  link, the end closer to the root is the designated port. sw1's ports are all designated, because the root
  is closest to itself. On the sw2 to sw3 link, both ends are 4 from the root, a tie. The lower bridge ID
  breaks it, so sw2's end is designated. Any port left over is an alternate, and blocks. So sw3's end becomes
  an alternate port, and discards. When pc1 sends a broadcast now, sw3's alternate port discards it. There is
  exactly one path between any two switches, and the storm can't start.
card: [0, ~, ~, 1, ~, ~, 2, ~, ~, ~, ~, ~, 3, ~, ~, ~, ~, 4, ~, ~, 5, ~]
mark: ["(none)", ~, [sw1, sw2, sw3], ~, ~, ~, sw1, [sw2, sw3], "(none)", ~, cost 4, ~, "root · fwd", "(none)", "desig · fwd", ~, [sw2, sw3],
  sw2, "alt · discard", ~, pc1, "(none)"]
```

1. **Elect a root.** Each switch has a **bridge ID**: a priority (32768 by default), then its MAC
   address. The lowest wins and becomes the **root bridge**, the trunk of the tree.
2. **Pick each switch's best way to the root.** That port is its **root port**. The cost of a path
   adds up per link, and faster links cost less.
3. **Pick one sender per link.** On each link, the end closer to the root is the **designated
   port**. Any port left over is an **alternate**, and blocks.

The original standard, 802.1D, waits about 30 seconds before a port forwards (15 s listening plus 15 s
learning, with default timers), to be sure no loop forms ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html)).
The Rapid Spanning Tree Protocol (RSTP) avoids that wait by having neighbors
agree directly ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)).

Ports that lead to a single PC are marked **edge ports**: a PC can't make a loop,
so they forward at once. **BPDU guard** shuts an edge port if a switch appears on it; **root guard**
stops a port's neighbor from becoming the root.

```play
zoom: next
say: >-
  The original standard, 802.1D, waits about 30 seconds before a port forwards, to be sure no
  loop forms. The Rapid Spanning Tree Protocol, RSTP, settles in a second or two, by having neighbors agree
  directly. Ports that lead to a single PC are marked edge ports. A PC can't make a loop, so they forward at
  once. BPDU guard shuts an edge port if a switch appears on it. Root guard stops a port's neighbor from
  becoming the root.
mark: ["802.1D", RSTP, edge port, ~, BPDU guard, root guard]
```

| Name | What it does |
|---|---|
| 802.1D | the original standard: waits about 30 seconds before a port forwards |
| RSTP | avoids the timer wait, by having neighbors agree directly |
| edge port | leads to a single PC, which can't make a loop, so it forwards at once |
| BPDU guard | shuts an edge port if a switch appears on it |
| root guard | stops a port's neighbor from becoming the root |

<details class="deeper"><summary>Going deeper: what a BPDU carries, and the full tie-break order</summary>

A configuration BPDU is a 35-byte message (36 for RSTP) sent to the reserved multicast MAC
`01:80:c2:00:00:00`, a reserved group address that bridges do not relay under normal operation. It
rides in an 802.2 Logical Link Control (LLC) header, not an EtherType; the Linux bridge sends it with
the LLC_SAP_BSPAN service access point (`0x42`).

| Field | Size | Meaning |
|---|---|---|
| Protocol ID, version, type | 2 + 1 + 1 bytes | version 0 = STP, 2 = RSTP; type `0x00` config, `0x80` topology change notice, `0x02` RSTP |
| Flags | 1 byte | topology change, proposal, agreement, port role, learning, forwarding |
| Root ID | 8 bytes | the bridge this sender believes is root |
| Root path cost | 4 bytes | the sender's cost to that root |
| Bridge ID | 8 bytes | the sender itself |
| Port ID | 2 bytes | 4-bit port priority (default 128) + 12-bit port number |
| Message age, max age, hello, forward delay | 2 bytes each | timers, in 1/256 s; defaults 0, 20 s, 2 s, 15 s |

**The bridge ID.** The 8 bytes are a 4-bit priority, a 12-bit **system ID extension** (the VLAN
number, for per-VLAN spanning tree; 0 here) and the 6-byte MAC. Because the priority only has the
top 4 bits, 802.1Q accepts it only in steps of 4096: 0, 4096, 8192 … 61440 (Table 13-3 of the
clause 13 draft). 32768 is the middle. (The Linux bridge accepts any 16-bit value; these labs keep to the steps.)

**The tie-break order.** Every port compares the BPDUs it hears with what it would send itself. It
goes one field at a time, and lower wins at each step. This is the "priority vector" comparison
(IEEE 802.1Q clause 13.10):

1. lowest root bridge ID;
2. lowest root path cost;
3. lowest bridge ID of the sender;
4. lowest port ID of the sender;
5. lowest port ID of the receiver (only for two cables between the same pair of switches).

**Path costs.** The 16-bit "short" costs of 802.1D are 10 Mb/s = 100, 100 Mb/s = 19 and 1 Gb/s = 4
([Cisco](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/lan-wan/b-lan-wan/m_lsw-span-tree-prot.html)).
Later, 802.1t defined 32-bit "long" costs, and 802.1Q gives them as 20 Tb/s divided by the speed
(1 Gb/s = 20,000, 10 Gb/s = 2,000, 100 Gb/s = 200; Table 13-4 of the clause 13 draft), so fast links no
longer share one value.

The Linux bridge uses a short scale of its own. It reads
each port's speed and sets the cost from this table:

| Speed | 10 Mb/s | 100 Mb/s | 1 Gb/s | 2.5 Gb/s | 5 Gb/s | 10 Gb/s |
|---|---|---|---|---|---|---|
| Linux bridge cost | 100 | 19 | 5 | 4 | 3 | 2 |

The labs' virtual links (veth pairs) report 10 Gb/s, so their ports cost 2. When switches use
different cost scales, the clause 13 draft says explicit configuration is likely to be necessary.

**Port states.** 802.1D had five: disabled, blocking, listening (15 s), learning (15 s),
forwarding; hence the 30 s wait. RSTP merges the first three into **discarding**, and lets a port
skip the waiting with a proposal/agreement handshake on point-to-point links
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)).

</details>

The same triangle again, now with spanning tree. Watch the election, the root ports and the one port
that ends up blocking.

```show
title: Three switches agree on a tree
text: All three switches have priority 32768, so the lowest MAC address decides. Every link costs 4.
simplifies: The election is shown as three rounds; in reality the switches exchange BPDUs every 2 seconds and RSTP settles in about a second.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    sw1: {at: [200, 130], kind: switch, label: "32768.aa:…:01"}
    sw2: {at: [440, 40], kind: switch, label: "32768.aa:…:02"}
    sw3: {at: [440, 230], kind: switch, label: "32768.aa:…:03"}
  links: [pc1-sw1, {sw1-sw2: cost 4}, {sw2-sw3: cost 4}, {sw3-sw1: cost 4}]
tables:
  "Who each switch thinks is root":
    columns: [switch, root, cost to root]
    rows:
      - [sw1, sw1, "0"]
      - [sw2, sw2, "0"]
      - [sw3, sw3, "0"]
simulate:
  - caption: Every switch starts by claiming to be the root and sends BPDUs carrying its own bridge ID.
    send:
      - {from: sw1, to: sw2, label: "BPDU root 01", color: "#1c7ed6"}
      - {from: sw2, to: sw3, label: "BPDU root 02", color: "#1c7ed6"}
      - {from: sw3, to: sw1, label: "BPDU root 03", color: "#1c7ed6"}
  - caption: The priorities tie, so the lowest MAC address wins. sw2 and sw3 hear BPDUs with sw1's better bridge ID and accept sw1 as root. sw1's ports are all designated, because the root is closest to itself.
    send:
      - {from: sw1, to: sw2, label: "BPDU root 01", color: "#1c7ed6"}
      - {from: sw1, to: sw3, label: "BPDU root 01", color: "#1c7ed6"}
    ports:
      sw1:sw2: {text: "desig · fwd", tone: ok}
      sw1:sw3: {text: "desig · fwd", tone: ok}
    tables: {"Who each switch thinks is root": {set: [[sw2, sw1, "4"], [sw3, sw1, "4"]]}}
  - caption: Each of sw2 and sw3 picks its root port, its cheapest way to sw1. The direct link costs 4; going round through the other switch costs 8. So each one's port facing sw1 becomes its root port.
    ports:
      sw2:sw1: {text: "root · fwd", tone: ok}
      sw3:sw1: {text: "root · fwd", tone: ok}
  - caption: On the sw2–sw3 link both ends are 4 from the root, a tie. The lower bridge ID breaks it, so sw2's end is designated. sw3's end is left over, becomes an alternate port and discards.
    ports:
      sw2:sw3: {text: "desig · fwd", tone: ok}
      sw3:sw2: {text: "alt · discard", tone: warn}
    links: {sw2:sw3: blocked}
  - caption: pc1 sends a broadcast again. sw1 floods it toward sw2 and sw3, and sw2 floods it out of its designated port, but sw3's alternate port discards it. There is now exactly one path between any two switches, and the storm can't start.
    send:
      - {from: pc1, to: sw1, label: broadcast, color: "#1c7ed6"}
      - {from: sw1, to: sw2, label: broadcast, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: sw3, label: broadcast, color: "#1c7ed6", at: 0.7}
      - {from: sw2, to: sw3, label: broadcast, color: "#1c7ed6", at: 1.4, drop: "alternate: discarding"}
```

```quiz
question: "In the triangle, why is it sw3's end of the sw2–sw3 link that blocks, and not sw2's?"
choices:
  - text: "Both ends are the same cost from the root, and sw2 has the lower bridge ID, so sw2's end is designated"
    correct: true
    why: "On each link the end closer to the root is designated. When the costs tie, the lower bridge ID wins; the end left over becomes the alternate port and discards."
  - text: "sw3 has the highest MAC address, so all of its ports block"
    why: "Only one port on sw3 blocks. Its root port, facing sw1, forwards, or sw3 couldn't reach the rest of the network at all."
  - text: "The link furthest from pc1 is always the one that blocks"
    why: "Spanning tree measures everything from the root bridge, not from any host. Where the hosts are plays no part in the election."
```

```quiz
question: "The sw1–sw2 cable fails. What does spanning tree do with sw3's alternate port?"
choices:
  - text: "It becomes a forwarding port, so sw2 reaches the root through sw3"
    correct: true
    why: "The blocked port was a spare kept for exactly this. Spanning tree recomputes the tree, sw2's root port moves to its sw3 link, and sw3's end must forward for that path to work."
  - text: "It stays blocked, so sw2 is cut off until the cable is fixed"
    why: "Keeping a spare that never turns on would defeat the point of the second cable. Spanning tree re-runs the election and unblocks the port."
  - text: "sw2 becomes the new root"
    why: "sw1 is still alive with the lowest bridge ID, and still reachable through sw3. The root only changes when the root itself goes away or a better one appears."
```

## Two cables, one link: LACP

Spanning tree keeps a second cable idle, which wastes it. A **Link Aggregation Group (LAG)** bundles
several cables into one logical link, so both carry traffic, and spanning tree sees a single link
and blocks nothing. Each cable in the LAG is a **member**. The two ends agree on the LAG with the Link Aggregation Control Protocol
(LACP), which also notices when a member fails.

A LAG doesn't split one conversation across its cables, because that could reorder packets; keeping
packets in order was a stated goal of the 802.3 trunking work ([Congdon, 1997](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/pctrunk.pdf)). It
**hashes** each flow, from its addresses and (in some modes) ports, onto one member
([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)).

Many flows spread out; one big
download still uses one cable. It's like a supermarket with four checkouts: more customers get served,
but each customer still waits in line at one checkout.

<details class="deeper"><summary>Going deeper: what an LACP message carries</summary>

LACP began as IEEE 802.3ad, Clause 43 of 802.3, which is why Linux still calls the mode
`802.3ad`; it was later spun out of 802.3 as IEEE 802.1AX ([Frazier, 2007](https://www.ieee802.org/3/hssg/public/apr07/frazier_01_0407.pdf)). Each switch sends a **Link Aggregation Control Protocol Data Unit (LACPDU)** on every
member cable to the reserved MAC `01:80:c2:00:00:02`, EtherType `0x8809` (Slow Protocols), subtype 1.

Each LACPDU describes two ends: the **actor** (me) and the **partner** (who I think is at the other
end of this cable). For each end it carries:

- a system priority and system MAC, together the **System ID**, which says which box this is;
- a **key**, a number naming the LAG the port belongs to;
- a port priority and port number;
- one byte of **state** flags.

| Flag | Set means |
|---|---|
| Activity | active: sends LACPDUs unprompted (passive only answers) |
| Timeout | short timeout: expects LACPDUs every 1 s (fast) rather than every 30 s (slow) |
| Aggregation | this port may be bundled |
| Synchronization | the port is in the right LAG, agreed with the partner |
| Collecting / Distributing | receiving / sending data on this member |
| Defaulted | no LACPDU heard; using default partner values |
| Expired | the partner's information has timed out |

A member carries data once it is synchronized and collecting and distributing. If a
member hears nothing for three intervals (3 s fast, 90 s slow), it leaves the LAG (bond_3ad.c).

Because the partner's System ID is in every message, the Linux driver puts ports with
different partners in different aggregators, so a cable plugged into the wrong switch is not
silently bundled with the others. (An aggregator is the logical interface that collects a LAG's members.)

**LLDP in one paragraph.** Link Layer Discovery Protocol (LLDP) frames (IEEE 802.1AB) go to
`01:80:c2:00:00:0e` by default ([lldpd manual](https://lldpd.github.io/usage.html)), EtherType `0x88CC`
([RFC 7042](https://www.rfc-editor.org/rfc/rfc7042.html)). Each is a list of Type-Length-Value (TLV) records.

Three
are mandatory: Chassis ID, Port ID and Time To Live; the lldpd decoder discards a frame without them
([lldpd source](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c)).

Defaults: one message every 30 s, and the receiver keeps it for 120 s (4 × 30)
before forgetting the neighbor ([IEEE LLDP MIB](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt)). LLDP only announces; it never changes how the switch forwards.

</details>

```play
show: next
say: >-
  Spanning tree keeps a second cable idle, which wastes it. A Link Aggregation Group, or LAG, bundles several
  cables into one logical link, so both carry traffic. Spanning tree sees a single link, and blocks nothing.
  Here sw1 and sw2 are joined by two cables, eth1 and eth2, drawn as one line, because that's how spanning
  tree and the switches' forwarding see it. The two ends agree on the LAG with the Link Aggregation Control
  Protocol, LACP. Each side checks that both cables lead to the same partner with the same settings, and they
  agree to bundle them. A LAG doesn't split one conversation across its cables, because that would reorder
  packets. It hashes each flow, from its addresses and ports, onto one member. pc1 starts a file copy with
  the server, and the hash picks member eth1. Every frame of this flow uses eth1, so they arrive in order.
  pc2 starts another copy, and its addresses hash differently, onto eth2. Many flows spread out, but one big
  download still uses one cable. It's like a supermarket with four checkouts: more customers get served, but
  each customer still waits in line at one checkout. LACP also notices when a cable in the LAG fails. When
  eth1 fails, LACP takes it out of the LAG, and flow A is hashed onto eth2. The LAG stays up, with half the
  capacity. Next to LACP in the labs is the Link Layer Discovery Protocol, LLDP. Each device tells its
  neighbors its name and the port they're plugged into, and that's how you check a cable goes where the
  diagram says.
card: [0, ~, ~, ~, 1, ~, ~, ~, 2, ~, 3, ~, ~, ~, 4, ~, ~, ~]
mark: ["(none)", 2-cable LAG, ~, [eth1, eth2], [sw1, sw2], "LAG · 2 up", "(none)", ~, [pc1, srv],
  ~, pc2, [pc1, pc2], "(none)", ~, "LAG · 1 up", ~, "(none)", [sw1, sw2]]
```

Here is a two-cable LAG at work. The stage draws the LAG as one line, because that's how spanning
tree and the switches' forwarding see it.

```show
title: Two cables, one LAG, flows hashed onto members
text: sw1 and sw2 are joined by two cables, eth1 and eth2, bundled into one LAG.
simplifies: The two member cables are drawn as one line; the table shows which member each flow uses. LACP messages actually repeat every 30 seconds, or every second in fast mode.
stage:
  nodes:
    pc1: {at: [60, 40], kind: host}
    pc2: {at: [320, 40], kind: host}
    sw1: {at: [190, 200], kind: switch}
    sw2: {at: [190, 380], kind: switch}
    srv: {at: [190, 540], kind: host, label: file server}
  links: [pc1-sw1, pc2-sw1, {sw1-sw2: 2-cable LAG}, sw2-srv]
tables:
  "sw1: LAG members":
    columns: [member, state]
    rows:
      - [eth1, "up, not bundled"]
      - [eth2, "up, not bundled"]
  "sw1: which member each flow uses":
    columns: [flow, member]
    rows: []
simulate:
  - caption: sw1 and sw2 send LACP messages on both cables. Each side checks that both cables lead to the same partner with the same settings, and they agree to bundle them.
    send:
      - {from: sw1, to: sw2, label: LACP, color: "#1c7ed6"}
      - {from: sw2, to: sw1, label: LACP, color: "#1c7ed6", at: 0.4}
    tables: {"sw1: LAG members": {set: [[eth1, bundled], [eth2, bundled]]}}
    ports: {sw1:sw2: {text: "LAG · 2 up", tone: ok}}
  - caption: pc1 starts a file copy with srv. sw1 hashes the flow's addresses and ports, and the result picks member eth1. Every frame of this flow uses eth1, so they arrive in order.
    send: [{path: [pc1, sw1, sw2, srv], label: "flow A", color: "#e8590c"}]
    tables: {"sw1: which member each flow uses": {set: [["A: pc1 · srv", eth1]]}}
  - caption: pc2 starts another copy. Its addresses hash differently and pick eth2. Two flows now use both cables, but each flow still uses only one.
    send: [{path: [pc2, sw1, sw2, srv], label: "flow B", color: "#c2255c"}]
    tables: {"sw1: which member each flow uses": {set: [["B: pc2 · srv", eth2]]}}
  - caption: The eth1 cable fails. LACP notices, takes eth1 out of the LAG, and flow A is hashed onto eth2. The LAG stays up, with half the capacity.
    send: [{path: [pc1, sw1, sw2, srv], label: "flow A", color: "#e8590c"}]
    ports: {sw1:sw2: {text: "LAG · 1 up", tone: warn}}
    tables:
      "sw1: LAG members": {set: [[eth1, down]]}
      "sw1: which member each flow uses": {set: [["A: pc1 · srv", eth2]]}
```

```quiz
question: "pc1's file copy is the only flow on a LAG of two 1-gigabit cables. About how fast can it go?"
choices:
  - text: "About 1 gigabit per second: the whole flow is hashed onto one member"
    correct: true
    why: "The hash gives every frame of a flow the same member, so frames arrive in order. One flow therefore can't use more than one cable."
  - text: "About 2 gigabits per second: the LAG splits its frames across both cables"
    why: "Splitting one flow's frames across cables could reorder them, so a LAG never does it. Two cables help many flows, not one."
  - text: "About 0.5 gigabits per second, because the LAG also carries LACP messages"
    why: "LACP sends a small message every second or every 30 seconds; it costs almost nothing. The flow is limited by its one member, at about 1 gigabit."
```

```quiz
question: "Why doesn't spanning tree block one of the two cables between sw1 and sw2 once they form a LAG?"
choices:
  - text: "Spanning tree sees the LAG as one logical link, so there is no loop between the two switches"
    correct: true
    why: "The LAG is a single port as far as spanning tree is concerned. Without the LAG, two parallel cables would be a loop and one would block."
  - text: "Spanning tree is turned off whenever a LAG is configured"
    why: "Spanning tree keeps running and still protects the rest of the network. It simply sees one link here, not two."
  - text: "LACP blocks one of the cables itself"
    why: "LACP bundles the cables so both carry traffic. Blocking one would waste it, which is exactly what the LAG avoids."
```

Next to it in the labs is the Link Layer Discovery Protocol (LLDP): each device tells its neighbors
its name and the port they're plugged into. It's how you check a cable goes where the diagram says.

## Layer 2 security: hosts that lie

A switch trusts what hosts tell it: their source MAC, their Dynamic Host Configuration Protocol
(DHCP) answers, their ARP replies. An attacker on any access port can abuse that trust. Each attack
has a defense the switch can enforce:

```play
zoom: next
say: >-
  A switch trusts what hosts tell it: their source MAC, their DHCP answers, and their ARP replies. An attacker
  on any access port can abuse that trust, and each attack has a defense the switch can enforce. MAC flooding
  fills the table with made-up addresses, until the switch floods everything. The defense is port security,
  a limit on MACs per port. A rogue DHCP server answers new laptops' requests with itself as the gateway. The
  defense is DHCP snooping: only trusted ports may answer. ARP spoofing tells a host that the gateway's IP
  address is at the attacker's MAC. The defense is ARP inspection: replies must match a known binding. And a
  broadcast storm, on purpose or by a loop, is held back by storm control, a rate limit per port. Several of
  these need a hardware switch, not the Linux bridges in the labs, so the labs simulate them step by step.
mark: ["(none)", [Attack, Defense], MAC flooding, "port security: a limit on MACs per port", Rogue DHCP,
  "DHCP snooping: only trusted ports may answer", ARP spoofing, "ARP inspection: replies must match a known binding",
  [Broadcast storm, "storm control: a rate limit per port"], "(none)"]
```

| Attack | What the attacker does | Defense |
|---|---|---|
| MAC flooding | sends frames from thousands of made-up MACs until the table is full and the switch may start flooding frames it can no longer place | **port security**: a limit on MACs per port |
| Rogue DHCP | answers new laptops' DHCP requests with itself as the gateway | **DHCP snooping**: only trusted ports may answer |
| ARP spoofing | tells a host "the gateway's IP address is at my MAC" | **ARP inspection**: replies must match a known binding |
| Broadcast storm | floods broadcasts, on purpose or by a loop | **storm control**: a rate limit per port |

These are switch features, so the labs simulate them step by step on the topology.

<details class="deeper"><summary>Going deeper: why each attack works</summary>

Each attack abuses a design choice that is a feature on a friendly LAN.

- **MAC flooding** works because the FDB has a limited size and learning is automatic. Once it's
  full, new destinations may be flooded as unknown unicast, so the attacker's port can receive
  other people's frames. The `macof` tool from the dsniff toolkit floods a LAN with random source
  MACs; its manual page says some switches "fail open in repeating mode".

- **Rogue DHCP** works because a client chooses among the Offers it receives, and unauthorized
  servers "may be easily set up" ([RFC 2131 §7](https://www.rfc-editor.org/rfc/rfc2131.html#section-7)).
  The Offer's router option (option 3) makes the attacker every client's gateway.
  Its Domain Name System (DNS) option (option 6) can redirect every name lookup.

- **ARP spoofing** works because ARP ([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)) has no
  authentication. RFC 826 tells a host that already has an entry for an address to update it from
  any ARP message naming that address. Linux updates existing entries from gratuitous ARP
  whether or not arp_accept is on ([ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html)).

The defenses build on each other. DHCP snooping records who got which address on which port; ARP
inspection then checks ARP packets against that record ([Cisco](https://www.cisco.com/c/en/us/td/docs/Sanity_test/INC9625337/b_1710_sec_9300_cg1/m9_1710_sec_dynamic_arp_cg.html)).
Without the first, ARP inspection has no bindings to check against, except static ARP access lists.

</details>

```play
show: next
say: >-
  Two of these defenses in action on one switch. srv is the real DHCP server, on a trusted port, and mal is an
  attacker on an ordinary access port. pc1 joins the LAN and broadcasts a DHCP Discover. sw1 floods it, so
  both srv and mal hear the request. Both answer with an Offer. mal's Offer names mal as the gateway, but it
  arrives on eth3, an untrusted port, and server messages are only allowed on trusted ports. So sw1 drops it,
  and srv's Offer, on trusted eth2, passes. When srv's Acknowledgment passes, sw1 writes a binding: this IP
  address belongs to this MAC, on this port. Now mal tries ARP spoofing instead, with a reply that claims
  pc1's address, 192.168.1.50, is at mal's MAC. ARP inspection checks the reply against the bindings. That
  address belongs to pc1 on eth1, so sw1 drops the lie. The defenses build on each other: DHCP snooping
  records who got which address on which port, and ARP inspection checks every packet against that record.
card: [0, ~, 1, ~, 2, ~, ~, 3, 4, ~, ~, ~]
mark: ["(none)", [srv, mal], pc1, [srv, mal], [srv, mal], [mal, untrusted], [srv, trusted], sw1,
  mal, "192.168.1.50", ["192.168.1.50", "pc1's MAC", eth1], "192.168.1.50"]
```

Two of these defenses in action on one switch: DHCP snooping stops a rogue server, then ARP inspection
stops a forged reply.

```show
title: DHCP snooping and ARP inspection stop hosts that lie
text: srv is the real DHCP server on a trusted port. mal is an attacker on an ordinary access port.
simplifies: One switch, slowed down. The DHCP exchange is cut to its Discover, Offer and Acknowledgment, and the gateway is left out.
stage:
  nodes:
    pc1: {at: [40, 135], kind: host, label: new laptop}
    sw1: {at: [280, 135], kind: switch}
    srv: {at: [500, 40], kind: host, label: DHCP server}
    mal: {at: [500, 230], kind: host, label: attacker}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: eth1}
    - {a: srv, b: sw1, a_if: eth0, b_if: eth2}
    - {a: mal, b: sw1, a_if: eth0, b_if: eth3}
start:
  ports:
    sw1:eth1: untrusted
    sw1:eth2: {text: trusted, tone: ok}
    sw1:eth3: untrusted
tables:
  "sw1: snooping bindings":
    columns: [IP address, MAC, port]
    rows: []
simulate:
  - caption: pc1 joins the LAN and broadcasts a DHCP Discover. sw1 floods it, so both srv and mal hear the request.
    send:
      - {from: pc1, to: sw1, label: DISCOVER, color: "#1c7ed6"}
      - {from: sw1, to: srv, label: DISCOVER, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: mal, label: DISCOVER, color: "#1c7ed6", at: 0.7}
  - caption: Both answer with an Offer. mal's Offer names mal as the gateway, but it arrives on eth3, an untrusted port, and server messages are only allowed on trusted ports. sw1 drops it. srv's Offer arrives on trusted eth2 and passes.
    send:
      - {from: mal, to: sw1, label: "OFFER (gw = mal)", color: "#c92a2a", drop: "untrusted port"}
      - {from: srv, to: sw1, label: OFFER, color: "#2b8a3e"}
      - {from: sw1, to: pc1, label: OFFER, color: "#2b8a3e", at: 0.7}
  - caption: When srv's Acknowledgment passes, sw1 writes a binding. This IP address belongs to this MAC, on this port.
    send:
      - {from: srv, to: sw1, label: ACK, color: "#2b8a3e"}
      - {from: sw1, to: pc1, label: "ACK 192.168.1.50", color: "#2b8a3e", at: 0.7}
    tables: {"sw1: snooping bindings": {set: [[192.168.1.50, "pc1's MAC", eth1]]}}
  - caption: mal tries ARP spoofing instead, sending a reply that claims 192.168.1.50 is at mal's MAC. ARP inspection checks the reply against the bindings; that address belongs to pc1 on eth1, so sw1 drops the lie.
    send: [{from: mal, to: sw1, label: "ARP: .50 is at mal", color: "#c92a2a", drop: "no binding"}]
```

```quiz
question: "mal sends a DHCP Offer on its access port, eth3. Why does sw1 drop it while srv's Offer passes?"
choices:
  - text: "Only trusted ports may carry DHCP server messages, and only srv's port is trusted"
    correct: true
    why: "DHCP snooping doesn't judge the contents; it judges where a server message came in. An Offer arriving on an untrusted access port is dropped."
  - text: "mal's Offer arrived second, and only the first Offer is accepted"
    why: "Order has nothing to do with it; a rogue server that answers first is exactly the danger. The port it arrives on decides."
  - text: "sw1 knows srv's IP address is the real server"
    why: "Snooping is configured per port, not per server address. An attacker can copy any IP address, but can't move to the trusted port."
```

```quiz
question: "ARP inspection drops mal's reply claiming 192.168.1.50 is at mal's MAC. What does it check the reply against?"
choices:
  - text: "The binding table that DHCP snooping built from real Acknowledgments"
    correct: true
    why: "The binding says 192.168.1.50 belongs to pc1's MAC on eth1. A reply that pairs the address with any other MAC or port doesn't match, so it's dropped."
  - text: "The switch's MAC table"
    why: "The MAC table maps MACs to ports but knows nothing about IP addresses, so it can't tell which MAC owns 192.168.1.50."
  - text: "pc1's ARP cache"
    why: "The switch can't see inside pc1. It needs its own record of who owns which address, which is what the snooping bindings give it."
```

## Seen in a running lab

In `switching-mac-learning`, sw2 is a Linux bridge with pc3 on `eth1` and the link to sw1 (where pc1
sits) on `eth3`. Its table of learned addresses starts empty. One ping from pc1 to pc3 is enough to
fill it, and `-s` adds each entry's timers:

```play
zoom: next
say: >-
  In the MAC learning lab, sw2 is a Linux bridge, with pc3 on eth1, and the link to sw1, where pc1 sits, on
  eth3. Its table of learned addresses starts empty: the first command prints nothing. One ping from pc1 to
  pc3 is enough to fill it. Five seconds later, sw2 has learned two addresses, from the source MACs of the
  frames it saw. pc1, ending one one, sits behind eth3, because its frames arrive over the link from sw1. pc3,
  ending one three, sits on eth1. The used figures, five and five, count the seconds since the entry was last
  used to forward a frame, and since it was last refreshed. The last line shows the aging time, in hundredths
  of a second: 30000 is the 300 seconds from earlier. If neither host talks for 300 seconds, both lines
  disappear.
mark: ["(none)", "sw2# bridge fdb show br br0 dynamic", "pc1# ping -c 1 192.168.1.13",
  ["02:00:00:00:00:11 dev eth3", "02:00:00:00:00:13 dev eth1"], "02:00:00:00:00:11 dev eth3",
  "02:00:00:00:00:13 dev eth1", used 5/5, "ageing_time 30000", ["02:00:00:00:00:11 dev eth3", "02:00:00:00:00:13 dev eth1"]]
```

```text
sw2# bridge fdb show br br0 dynamic
sw2#
pc1# ping -c 1 192.168.1.13
64 bytes from 192.168.1.13: icmp_seq=1 ttl=64 time=0.140 ms
(five seconds later)
sw2# bridge -s fdb show br br0 dynamic
02:00:00:00:00:11 dev eth3 used 5/5 master br0
02:00:00:00:00:13 dev eth1 used 5/5 master br0
sw2# ip -d link show br0 | grep -o "ageing_time [0-9]*"
ageing_time 30000
```

The first command prints nothing: no learned entries yet. After the ping, sw2 has learned two
addresses from the source MACs of the frames it saw. pc1 (`...:11`) sits behind `eth3`, because its
frames arrive over the link from sw1, and pc3 (`...:13`) sits on `eth1`. `used 5/5` are the entry's "used" and "updated" ages in seconds ([iproute2](https://github.com/iproute2/iproute2/blob/main/bridge/fdb.c)). The aging
time is shown in hundredths of a second: 30000 is the 300 seconds from above. If neither host talks
for 300 seconds, both lines disappear.

## Summary

- A switch fills its MAC table by reading the source address of every frame that arrives, and forwards by looking up the destination address.
- When the destination is unknown, or the frame is a broadcast, the switch floods it out of every port except the one it came in on. Entries that go quiet age out.
- A VLAN cuts one switch into several LANs. Each VLAN has its own MAC table and is its own broadcast domain.
- A trunk carries many VLANs over one cable by adding a 4-byte 802.1Q tag to each frame. The native VLAN travels untagged, and both ends must agree on it.
- Traffic between VLANs needs a router with an address in each VLAN: router on a stick, or a virtual router port inside the switch.
- An Ethernet frame has no hop counter, so a loop turns one broadcast into a storm. Spanning tree elects a root bridge and blocks every extra link.
- A LAG makes several cables one logical link, so spanning tree blocks none of them. Each flow is hashed onto one member, so one flow never gets more than one cable's speed.
- A switch trusts what hosts tell it. Port security, DHCP snooping, ARP inspection and storm control each limit one way to abuse that trust.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MAC table (forwarding database) | the list of which MAC address lives behind which port | How a switch learns |
| Flooding | sending a frame out of every port except the one it came in on | Flooding and forgetting |
| Broadcast domain | the set of hosts a broadcast reaches: exactly one LAN | Flooding and forgetting |
| Aging | removing an entry when the switch hears nothing from its address for a while | Flooding and forgetting |
| Access port | a port that belongs to one VLAN and leads to one host | VLANs: one switch, many LANs |
| Trunk | one cable that carries many VLANs, marking each frame with its VLAN | Trunks: many VLANs on one cable |
| Native VLAN | the one VLAN that may cross a trunk untagged | Trunks: many VLANs on one cable |
| Subinterface | one logical part of a router port, with one VLAN's gateway address | Between VLANs: a router |
| Broadcast storm | a broadcast copied round a loop in ever greater numbers until the links are full | Loops, and why they melt a LAN |
| Root bridge | the switch with the lowest bridge ID, from which the tree is measured | Spanning tree: agree on a tree |
| Link Aggregation Group (LAG) | several cables that work as one logical link | Two cables, one link: LACP |
| DHCP snooping | a switch rule that lets only trusted ports answer DHCP requests | Layer 2 security: hosts that lie |

## Check your understanding

1. A switch has just been powered on. `pc1` sends a frame to `pc2`. What does the switch learn, and
   where does the frame go?

   <details class="deeper"><summary>Answer</summary>

   It learns `pc1`'s MAC address on the port the frame came in on. `pc2` isn't in the table yet, so
   the frame is flooded out of every other port. `pc2`'s reply teaches the switch where `pc2` is.

   </details>

2. `pc1` is in VLAN 10 and `pc2` in VLAN 20, on the same switch. Does an ARP broadcast from `pc1`
   reach `pc2`?

   <details class="deeper"><summary>Answer</summary>

   No. Each VLAN is its own broadcast domain. To reach `pc2`, `pc1` sends to its gateway, a router
   with an address in both VLANs.

   </details>

3. Three switches are cabled in a triangle, all with priority 32768. Which becomes the root, and how
   many links end up blocked?

   <details class="deeper"><summary>Answer</summary>

   The one with the lowest MAC address, because the priorities tie. One link is blocked at one end:
   a triangle has three links and a tree joining three switches needs two.

   </details>

4. Two 1-gigabit cables form a LAG. Can one file copy reach 2 gigabits per second?

   <details class="deeper"><summary>Answer</summary>

   Usually not. The whole flow hashes onto one member, so it's limited to that cable. Many flows
   together can use both.

   </details>

## Where you'll see this

- `switching-reading-ethernet-vlans`: deep dive on Ethernet frames, FDB learning/flooding/aging,
  802.1Q tags, native VLANs and inter-VLAN routing.
- `switching-mac-learning`, `switching-mac-flooding`, `switching-mac-ageing`: the MAC table, flooding
  and aging.
- `switching-vlans-access`, `switching-vlans-trunks`, `switching-vlans-native`: access ports,
  802.1Q tags and the native VLAN.
- `switching-inter-vlan-routing-gateway`, `switching-inter-vlan-routing-router-on-a-stick`,
  `switching-inter-vlan-routing-irb`: a gateway per VLAN, subinterfaces and IRB.
- `switching-reading-spanning-tree`: deep dive on broadcast storms, BPDU fields, STP tie-breakers,
  RSTP sync and spanning tree guards.
- `switching-spanning-tree-root`, `switching-spanning-tree-costs`, `switching-spanning-tree-guards`:
  root election, port roles, RSTP and the guards.
- `switching-reading-lacp-lldp`: deep dive on LACP negotiation, state flags, per-flow hashing and
  LLDP fields.
- `switching-lacp-lldp-lag`, `switching-lacp-lldp-hashing`, `switching-lacp-lldp-lldp`: LAGs,
  hashing and LLDP.
- `switching-reading-l2-security`: deep dive on MAC flooding, rogue DHCP, ARP spoofing, Router
  Advertisement Guard (RA-Guard) and storm control.
- `switching-l2-security-port-security`, `switching-l2-security-dhcp-snooping`,
  `switching-l2-security-arp-inspection`: the attacks and their defenses.
- `switching-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Robert M. Metcalfe and David R. Boggs, ["Ethernet: Distributed Packet Switching for Local Computer Networks"](https://www.cs.cornell.edu/courses/cs414/2004fa/papers/ethernet/ethernet.htm), Communications of the ACM 1976: the shared passive Ether, an operating Ethernet of 100 nodes along a kilometer of coaxial cable, the 3 Mbit/s design rate, collisions and random retransmission, stations dividing the bandwidth more finely, the packet filter between segments, and the normal acceptance of only matching addresses (How a switch learns; Introduction)
- [RFC 4188 §dot1dTpAgingTime](https://www.rfc-editor.org/rfc/rfc4188.html): aging time 10–1,000,000 s, 802.1D-1998 recommends 300 s (Going deeper: the frame)
- [Linux kernel `net/bridge/br_if.c`, `port_cost()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_if.c): the Linux bridge's speed-to-cost table (Going deeper: BPDU)
- [Linux kernel `net/bridge/br_fdb.c`, `hold_time()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): aging uses the forward delay during a topology change (Going deeper: flooding)
- [IEEE 802.1 working group, 802.1Q clause 13 text (aq-seaman-merged-spanning-tree-protocols-1108), §13.10](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): priority vectors and their comparison (Going deeper: BPDU)
- [IEEE 802.1 working group, 802.1Q clause 14 BPDU encoding (aq-seaman-merged-bpdu-encoding-0509), §14.2.7, §14.3–14.4](https://www.ieee802.org/1/files/public/docs2009/aq-seaman-merged-bpdu-encoding-0509.pdf): Port Identifier 4 + 12 bits, BPDU types and lengths (Going deeper: BPDU)
- [Linux kernel `drivers/net/bonding/bond_3ad.c`](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c): LACP group address, 1 s / 30 s periodic times and 3× timeouts (Going deeper: LACP)
- [IEEE LLDP-V2-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt): 30 s interval, hold multiplier 4, TTL 120 s (Going deeper: LACP)
- [macof(8)](https://manpages.debian.org/bookworm/dsniff/macof.8.en.html): the dsniff MAC flooder (Going deeper: attacks)
- [Linux ip-sysctl, `arp_accept`](https://docs.kernel.org/networking/ip-sysctl.html): existing ARP entries are updated by gratuitous ARP whatever the setting (Going deeper: attacks)
- [RFC 2132 §3.5, §3.8](https://www.rfc-editor.org/rfc/rfc2132.html): DHCP router (3) and DNS server (6) options (Going deeper: attacks)
- [Linux bridge documentation](https://docs.kernel.org/networking/bridge.html): IEEE 802.1Q-2022, Bridges and Bridged Networks, defines bridges that filter and forward frames by destination MAC address (Introduction)
- [Docker, bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/): a bridge network uses a software bridge, the Linux bridge, so containers on the same bridge network communicate, isolated from other bridges (Introduction)
- [RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3): VLANs for broadcast isolation in Layer 2 data centers; the 12-bit VLAN ID and its 4094 limit, inadequate for multi-tenant clouds (Introduction)
- [IT History Society, W. David Sincoskie](https://www.ithistory.org/node/31201): moved to the newly formed Bellcore in 1984; credited as the inventor of the VLAN (Introduction)
- W. D. Sincoskie and C. J. Cotton, ["Extended Bridge Algorithms for Large Networks"](https://doi.org/10.1109/65.3233), IEEE Network 2(1), 1988: the title, venue and year only; the paper itself could not be opened (Introduction)
- [IEEE 802.1Q-1998 catalog page](https://standards.ieee.org/standard/802_1Q-1998.html): approved December 1998, published March 1999 (Introduction)
- [IEEE 802.3ac-1998 catalog page](https://standards.ieee.org/standard/802_3ac-1998.html) and [802.3as overview](https://www.ieee802.org/3/as/public/0607/802.3as_overview.pdf): VLAN tagging added to 802.3 in 1998; frame fields, 64-byte minimum, 1518-byte and 1522-byte maximums (Going deeper: the frame, the tag)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): data field of 46 to 1500 octets, padded (Going deeper: the frame)
- [RFC 7042](https://www.rfc-editor.org/rfc/rfc7042.html): Group and Local bits of a MAC address; EtherTypes 0x8100, 0x88A8, 0x88CC (Going deeper: the frame, the tag, LACP)
- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.4) and [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541.html): IPv4 multicast MAC addresses; flooding without snooping (Going deeper: flooding)
- [IEEE 802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf): shared and independent VLAN learning, filtering identifiers (Going deeper: the frame)
- [IEEE 802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf) and [IEEE 802.1 VLAN tagging presentation](https://www.ieee802.org/1/files/public/docs2009/ba-cgunther-vlan-tagging-0309.pdf): PVID and untagged sets; VID 0 and 4095 (Going deeper: the tag)
- [Wireshark VLAN page](https://wiki.wireshark.org/VLAN): tag fields; CFI replaced by DEI (Going deeper: the tag)
- [Linux ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): vlan_default_pvid (Going deeper: the tag)
- Radia Perlman, ["An Algorithm for Distributed Computation of a Spanning Tree in an Extended LAN"](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf), SIGCOMM 1985: loops cause "infinitely circulating packets" (Loops)
- Cisco, [Understand and Tune Spanning Tree Protocol Timers](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html): 2 s, 20 s and 15 s default timers; 15 s listening plus 15 s learning (Spanning tree)
- Cisco, [Understanding Rapid Spanning Tree Protocol](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html): discarding state, edge ports, proposal and agreement on point-to-point links (Spanning tree)
- Cisco, [Spanning Tree Protocol problems and related design considerations](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html): a network without spanning tree "can melt down in a fraction of a second" (Loops)
- Cisco, [Spanning Tree Protocol configuration guide](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/lan-wan/b-lan-wan/m_lsw-span-tree-prot.html): short path costs 100, 19 and 4; long costs defined by 802.1t (Going deeper: BPDU)
- Cisco, [Nexus 9000 Cloud Scale ASIC CRC tracing](https://www.cisco.com/c/en/us/support/docs/switches/nexus-9000-series-switches/216239-nexus-9000-cloud-scale-asic-crc-identifi.html): cut-through versus store-and-forward and bad frames (Going deeper: the frame)
- Cisco, [Dynamic ARP Inspection](https://www.cisco.com/c/en/us/td/docs/Sanity_test/INC9625337/b_1710_sec_9300_cg1/m9_1710_sec_dynamic_arp_cg.html): checks ARP against the DHCP snooping binding database (Going deeper: attacks)
- [RFC 2131 §7](https://www.rfc-editor.org/rfc/rfc2131.html#section-7) and [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): DHCP security considerations; ARP table update rule (Going deeper: attacks)
- [lldpd manual](https://lldpd.github.io/usage.html) and [lldpd source](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c): LLDP destination address 01:80:c2:00:00:0e, 30 s interval, TTL 120 s; frames without Chassis ID, Port ID and TTL are discarded (Going deeper: LACP)
- [Linux bonding documentation](https://docs.kernel.org/networking/bonding.html) and Paul Congdon, ["Port Trunking for Server Access"](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/pctrunk.pdf): hash policies; packets not reordered (LACP)
- Howard Frazier, ["IEEE 802.3ad Link Aggregation (LAG)"](https://www.ieee802.org/3/hssg/public/apr07/frazier_01_0407.pdf), 2007: Clause 43 of 802.3, being spun out as 802.1AX (Going deeper: LACP)
- [iproute2 bridge/fdb.c](https://github.com/iproute2/iproute2/blob/main/bridge/fdb.c): the used and updated ages printed by bridge -s fdb (Seen in a running lab)
