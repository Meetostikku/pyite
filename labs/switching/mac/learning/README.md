# Learning from source addresses

## Introduction

**What a switch does.** A switch joins the machines of one local area network (LAN), and it has one
job: get each Ethernet frame to the right port. To do that it has to know where every machine is,
and nobody tells it. It learns, by reading the source Media Access Control (MAC) address of every
frame that arrives, and keeps what it learns in a table.

**Where it came from.** The switching primer, `switching-primer`, tells the module's story: the first
Ethernet of 1976 was one shared cable, and its designers already sketched a filter between two
segments that passes a packet across only when its destination is on the other side. By 1985 the
boxes that joined LANs were **transparent bridges**. Each one listened to every packet on each of its
links, forwarded it onto the others, and learned where stations were so it wouldn't send traffic onto
a link for nothing. The stations needed no change at all
([Perlman, 1985](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf)). A switch is such a
bridge, and this lab watches the learning.

**Where it's used today.** The switches in this lab are Linux bridges, the kernel's own switch,
whose documentation starts from the current bridge standard, Institute of Electrical and
Electronics Engineers (IEEE) 802.1Q-2022. The same bridge
joins containers: Docker's bridge networks are Linux bridges that let containers on one network
talk to each other ([Docker, bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/)).

**Where this lab fits.** This is the module's first hands-on lab, after `switching-primer` and
`switching-reading-ethernet-vlans`, and the first of three on the MAC table. Here the switches learn;
`switching-mac-flooding` shows what they do with a destination they haven't learned, and
`switching-mac-ageing` how they forget.

## Before you start

- `basics-packets`: frames, Media Access Control (MAC) addresses, and how the Address Resolution
  Protocol (ARP) finds a MAC address from an Internet Protocol (IP) address.

No switch knowledge is assumed.

Open each switch's node window. Its **Switch** view shows its ports and its MAC table live. `eth0`
is the lab's management network: ignore it.

## Scenario

A small office has two rooms, each with a switch, and one cable between the switches. Four machines
share one local area network (LAN). Everything already works, but nobody told either switch where
the machines are. In this lab you watch them work it out.

| Node | Role | MAC address | IP address | Plugged into |
|---|---|---|---|---|
| `pc1` | PC, room A | `02:00:00:00:00:11` | `192.168.1.11/24` | sw1 eth1 |
| `pc2` | PC, room A | `02:00:00:00:00:12` | `192.168.1.12/24` | sw1 eth2 |
| `pc3` | PC, room B | `02:00:00:00:00:13` | `192.168.1.13/24` | sw2 eth1 |
| `pc4` | log recorder, room B | `02:00:00:00:00:14` | `192.168.1.14/24` | sw2 eth2 |
| `sw1`, `sw2` | switches | (no address needed) | | joined by sw1 eth3 – sw2 eth3 |

Each machine has a MAC address on its network card and an IP address. The MAC addresses are easy to
read: the last two digits match the IP address.

## Concepts for this lab

A switch has one job: get each frame to the right port. This section covers what it reads in a
frame and the table it keeps. For a full walkthrough with worked examples, see
`switching-reading-ethernet-vlans`.

**The Ethernet II frame.** Every frame on this LAN starts with a 14-byte header. It holds three
things:

