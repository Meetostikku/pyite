# Electing the root bridge

## Introduction

**Spare cables make loops.** A spare cable between switches means one broken cable can't cut part
of the network off. But two paths between the same switches form a loop.

**Why a loop is fatal.** An Internet Protocol (IP) packet carries a Time to Live (TTL) hop counter,
so a packet caught in a loop eventually dies ([Request for Comments (RFC) 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)). An Ethernet frame has no such counter. Picture a
triangle of switches with no loop prevention. One broadcast, such as an Address Resolution Protocol
(ARP) request, is flooded out of every port. It comes back on the other cable and is flooded again,
multiplying at line rate. Soon every link is full and the switches' central processing units (CPUs)
can be overloaded: a **broadcast storm** ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html)).

At the same time, each switch keeps re-learning the sender's
Media Access Control (MAC) address on a different port: **MAC flapping**.

**The fix: block a port, keep the cable.** The Spanning Tree Protocol (STP) is defined in IEEE 802.1D, a standard of the
Institute of Electrical and Electronics Engineers (IEEE). The spare cables stay physically
connected, but STP **blocks** just enough ports to leave a loop-free tree.

**Where it came from.** The algorithm is Radia Perlman's, from her 1985 work at Digital Equipment
Corporation, and the IEEE published the first 802.1D standard in 1991 (approved in 1990), with later editions
in 1998 and 2004 ([Perlman, 1985](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf);
[IEEE 802.1D-1990](https://standards.ieee.org/ieee/802.1D/1028/);
[IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/)). Her goal, as the reading lesson tells it, was
a tree the bridges find for themselves, needing nothing but each bridge's own ID.
`switching-reading-spanning-tree` tells that story in full, with the standards that followed.

**Where this lab fits.** This is the first of three spanning tree labs, after
`switching-reading-spanning-tree`. Three switches in a triangle elect a root bridge, and you move
the root to the switch that should have it. `switching-spanning-tree-costs` then looks at the port
roles and how fast the tree recovers, and `switching-spanning-tree-guards` protects it.

## Before you start

- `switching-mac-flooding`: a switch floods broadcasts out of every port but the one they came in on,
  and learns source addresses into its table.
- The network basics module: an Address Resolution Protocol (ARP) request is a broadcast, and
  hexadecimal, because bridge IDs are written in it.

## Scenario

The building has three switches wired in a triangle: `sw1` in the core and one switch on each
floor. The extra cable is there on purpose, so a single broken cable can't cut a floor off. But a
triangle is a loop, and Ethernet can't survive a loop on its own. The switches run Spanning Tree
Protocol (STP) to cope. It works, but the tree was built around the wrong switch. Your job: find
out which one, and why, and fix it.

| Node | Role | Bridge address | Ports |
|---|---|---|---|
| `sw1` | core switch | `02:00:00:00:0b:03` | eth1 → sw2, eth2 → sw3 |
| `sw2` | floor 2 switch | `02:00:00:00:0b:02` | eth1 → sw1, eth2 → sw3, eth3 → pc2 |
| `sw3` | floor 3 switch, the oldest | `02:00:00:00:0b:01` | eth1 → sw1, eth2 → sw2, eth3 → pc1 |
| `pc2` | Engineering's lab switch (it runs STP too) | `02:00:00:00:0b:22` | `192.168.1.12/24` |
| `pc1` | a PC | `02:00:00:00:00:11` | `192.168.1.11/24` |

All five are in one local area network (LAN), `192.168.1.0/24`.

## Concepts for this lab

Spanning tree lets you wire a spare cable for safety without the spare cable forming a loop. This
section is the short version of what the Parts teach. For the full mechanism, the Bridge Protocol
Data Unit (BPDU) layout and a comparison with Rapid Spanning Tree Protocol (RSTP), see
`switching-reading-spanning-tree`.

**Why it needs no setup.** Spanning tree was designed so that the bridges find a tree for themselves,
needing nothing but each bridge's own ID ([Perlman, 1985](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf)). The election in
this lab runs on exactly that: bridge IDs alone.

**BPDUs: how the switches agree.** Switches negotiate the tree by exchanging **Configuration
BPDUs**. These go out every **2 seconds** (the **Hello Time**) to the multicast MAC address
`01:80:c2:00:00:00`. The Linux bridge does not forward frames sent to that address when STP is on
([net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c)).

So each BPDU stops at the
next switch, which reads it: the tree is negotiated hop by hop.

```figure
type: header
title: Configuration BPDU
note: "Layout from the IEEE 802.1Q clause 14 draft, §14.4."
fields:
  - {name: Protocol Identifier, short: Proto ID, bits: 16, value: "0x0000", about: "Always 0x0000 for IEEE 802.1D Spanning Tree"}
  - {name: Protocol Version Identifier, short: Ver, bits: 8, value: "0x00", about: "0x00 = classic STP (802.1D)"}
  - {name: BPDU Type, short: Type, bits: 8, value: "0x00", about: "0x00 = Configuration BPDU"}
  - {name: Topology Change Acknowledgment, short: TCA, bits: 1, about: "Acknowledges a Topology Change Notification"}
  - {name: Unused, short: Res, bits: 6, value: 0, about: "Unused in classic STP (0)"}
  - {name: Topology Change, short: TC, bits: 1, about: "Signals a topology change"}
  - {name: Root Identifier, short: Root ID, bits: 64, highlight: true, about: "8-byte Bridge ID (priority + MAC) of the elected Root Bridge; lowest wins"}
  - {name: Root Path Cost, bits: 32, about: "Cumulative cost from the sending bridge to the Root Bridge"}
  - {name: Bridge Identifier, short: Bridge ID, bits: 64, highlight: true, about: "8-byte Bridge ID of the switch transmitting this BPDU"}
  - {name: Port Identifier, short: Port ID, bits: 16, about: "4-bit port priority + 12-bit port number of the sending port"}
  - {name: Message Age, bits: 16, about: "Time elapsed since the Root Bridge originated this BPDU (1/256 s units)"}
  - {name: Max Age, bits: 16, about: "How long a stored BPDU stays valid before expiring (default 20 s)"}
  - {name: Hello Time, bits: 16, about: "Interval between BPDUs sent by the Root Bridge (default 2 s)"}
  - {name: Forward Delay, bits: 16, about: "Time spent in Listening and in Learning before forwarding (default 15 s)"}
```

**The Bridge ID: who wins.** Every switch names itself with an 8-byte **Bridge ID**: a 2-byte
priority, then its 6-byte base MAC address. When two IDs are compared, **lower wins**. In the current standard the 2-byte priority has two parts, a 4-bit priority and a 12-bit system ID extension
([802.1Q clause 13, §13.26.1](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf)):

| Bits | Name | Values |
|---|---|---|
| top 4 | priority | multiples of **4096**, from `0` to `61440`; default **32768** (`0x8000`) |
| bottom 12 | Extended System ID | `0` with a single tree; the Virtual LAN (VLAN) ID in per-VLAN STP |

That split is why the priority you set goes in steps of 4096.

**Electing the root.** At startup, every switch claims to be the root. When a switch hears a BPDU
naming a lower root Bridge ID than the one it has, it yields and passes the better claim on. With
every priority left at the default `32768`, the tie goes to the lowest MAC address.

A MAC address says nothing about where a switch belongs in the building. So you set priorities yourself: for example `4096`
(`0x1000`) for the core switch and `8192` (`0x2000`) for the backup core. Then root placement and
failover are predictable.

**Three timers (802.1D defaults, [Table 8-3 of 802.1D-1998](https://profesores.elo.utfsm.cl/~agv/elo309/doc/802.1D-1998.pdf)).**

| Timer | Default | What it does |
|---|---|---|
| **Hello Time** | `2 s` | how often the root originates BPDUs |
| **Max Age** | `20 s` | how long a switch keeps a stored BPDU before it decides a silent neighbor is gone |
| **Forward Delay** | `15 s` | spent once in **Listening** and once in **Learning** before a port may forward: 30 seconds in all |

## Why a loop melts a LAN

Picture one broadcast, say an ARP request from `pc1`, entering a triangle with nothing to stop
it. `sw3` floods it to `sw1` and `sw2`. Each of them floods it on to the other, and back to `sw3`,
which floods it again. An Ethernet frame has no hop limit like the IP TTL, so the copies never die.
They multiply until the links are full, and every switch keeps re-learning `pc1`'s MAC address on
a different port.

```show
title: A broadcast storm (with spanning tree off)
text: Simulated. One ARP request from pc1 circles the triangle in both directions and never stops.
simulate:
  - caption: "pc1 sends one ARP request, a broadcast, into sw3 on eth3. With spanning tree off, sw3 floods it out of both eth1 and eth2, so two copies set off round the triangle."
    send:
      - from: pc1
        to: sw3
        label: "ARP broadcast"
        color: "#c92a2a"
        pdu: {proto: ARP Request, Source MAC: 02:00:00:00:00:11, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.1.11, Target IP: 192.168.1.12}
        tag: [Destination MAC]
      - {from: sw3, to: sw1, label: "copy A", color: "#c92a2a", at: 0.7}
      - {from: sw3, to: sw2, label: "copy B", color: "#c92a2a", at: 0.7}
  - caption: "sw1 floods copy A on to sw2, and sw2 floods copy B on to sw1. sw2 also hands pc2 a copy."
    send:
      - {from: sw1, to: sw2, label: "copy A", color: "#c92a2a"}
      - {from: sw2, to: sw1, label: "copy B", color: "#c92a2a"}
      - {from: sw2, to: pc2, label: "copy B", color: "#c92a2a"}
  - caption: "Both copies arrive back at sw3, which floods them again. An Ethernet frame has no TTL, so nothing ever removes them."
    send:
      - {from: sw2, to: sw3, label: "copy A", color: "#c92a2a"}
      - {from: sw1, to: sw3, label: "copy B", color: "#c92a2a"}
  - caption: "Round and round, in both directions: every lap hands pc2 another copy and makes the switches' MAC tables flap between ports as pc1's MAC turns up on each. It never stops until a cable is pulled."
    send:
      - {path: [sw3, sw1, sw2, sw3], label: "copy A", color: "#c92a2a", speed: 500}
      - {path: [sw3, sw2, sw1, sw3], label: "copy B", color: "#c92a2a", speed: 500}
      - {from: sw2, to: pc2, label: "again", color: "#c92a2a", at: 0.5}
    ports: {sw3:eth1: {text: "MAC flapping", tone: bad}, sw3:eth2: {text: "MAC flapping", tone: bad}}
```

That's why this lab never turns spanning tree off: on a shared machine, a real storm would starve
every other lab.

```quiz
question: "pc1 sends one ARP request into the triangle with spanning tree off. Why does the storm never stop by itself?"
choices:
  - text: "Each switch floods every copy out of its other ports, and an Ethernet frame has no hop limit, so no copy is ever dropped"
    correct: true
    why: "Flooding copies the frame at each switch, and with no Time to Live nothing ever removes the copies. They circle until the links are full."
  - text: "pc1 keeps resending the ARP request because no one answers"
    why: "Even a single ARP request is enough: the switches multiply it by themselves. pc1's retries only add to a storm that's already running."
  - text: "The switches learn pc1's MAC on the wrong port, and that makes them flood"
    why: "MAC flapping is a symptom of the storm, not its cause. Broadcasts are always flooded, whatever the MAC table says."
```

## Agree on a tree

STP's idea: the switches agree to use the cables as a **tree**, which has no loops, and keep the
extra cable blocked until it's needed. The rules are in IEEE 802.1D. A tree needs a trunk to grow
from, the **root bridge**. ("Bridge" is the standard's old word for a switch.)

Every switch has a **bridge ID**: a priority (default 32768), then its MAC address. The lowest
bridge ID becomes the root. Switches compare IDs in **BPDUs**, small messages sent every 2 seconds (the *hello time*) to a reserved multicast address, `01:80:c2:00:00:00`.

```show
title: BPDUs on the sw1–sw2 link
text: Live. Each dot is a BPDU. Only the side that is designated for the link sends them.
live:
  link: sw1:eth1
  filter: stp
  label: BPDU
  color: "#1c7ed6"
```

**Predict.** All three switches still have priority 32768. Which one is the root?

```bash on:sw1
brctl showstp br0
```

```vendors
junos:
  cmd: show spanning-tree bridge
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/stp-l2/topics/topic-map/spanning-tree-monitoring-troubleshooting.html
```

```text
br0
 bridge id		8000.020000000b03
 designated root	8000.020000000b01
 root port		   2			path cost		   2
```

Read those four fields in `brctl showstp br0`:

| Field | Value on `sw1` | Meaning |
|---|---|---|
| `bridge id` | `8000.020000000b03` | This switch's own 8-byte Bridge ID: hex priority `8000` (32768) + base MAC `02:00:00:00:0b:03` |
| `designated root` | `8000.020000000b01` | The Bridge ID of the switch `sw1` currently recognizes as Root Bridge (`sw3`) |
| `root port` | `2` | The local bridge port number (`eth2`, facing `sw3`) with the best path to the root (`0` on the root itself) |
| `path cost` | `2` | Cumulative Root Path Cost to reach the root (`0` on the root itself) |

`8000` is 32768 in hexadecimal. With equal priorities the MAC address decides, and `sw3`'s
`...0b:01` is the lowest.

The oldest switch on floor 3 is the root, so traffic between the core and
floor 2 detours through floor 3, and the sw1–sw2 cable is the one blocked (run
**sw1: spanning tree**: eth1 is `blocking`).

<details class="deeper"><summary>Going deeper: the rest of the brctl showstp output</summary>

The four lines above are the bridge's view of the election. Further down, the same output prints
the timers and then one block per port. What each field means:

| Field | Meaning |
|---|---|
| `max age`, `hello time`, `forward delay` | the timers in use, learned from the root's BPDUs |
| `bridge max age`, `bridge hello time`, `bridge forward delay` | this switch's own settings, used only if it becomes root |
| `ageing time` | MAC aging (300 s). During a topology change the Linux bridge sets this field to twice the forward delay, so it can read `30.00`; that value is the one handed to switch hardware, while the bridge's own table ages entries out after the forward delay (15 s) |
| `tcn timer`, `topology change timer` | running while a topology change is being reported (see the costs lab) |
| port `port id` | e.g. `8001`: read the standard way, port priority 128 (top 4 bits `8`) and port number 1. The Linux bridge stores the priority as 32 and shifts it 10 bits, which gives the same `0x8000` |
| port `state` | `blocking`, `listening`, `learning`, `forwarding` or `disabled` |
| port `designated root` / `designated bridge` / `designated port` / `designated cost` | the best BPDU heard on this link: whose root, sent by which bridge and port, at what cost |
| port `message age timer` | how long ago that BPDU was refreshed; at `max age` it expires |
| port `forward delay timer` | counting through listening or learning |

The timers in the top half are the root's, not the switch's own: in 802.1D only the root's hello,
max age and forward delay count, and every other switch copies them from the BPDUs it receives.
Changing `forward delay` on a non-root switch therefore changes nothing until that switch becomes
root.

</details>

<details class="deeper"><summary>Going deeper: Message Age and the seven-switch limit</summary>

Every BPDU carries a **Message Age**: how old the root's information is. The root sends 0; each
switch that relays it adds to it. Cisco switches add 1 second per hop (the "message age
overestimate"); the Linux bridge in these labs adds the time it has held the information plus one
clock tick. A switch discards information whose Message Age reaches Max Age (20 s).

This quietly limits how wide a spanning tree can be. 802.1D's default timers assume a **network
diameter** of at most seven switches between any two hosts, and Max Age and Forward Delay are sized
for that diameter. Stretch a Layer 2 network wider and
the timers no longer cover the network's size ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html)).

**Why leave nothing to the MAC.** With every priority at the default, the lowest MAC address wins,
and nothing about a MAC says the switch is a good place for the root. That's why the root is set by
priority, as this lab does: a low value for the core, the next for the backup, and the default 32768
everywhere else.

</details>

**Task 1.** Make `sw1` the root. Priority goes in steps of 4096; set it to 4096:

```bash on:sw1
ip link set br0 type bridge priority 4096
```

**Task 2.** Make `sw2` the backup root, so that the tree stays near the core if `sw1` fails:

```bash on:sw2
ip link set br0 type bridge priority 8192
```

Wait about 30 seconds, then run **sw1: spanning tree**, **sw2: spanning tree** and
**sw3: spanning tree**.

### What happened

`sw1`'s BPDUs now say "root `1000.020000000b03`", which beats everything else, so every switch
adopts it as the BPDU reaches it. Each switch then picks the port with the cheapest path to `sw1` as its
**root port**: eth1 on both `sw2` and `sw3`.

One cable has to stay blocked to break the triangle,
and it's now sw2–sw3, the link between the two floors (`sw3` eth2 shows `blocking`). On the
topology, the crown moves to `sw1`.

Ports that changed role didn't forward straight away: they spent 15 seconds *listening* and 15
seconds *learning* first. The next lab looks at why.

Step through the change you just made, from the accidental root on floor 3 to the core.

```show
title: The root moves from sw3 to sw1
text: Simulated, slowed down. Bridge IDs are priority then MAC; every link costs 2.
start:
  ports:
    sw1:eth2: {text: "root · fwd", tone: ok}
    sw1:eth1: {text: blocking, tone: warn}
    sw2:eth2: {text: "root · fwd", tone: ok}
    sw2:eth1: {text: "desig · fwd", tone: ok}
    sw3:eth1: {text: "desig · fwd", tone: ok}
    sw3:eth2: {text: "desig · fwd", tone: ok}
  links: {sw1:eth1: blocked}
tables:
  "bridge IDs and the root":
    columns: [switch, bridge ID, root it believes in]
    rows:
      - [sw1, "8000.…0b03", "sw3 (8000.…0b01)"]
      - [sw2, "8000.…0b02", "sw3 (8000.…0b01)"]
      - [sw3, "8000.…0b01", "itself"]
simulate:
  - caption: Before your change, the priorities all tie at 32768 (hex 8000), so the lowest MAC wins, and that is sw3's …0b:01. Traffic between the core and floor 2 detours through floor 3, and sw1's eth1 is blocked.
  - caption: Task 1 sets sw1's priority to 4096. sw1's Bridge ID, 1000.…0b03, beats the root it knew, so sw1 declares itself root. All its ports become designated, and it sends BPDUs naming itself out of both.
    send:
      - {from: sw1, to: sw2, label: "BPDU root 1000.…0b03", color: "#1c7ed6"}
      - {from: sw1, to: sw3, label: "BPDU root 1000.…0b03", color: "#1c7ed6"}
    tables: {"bridge IDs and the root": {set: [[sw1, "1000.…0b03", itself]]}}
  - caption: sw2 and sw3 both hear a better root and adopt sw1. Each picks eth1, the direct link to sw1 at cost 2, as its root port.
    ports:
      sw2:eth1: {text: "root · listening", tone: warn}
      sw3:eth1: {text: "root · fwd", tone: ok}
      sw1:eth1: {text: "desig · listening", tone: warn}
      sw1:eth2: {text: "desig · fwd", tone: ok}
    tables: {"bridge IDs and the root": {set: [[sw2, "8000.…0b02", sw1], [sw3, "8000.…0b01", sw1]]}}
  - caption: Task 2 gives sw2 priority 8192. On the sw2–sw3 link both ends are 2 from the root, so the lower Bridge ID, sw2's 2000.…0b02, makes sw2's eth2 designated. sw3's eth2 is left over and blocks.
    ports:
      sw2:eth2: {text: "desig · fwd", tone: ok}
      sw3:eth2: {text: blocking, tone: warn}
    links: {sw1:eth1: up, sw3:eth2: blocked}
    tables: {"bridge IDs and the root": {set: [[sw2, "2000.…0b02", sw1]]}}
  - caption: The ports that changed role, sw1's and sw2's eth1, spend 15 seconds listening and 15 learning before they forward. Then the tree hangs from the core, and sw2 is next in line if sw1 fails.
    ports:
      sw2:eth1: {text: "root · fwd", tone: ok}
      sw1:eth1: {text: "desig · fwd", tone: ok}
```

```quiz
question: "sw1 (priority 4096) fails completely. Which switch becomes the new root?"
choices:
  - text: "sw2, because its priority 8192 is now the lowest"
    correct: true
    why: "With sw1 gone, the remaining Bridge IDs are 2000.…0b02 (sw2) and 8000.…0b01 (sw3). Priority is compared first, so sw2 wins. That's why you made it the backup root."
  - text: "sw3, because it has the lowest MAC address"
    why: "The MAC only breaks ties between equal priorities. sw2's priority 8192 beats sw3's 32768 before the MAC is looked at."
  - text: "No switch: the network waits for sw1 to come back"
    why: "Spanning tree re-elects once sw1's BPDUs expire, or at once where a link to it goes down. The tree regrows from the best remaining switch."
```

```quiz
question: "Before your change, why was it the sw1–sw2 cable that was blocked?"
choices:
  - text: "sw3 was root, so sw1 and sw2 each had a root port facing sw3, and on the sw1–sw2 link sw2's lower Bridge ID made sw2's end designated"
    correct: true
    why: "Both sw1 and sw2 were 2 from the root on that link, so the tie went to the lower Bridge ID, sw2 (…0b02 beats …0b03). sw1's end, eth1, was left over and blocked."
  - text: "sw1–sw2 is the slowest cable"
    why: "All three links cost 2 here. The blocked link followed from where the root was, not from link speed."
  - text: "The core switch always blocks first"
    why: "Spanning tree knows nothing about which switch is the core. That's exactly why you have to set the core's priority yourself."
```

## Summary

- A loop copies one broadcast without end, because an Ethernet frame has no hop counter. Links fill up and MAC tables flap.
- Spanning tree keeps every cable connected and blocks just enough ports to leave a loop-free tree.
- Switches compare bridge IDs in BPDUs sent every 2 seconds. The lowest ID, priority first and then MAC address, becomes the root bridge.
- With every priority at the default, the lowest MAC address wins, which says nothing about where the root belongs.
- You found the root on floor 3 by reading the designated root, root port and path cost in the switch's spanning tree output.
- You gave the core switch priority 4096 and the backup 8192, and the blocked cable moved to the link between the two floors.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Broadcast storm | copies of one broadcast multiplying round a loop until every link is full | Concepts for this lab |
| MAC flapping | a switch re-learning one address on a different port again and again | Concepts for this lab |
| Configuration BPDU | the message switches exchange to agree on the tree | Concepts for this lab |
| Bridge ID | a 2-byte priority followed by the switch's MAC address; lower wins | Concepts for this lab |
| Root bridge | the switch with the lowest bridge ID, from which the tree grows | Agree on a tree |
| Designated root | the bridge ID of the switch this one currently recognizes as root | Agree on a tree |
| Root port | the port with the cheapest path to the root | What happened |
| Forward Delay | 15 seconds, spent once in Listening and once in Learning | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-spanning-tree-root
```

## Security lens

- The root election trusts every BPDU. Anything that sends a BPDU with priority 0 becomes the root,
  and the whole LAN's traffic bends towards it.
- Notice it: `designated root` in `brctl showstp br0` changes to a bridge ID you don't know.
- Stop it: root guard and BPDU guard on the ports where no root should ever appear
  (`switching-spanning-tree-guards`).

## Further consideration

1. Why does setting the root by priority matter more as the network grows, and what would you
   choose as the backup root in a building with two core switches?
2. Cisco's Per-VLAN Spanning Tree Plus (PVST+) runs one tree per VLAN; 802.1D runs one tree for all VLANs, and Multiple
   Spanning Tree Protocol (MSTP) maps groups of VLANs to a few trees. What does a tree per VLAN let you do with the blocked cables?

## Reference

- [IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/) and [802.1D-1990](https://standards.ieee.org/ieee/802.1D/1028/): IEEE catalog pages: approval and publication dates of the editions (Introduction)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): bridge `priority`,
  `stp_state`
- [Linux kernel: Ethernet bridging](https://docs.kernel.org/networking/bridge.html): the kernel's
  STP implementation
- [Linux kernel `net/bridge/br_fdb.c`, `hold_time()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): the software table ages entries out after the forward delay during a topology change (Going deeper: brctl showstp)
- [Cisco: Understand and Tune Spanning Tree Protocol Timers](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html): diameter 7, message age overestimate of 1 s per bridge (Going deeper: Message Age)
- [Linux kernel `net/bridge/br_stp.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp.c): `__br_set_topology_change()` sets the aging time to twice the forward delay during a topology change; `MESSAGE_AGE_INCR`; timers copied from the root's BPDUs (Going deeper: brctl showstp, Message Age)
- [Linux kernel `net/bridge/br_stp_if.c`, `br_make_port_id()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp_if.c): port ID = priority shifted 10 bits, default priority 32 (Going deeper: brctl showstp)
- Radia Perlman, ["An Algorithm for Distributed Computation of a Spanning Tree in an Extended LAN"](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf), ACM SIGCOMM 1985, Digital Equipment Corporation: the algorithm and its date (Why it needs no setup; Introduction)
- [IEEE Std 802.1D-1998, Table 8-3](https://profesores.elo.utfsm.cl/~agv/elo309/doc/802.1D-1998.pdf): Hello Time 2 s, Max Age 20 s, Forward Delay 15 s (Three timers)
- [IEEE 802.1Q clause 13 text, §13.26.1](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): the 12-bit system ID extension in the Bridge Identifier (The Bridge ID)
- [Linux net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c): frames to the Bridge Group Address are not forwarded when STP is on (BPDUs)
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): routers decrement the IP TTL (Why a loop is fatal)
- Cisco, [Spanning Tree Protocol problems and related design considerations](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html): broadcast storms and CPU overload (Why a loop is fatal)
- [IEEE 802.1 working group, 802.1Q clause 14 BPDU encoding (aq-seaman-merged-bpdu-encoding-0509), §14.4](https://www.ieee802.org/1/files/public/docs2009/aq-seaman-merged-bpdu-encoding-0509.pdf): which octets of a BPDU hold which field (BPDU figure)