- a 6-byte destination MAC address: who the frame is for;
- a 6-byte source MAC address: who sent it;
- a 2-byte EtherType: what is inside (`0x0800` for IPv4, set by Request for Comments (RFC) 894; `0x0806` for ARP, per the kernel's if_ether.h).

At the end, a 4-byte Frame Check Sequence (FCS) lets the switch check that the frame wasn't
corrupted on the wire before it handles it.

```figure
type: header
title: Ethernet II frame
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, short: Dst MAC, bits: 48, about: "6-byte MAC address of the receiver on this LAN; switches look it up in their MAC table"}
  - {name: Source MAC, short: Src MAC, bits: 48, highlight: true, about: "6-byte MAC address of the sender; switches learn (MAC → ingress port) from this field"}
  - {name: EtherType, bits: 16, about: "Identifies the payload protocol (e.g. 0x0800 IPv4, 0x0806 ARP)"}
  - {name: Payload, bytes: "46-1500", about: "Upper-layer packet (padded to 46 bytes minimum)"}
  - {name: Frame Check Sequence, short: FCS, bits: 32, about: "A cyclic redundancy check (CRC-32) used to detect corrupted frames"}
```

**One machine, a group, or everyone.** A MAC address is 48 bits long. A **unicast** address names
one network card. The all-ones address, `ff:ff:ff:ff:ff:ff`, is the **broadcast**: it is for every
host on the LAN. Two bits of the first byte tell the kinds apart:

| Bit of the first byte | Name | `0` means | `1` means |
|---|---|---|---|
| bit 0 (lowest) | Group bit | unicast: one card | multicast: a group (broadcast is the group "everyone") |
| bit 1 | Local bit | globally unique, from the maker's registered prefix | set locally, in software |

Every `02:...` address in this lab has the Local bit set and the Group bit clear. The next lab looks
at this more closely.

**The MAC table.** A switch keeps a table of where each machine is. The Institute of Electrical and
Electronics Engineers (IEEE) standard 802.1Q calls it the filtering database. Linux calls it
the **forwarding database (FDB)**. Each row records:

- a MAC address;
- the switch port it was heard on;
- whether it is dynamic (learned) or static (configured by hand);
- an age timer (300 seconds by default).

**The four-step forwarding loop.** Every time a valid frame enters on a port, say port P, the switch
runs the same loop:

1. **Learn:** read the *source* MAC address and record `source MAC -> port P` in the FDB. This
   resets the entry's age timer. If that MAC was on another port before, the switch overwrites the
   port at once (a **MAC move**).
2. **Lookup:** search the FDB for the *destination* MAC address.
3. **Forward, filter, or flood:**
   - found on a different port Q: send the frame out of port Q only;
   - found on port P, where it came in: drop (filter) it;
   - unknown, or a broadcast: **flood** a copy out of every other active port.
4. **Age:** delete any dynamic entry whose machine hasn't sent a frame for the aging time (300 s).

**ARP: the first frames you'll see.** An Ethernet frame needs a destination MAC. pc1 knows pc3's IP
address but not its MAC, so it asks first. It sends an ARP **request** to the whole LAN: a broadcast
frame (`dst ff:ff:ff:ff:ff:ff`) saying "who has `192.168.1.13`? Tell `192.168.1.11`".

Every machine
receives it, but only pc3 owns that address. So only pc3 answers, with a **unicast** ARP **reply**
straight back to pc1's MAC: "`192.168.1.13` is at `02:00:00:00:00:13`". pc1 caches the answer and
sends the pings.

Keep the loop above in mind: in Task 1 you'll predict what these two frames teach
each switch.

<details class="deeper"><summary>Going deeper: the 28 bytes of an ARP message</summary>

ARP (RFC 826) sits directly in an Ethernet frame with EtherType `0x0806`; it
has no IP header. For IPv4 over Ethernet its body is always 28 bytes, padded to the 46-byte minimum
payload on the wire:

| Field | Size | pc1's request | pc3's reply |
|---|---|---|---|
| Hardware type | 2 bytes | `1` (Ethernet) | `1` |
| Protocol type | 2 bytes | `0x0800` (IPv4) | `0x0800` |
| Hardware / protocol address length | 1 + 1 bytes | `6`, `4` | `6`, `4` |
| Operation | 2 bytes | `1` request | `2` reply |
| Sender MAC | 6 bytes | `02:00:00:00:00:11` | `02:00:00:00:00:13` |
| Sender IP | 4 bytes | `192.168.1.11` | `192.168.1.13` |
| Target MAC | 6 bytes | `00:00:00:00:00:00` (unknown) | `02:00:00:00:00:11` |
| Target IP | 4 bytes | `192.168.1.13` | `192.168.1.11` |

Two details matter later in the module. First, the receiver of a request learns the sender's MAC
from the **Sender** fields, so pc3 can reply without asking back. Second, nothing in ARP is
authenticated: any machine can send a reply with any Sender IP. That is the root of ARP spoofing
(the Layer 2 security series). The switch, meanwhile, never reads these 28 bytes. It learns only
from the Ethernet header around them.

</details>

## How a switch learns

When a frame comes in, a switch sends it out of the port that leads to its destination. To know
which port that is, it reads the **source** address of every frame that arrives. If a frame from
`02:00:00:00:00:11` arrives on eth1, that machine must be reachable through eth1. The switch writes
that down in its **MAC address table**.

It's like a mail room clerk who notes which desk each letter came *from*. Before long the clerk knows
where everyone sits, without anyone handing over a seating plan.

```mermaid
flowchart TD
  A[frame arrives on a port] --> B[learn: source MAC is on this port]
  B --> C{destination in the table?}
  C -->|yes| D[send out that one port]
  C -->|no, or broadcast| E[flood: send out every other port]
```

An entry is three things: a MAC address, a port, and how long ago it was last heard. Linux calls the
table the FDB, which is why its command is `bridge fdb`. A port can have *many* MAC addresses behind
it: from sw2's point of view, everything in room A is "out of eth3".

```show
title: The first ping starts with a broadcast
text: pc1 doesn't know pc3's MAC yet, so it asks everyone (ARP). Only pc3 answers, straight back to pc1.
simulate:
  - caption: "pc1 wants to ping pc3, 192.168.1.13, but doesn't know its MAC, so it sends an ARP request to the broadcast MAC. Each switch learns pc1's source MAC, 02:00:00:00:00:11, on its ingress port and floods the broadcast out of every other port."
    send:
      - path: [pc1, sw1, pc2]
        label: "ARP: who has .13?"
        color: "#1c7ed6"
        pdu: {proto: ARP Request, Source MAC: 02:00:00:00:00:11, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.1.11, Target IP: 192.168.1.13}
        tag: [Destination MAC, Target IP]
      - {path: [pc1, sw1, sw2, pc3], label: "ARP: who has .13?", color: "#1c7ed6"}
      - {path: [pc1, sw1, sw2, pc4], label: "ARP: who has .13?", color: "#1c7ed6"}
    ports: {sw1:eth1: {text: "learned …:11", tone: info}, sw2:eth3: {text: "learned …:11", tone: info}}
  - caption: "pc2 and pc4 don't own 192.168.1.13 and ignore the request. pc3 does, and answers with a unicast ARP reply to …:11. Both switches already know where …:11 lives, so the reply goes straight back, and each learns pc3's MAC on the way."
    send:
      - path: [pc3, sw2, sw1, pc1]
        label: "ARP: .13 is …:13"
        color: "#2b8a3e"
        pdu: {proto: ARP Reply, Source MAC: 02:00:00:00:00:13, Destination MAC: 02:00:00:00:00:11, Sender IP: 192.168.1.13, Target IP: 192.168.1.11}
        tag: [Source MAC, Destination MAC]
    ports: {sw2:eth1: {text: "learned …:13", tone: info}, sw1:eth3: {text: "learned …:13", tone: info}}
  - caption: "Now pc1 sends the ping, an Internet Control Message Protocol (ICMP) echo request, to pc3's MAC. Both switches know it, so each sends the frame out of one port only, and pc2 and pc4 never see it."
    send:
      - path: [pc1, sw1, sw2, pc3]
        label: "ICMP echo"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: 02:00:00:00:00:11, Destination MAC: 02:00:00:00:00:13, Source IP: 192.168.1.11, Destination IP: 192.168.1.13}
        tag: [Destination MAC]
  - caption: "pc3's echo reply comes back the same way, one port at a time."
    send:
      - path: [pc3, sw2, sw1, pc1]
        label: "ICMP reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source MAC: 02:00:00:00:00:13, Destination MAC: 02:00:00:00:00:11, Source IP: 192.168.1.13, Destination IP: 192.168.1.11}
        tag: [Destination MAC]
```

**Predict.** Both MAC tables are empty right now. After pc1 pings pc3, which machines will sw2 have
learned, and on which ports? Will either switch know where pc2 is?

**Task 1.** Ping pc3 from pc1.

```bash on:pc1
ping -c 2 192.168.1.13
```

Watch both **Switch** views while it runs, or read sw2's table yourself:

```bash on:sw2
bridge fdb show br br0
```

```vendors
ios-xe:
  cmd: show mac address-table
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-mac.html
junos:
  cmd: show ethernet-switching table
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ethernet-switching-table-qfx-series.html
eos:
  cmd: show mac address-table
  doc: https://www.arista.com/en/um-eos/eos-data-transfer
```

The output also lists a dozen `permanent` lines: the switch's own port addresses and multicast
groups. Skip them. The two learned lines, without a flag, are the ones that matter here:

```text
02:00:00:00:00:11 dev eth3 master br0     ← pc1, behind the uplink
02:00:00:00:00:13 dev eth1 master br0     ← pc3, plugged in directly
```

Each line of `bridge fdb show` carries four fields you'll read throughout this module:

| Field | Example | Meaning |
|---|---|---|
| MAC address | `02:00:00:00:00:11` | The learned source MAC address |
| `dev <port>` | `dev eth3` | The bridge port where frames from that MAC arrived |
| `master <br>` | `master br0` | The Linux bridge instance owning this FDB entry |
| Flags (none, `static`, `permanent`) | *(none)* | No flag = dynamically learned (ages out); `static` = configured by hand; `permanent` = the switch port's own local MAC |

<details class="deeper"><summary>Going deeper: what the Linux bridge does with each frame</summary>

The kernel runs the four-step loop in software. For every frame a bridge port receives, it goes in
this order:

1. **Is it link-local?** The kernel source cites IEEE 802.1D Table 7-10 for the reserved destinations
   `01:80:c2:00:00:00`–`0f`, such as spanning tree, the Link Aggregation Control Protocol (LACP) and
   the Link Layer Discovery Protocol (LLDP).
   - By default the bridge doesn't forward LACP or LLDP frames. It hands them up to the local stack
     (a per-bridge `group_fwd_mask` can override this for some).
   - Spanning tree frames go to the bridge's own spanning tree code. When spanning tree is off, as
     on these switches, the bridge forwards them instead, so other switches can still see a loop.
   - The source address of a link-local frame is still learned. That is why this lab turns LLDP off.

2. **Learn.** If the port has learning on (the default) and the source is unicast, the bridge
   creates or refreshes the entry on this port. An entry is keyed by MAC and Virtual LAN (VLAN), a
   later series. If the entry pointed at another port, it is moved, and the kernel announces the
   change (`bridge monitor fdb` shows it).
3. **Is it for me?** If the destination matches a `permanent` (local) entry, the frame goes up to the
   bridge's own IP stack instead of out of a port.

4. **Look up and send.** A known destination goes out of its one port. An unknown unicast, a
   broadcast or a multicast is flooded to every other port whose flood flags allow it.

Each port has on/off switches for these steps (`learning`, `flood`, `mcast_flood`, `bcast_flood` in
`bridge link`), which the Layer 2 security labs use. A port with learning off never adds entries.
So every frame sent to the machines behind it is flooded, unless you add static entries.

</details>

### What happened

sw2 learned pc1 from pc1's ARP broadcast, which reached it through the uplink (the cable
between the switches), so sw2 filed pc1 under eth3. pc3's reply taught both switches where pc3 is. sw1 has pc1 on eth1 and pc3 on eth3; sw2 has the
mirror image.

Neither switch knows pc2 or pc4. They received the broadcast, but **receiving teaches a switch
nothing**: only frames a machine *sends* do. The next lab is about what that costs. Missed the
animation? Open **Flows → History** and replay the ARP exchange.

Step through the exchange again, this time with both tables beside the topology, so you can see the
moment each entry appears.

```show
title: Replay - what each switch learned, and when
text: The ARP request and reply that started your ping, one frame at a time.
tables:
  "sw1: MAC table":
    columns: [MAC address, port]
    rows: []
  "sw2: MAC table":
    columns: [MAC address, port]
    rows: []
simulate:
  - caption: pc1 broadcasts an ARP request asking who has 192.168.1.13, source MAC 02:00:00:00:00:11. It enters sw1 on eth1, so sw1 learns pc1 behind eth1.
    send: [{from: pc1, to: sw1, label: "ARP: who has .13?", color: "#1c7ed6"}]
    tables: {"sw1: MAC table": {set: [["02:…:11", eth1]]}}
  - caption: A broadcast is always flooded, so sw1 sends copies out of eth2 (pc2) and eth3 (the uplink). sw2 receives its copy on eth3 and learns pc1 behind eth3, because that is the ingress interface it saw.
    send:
      - {from: sw1, to: pc2, label: broadcast, color: "#1c7ed6"}
      - {from: sw1, to: sw2, label: broadcast, color: "#1c7ed6"}
    tables: {"sw2: MAC table": {set: [["02:…:11", eth3]]}}
  - caption: sw2 floods it on, out of eth1 (pc3) and eth2 (pc4). pc3 owns 192.168.1.13; pc4 ignores the request.
    send:
      - {from: sw2, to: pc3, label: broadcast, color: "#1c7ed6"}
      - {from: sw2, to: pc4, label: broadcast, color: "#1c7ed6"}
  - caption: pc3 replies with a unicast frame, source 02:…:13, destination 02:…:11. sw2 learns pc3 behind eth1, finds pc1 behind eth3, and sends the reply out of eth3 alone. pc4 never sees it.
    send: [{from: pc3, to: sw2, label: "ARP reply", color: "#2b8a3e"}, {from: sw2, to: sw1, label: "ARP reply", color: "#2b8a3e", at: 0.7}]
    tables: {"sw2: MAC table": {set: [["02:…:13", eth1]]}}
  - caption: sw1 learns pc3 behind eth3 and delivers the reply out of eth1 alone. pc2 and pc4 only received, so neither table has them.
    send: [{from: sw1, to: pc1, label: "ARP reply", color: "#2b8a3e"}]
    tables: {"sw1: MAC table": {set: [["02:…:13", eth3]]}}
```

```quiz
question: "pc1 is plugged into sw1's eth1, yet sw2's table lists pc1 behind sw2's eth3. Why?"
choices:
  - text: "sw2 only knows the port on which pc1's frames arrive at sw2, and that is its uplink eth3"
    correct: true
    why: "A switch records its own ingress interface for each source address. It can't see the cabling beyond its port, so everything in room A sits behind eth3."
  - text: "sw1 told sw2 where pc1 is"
    why: "Switches don't exchange MAC tables. Each one learns on its own from the source addresses of frames it receives."
  - text: "It's a mistake that clears when the entry ages out"
    why: "It's correct and is exactly how frames for pc1 should leave sw2: out of eth3, toward sw1, which then knows the last step."
```

```quiz
question: "pc2 and pc4 both received pc1's ARP broadcast. Why does neither switch have an entry for them?"
choices:
  - text: "They never sent a frame, and a switch learns only from source addresses"
    correct: true
    why: "Receiving teaches a switch nothing. Until pc2 or pc4 transmits, its MAC never appears as a source, so it never enters a table."
  - text: "Their entries were learned and then aged out at once"
    why: "Aging takes 300 seconds of silence. These entries were never created in the first place."
  - text: "Broadcasts aren't used for learning"
    why: "The broadcast was used for learning: it taught both switches where pc1 is, because pc1 was its source."
```

```quiz
question: "Right after the ping, pc3 sends a frame with destination MAC 02:00:00:00:00:12 (pc2). What does sw2 do with it?"
choices:
  - text: "Floods it out of eth2 and eth3, because pc2 isn't in sw2's table"
    correct: true
    why: "pc2 has never sent anything, so its address is unknown to sw2. An unknown unicast is flooded out of every port except the ingress interface, eth1."
  - text: "Sends it out of eth3 only, since pc2 is in room A"
    why: "sw2 has no way to know pc2 is in room A. It only knows where it has seen sources, and pc2 has never been one."
  - text: "Drops it, since pc2 isn't in the table"
    why: "By default a switch doesn't drop a frame for being unknown. It floods, so the frame still arrives wherever pc2 is."
```

<details class="deeper"><summary>Going deeper: why this lab is so quiet</summary>

A Linux bridge learns from *every* frame, including ones it never forwards, such as Link Layer
Discovery Protocol (LLDP) announcements. This lab turns LLDP and IPv6 off on every node. The
switches also flush their tables after boot. So the tables only fill when you send something.

</details>

## Summary

- A switch learns where a machine is from the source address of the frames it sends. Nobody has to tell it.
- Each entry records a MAC address, the port it was heard on, whether it is learned or static, and an age.
- For every frame the switch learns the source, looks up the destination, and then forwards out of one port, filters, or floods.
- Receiving teaches a switch nothing. After your ping neither switch knew the two PCs that had only received the broadcast.
- A switch sees only its own ports, so everything in the other room sits behind the uplink, and one port can have many addresses.
- The ARP request before the first ping is a broadcast and floods. The reply is a unicast and goes straight back.
- A switch believes every source address it sees, so a forged one moves another machine's entry to the attacker's port.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MAC table (forwarding database, FDB) | the switch's table of MAC addresses and the ports they were heard on | Concepts for this lab |
| Learning | recording the source address of an arriving frame with its port | Concepts for this lab |
| Unicast address | an address that names one network card | Concepts for this lab |
| Broadcast address | the all-ones address, for every host on the LAN | Concepts for this lab |
| Flooding | sending a copy out of every other active port | Concepts for this lab |
| Filtering | dropping a frame whose destination is on the port it came in on | Concepts for this lab |
| Aging | deleting a learned entry whose machine has sent nothing for the aging time | Concepts for this lab |
| MAC move | overwriting the port of an entry when its address shows up on another port | Concepts for this lab |
| Uplink | the cable between the two switches | What happened |
| EtherType | the 2-byte header field that says what is inside the frame | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-mac-learning
```

The checks read live entries, which sw2 forgets after 5 minutes. If they fail, ping again and check
right away. Then go on with **Next lab ▶**.

## Security lens

- A switch believes every source address it sees. A machine that sends frames from thousands of
  made-up addresses fills the table, and the switch floods everything (MAC flooding).
- A machine can also send from *another* machine's address, and the switch moves that address to the
  attacker's port.
- Notice it: `bridge fdb show br br0 | wc -l` jumps, or one address keeps changing port.
- Stop it: limit how many addresses a port may learn (port security, in the Layer 2 security lab).

Here is that second attack step by step: pc4 forges pc1's source address, and sw2 believes it.

```show
title: A forged source address steals pc1's traffic
text: Simulated. Both tables already know pc1 and pc3 from your ping.
start:
  ports:
    sw2:eth3: "02:…:11 here"
tables:
  "sw2: MAC table":
    columns: [MAC address, port]
    rows:
      - ["02:…:11", eth3]
      - ["02:…:13", eth1]
simulate:
  - caption: pc4 sends one frame with a forged source MAC, 02:00:00:00:00:11, pc1's address. It arrives on sw2's eth2, so sw2 does what it always does and moves pc1's entry to eth2. This is a MAC move.
    send: [{from: pc4, to: sw2, label: "src 02:…:11 (forged)", color: "#c92a2a"}]
    ports: {sw2:eth3: null, sw2:eth2: {text: "02:…:11 here", tone: bad}}
    tables: {"sw2: MAC table": {set: [["02:…:11", eth2]]}}
  - caption: pc3 sends its next frame with destination pc1. sw2's lookup now says eth2, so the frame goes to pc4 and never reaches the uplink.
    send: [{from: pc3, to: sw2, label: "dst 02:…:11", color: "#e8590c"}, {from: sw2, to: pc4, label: "dst 02:…:11", color: "#c92a2a", at: 0.7}]
  - caption: When pc1 next sends a frame that crosses sw2, the entry moves back to eth3. The two fight over the entry, and a switch that sees one address flip between ports is showing you this attack.
    send: [{path: [pc1, sw1, sw2], label: "src 02:…:11", color: "#e8590c"}]
    ports: {sw2:eth2: null, sw2:eth3: "02:…:11 here"}
    tables: {"sw2: MAC table": {set: [["02:…:11", eth3]]}}
```

## Further consideration

1. A switch learns from source addresses it never checks. What could one machine do to everyone
   else's traffic by abusing that, and what would you want the switch to do about it?
2. Virtual machines can move between physical hosts while running and may stay silent afterwards. What
   should happen to the old MAC table entry, and who should make it happen?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): Bridges and Bridged Networks; its filtering database is the table this lab calls the MAC table (the kernel's bridge documentation cites this edition)
- [Linux bridge documentation](https://docs.kernel.org/networking/bridge.html): the Linux bridge as a
  switch; IEEE 802.1Q-2022 as the bridge standard (Introduction)
- Radia Perlman, ["An Algorithm for Distributed Computation of a Spanning Tree in an Extended LAN"](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf), ACM SIGCOMM 1985: transparent bridges that listen to every packet, forward it and learn where stations are; stations need no change (Introduction)
- Robert M. Metcalfe and David R. Boggs, ["Ethernet: Distributed Packet Switching for Local Computer Networks"](https://www.cs.cornell.edu/courses/cs414/2004fa/papers/ethernet/ethernet.htm), Communications of the ACM 1976: the shared Ether and the packet filter between segments (Introduction)
- [Docker, bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/): bridge networks use a software bridge, the Linux bridge, so containers on the same network communicate (Introduction)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge fdb show`
- [Linux kernel `net/bridge/br_input.c`, `br_handle_frame()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c): link-local handling, BPDUs forwarded when STP is off, learning from link-local frames (Going deeper: the Linux bridge)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): the ARP packet fields (Going deeper: 28 bytes of ARP)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): EtherType 0x0800 for IP, 46-octet minimum data field
- [Linux include/uapi/linux/if_ether.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_ether.h): ETH_HLEN 14, ETH_FCS_LEN 4, ETH_P_ARP 0x0806
- [RFC 9542 §2.1.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1.1): the group (M) and local (X) bits of the first octet
- [Linux include/linux/if_bridge.h/net/bridge/br_private.h](https://github.com/torvalds/linux/blob/master/net/bridge/br_private.h): BR_DEFAULT_AGEING_TIME is 300 s
- [ip-link(8), group_fwd_mask](https://man7.org/linux/man-pages/man8/ip-link.8.html): the Linux bridge forwards no link-local frames by default
