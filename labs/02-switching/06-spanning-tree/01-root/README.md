# Electing the root bridge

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

Before changing priorities, understand why Ethernet cannot tolerate loops and how Spanning Tree
Protocol (STP) elects a single Root Bridge to break them. For the full mechanism, Bridge Protocol
Data Unit (BPDU) header layout and Rapid Spanning Tree Protocol (RSTP) comparison, see
`switching-reading-spanning-tree`.

**Why Ethernet loops are fatal.** Unlike an Internet Protocol (IP) packet, an Ethernet frame has no
Time to Live (TTL) hop counter. In a triangle of switches with no loop prevention, a single
broadcast — such as an Address Resolution Protocol (ARP) request — is flooded out of every port,
returns on the opposite cable, and multiplies at line rate until every link and switch central
processing unit (CPU) collapses (**broadcast storm**). At the same time, every switch keeps
overwriting the sender's Media Access Control (MAC) address between two ports (**MAC flapping**).

**Bridge Protocol Data Units (BPDUs).** STP (Institute of Electrical and Electronics Engineers
(IEEE) 802.1D) prevents loops by keeping spare cables physically connected while logically
**blocking** enough ports to leave a loop-free tree. Switches negotiate the tree by exchanging
**Configuration BPDUs** every **2 seconds** (the **Hello Time**) to the link-local multicast MAC
address `01:80:c2:00:00:00`. Because bridges never forward frames addressed to
`01:80:c2:00:00:00`, BPDUs are processed hop by hop.

```figure
type: header
title: Configuration BPDU
note: "Layout from IEEE 802.1D-2004 §9.3.1."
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

**The 8-byte Bridge ID and why priority uses steps of 4096.** Every switch identifies itself with
an 8-byte **Bridge ID**: a 2-byte priority followed by its 6-byte base MAC address. Under IEEE
802.1t / 802.1D-2004 (Extended System ID), the 2-byte priority is split into a **4-bit priority**
(multiples of **4096**, from `0` to `61440`, default **32768** = `0x8000`) and a **12-bit Extended
System ID** (`0` in single-instance STP, or the Virtual LAN (VLAN) ID in per-VLAN STP). **Lower
wins.**

**Root Bridge election.** At startup, every switch claims to be the root. Whenever a switch hears a
BPDU whose Root Bridge ID is numerically lower than its own, it yields and forwards that superior
root claim. Because default priorities tie at `32768`, leaving defaults lets whichever switch has
the lowest MAC address — often the oldest access switch in a closet — become the Root Bridge.
Setting the core switch to `4096` (`0x1000`) and the backup core to `8192` (`0x2000`) guarantees
deterministic root placement and failover.

**Core STP timers (802.1D defaults).** Three timers govern the tree: **Hello Time** (`2 s`, how
often the root originates BPDUs), **Max Age** (`20 s`, how long a switch holds a stored BPDU before
declaring a silent neighbour gone), and **Forward Delay** (`15 s`, spent once in **Listening** and
once in **Learning** before a port may forward — 30 seconds total).

## Before you start

- `switching-mac-flooding`: a switch floods broadcasts out of every port but the one they came in on.

## Why a loop melts a LAN

Picture one broadcast, say an Address Resolution Protocol (ARP) request from `pc1`, entering a
triangle with nothing to stop it. `sw3` floods it to `sw1` and `sw2`; each of them floods it on to
the other, and back to `sw3`, which floods it again. An Ethernet frame has no hop limit like the
Internet Protocol (IP) Time to Live (TTL), so the copies never die. They multiply until the links are full, and every
switch keeps re-learning `pc1`'s Media Access Control (MAC) address on a different port.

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
extra cable blocked until it's needed. The rules are in IEEE 802.1D, a standard of the Institute of Electrical and
Electronics Engineers. A tree needs a trunk to grow from, the **root
bridge**. ("Bridge" is the standard's old word for a switch.)

Every switch has a **bridge ID**: a priority (default 32768), then its MAC address. The lowest
bridge ID becomes the root. Switches compare IDs in **bridge protocol data units (BPDUs)**, small
messages sent every 2 seconds (the *hello time*) to a reserved multicast address, `01:80:c2:00:00:00`.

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
| `designated root` | `8000.020000000b01` | The Bridge ID of the switch `sw1` currently recognises as Root Bridge (`sw3`) |
| `root port` | `2` | The local bridge port number (`eth2`, facing `sw3`) with the best path to the root (`0` on the root itself) |
| `path cost` | `2` | Cumulative Root Path Cost to reach the root (`0` on the root itself) |

`8000` is 32768 in hexadecimal. With equal priorities the MAC address decides, and `sw3`'s
`...0b:01` is the lowest. The oldest switch on floor 3 is the root, so traffic between the core and
floor 2 detours through floor 3, and the sw1–sw2 cable is the one blocked (run
**sw1: spanning tree**: eth1 is `blocking`).

<details class="deeper"><summary>Going deeper: the rest of the brctl showstp output</summary>

The four lines above are the bridge's view of the election. Further down, the same output prints
the timers and then one block per port. What each field means:

| Field | Meaning |
|---|---|
| `max age`, `hello time`, `forward delay` | the timers in use, learned from the root's BPDUs |
| `bridge max age`, `bridge hello time`, `bridge forward delay` | this switch's own settings, used only if it becomes root |
| `ageing time` | MAC ageing (300 s). During a topology change the Linux bridge sets this field to twice the forward delay, so it can read `30.00`; that value is the one handed to switch hardware, while the bridge's own table ages entries out after the forward delay (15 s) |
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
the timers no longer guarantee a loop-free transition, which is one reason campus designs keep
Layer 2 domains small and route between them.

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
adopts it within one hello. Each switch then picks the port with the cheapest path to `sw1` as its
**root port**: eth1 on both `sw2` and `sw3`. One cable has to stay blocked to break the triangle,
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
    why: "Spanning tree re-elects as soon as sw1's BPDUs stop. The tree regrows from the best remaining switch."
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
2. Cisco runs one tree per VLAN by default; other vendors run one tree for all VLANs or a few
   groups (Multiple Spanning Tree Protocol, MSTP). What does a tree per virtual LAN (VLAN) let you do with the blocked cables?

## Reference

- [IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/): spanning tree, the bridge ID
  and root election (802.1D-1998 §8 for the classic algorithm the Linux bridge runs)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): bridge `priority`,
  `stp_state`
- [Linux kernel: Ethernet bridging](https://docs.kernel.org/networking/bridge.html): the kernel's
  STP implementation
- [Linux kernel `net/bridge/br_stp.c`, `__br_set_topology_change()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp.c): ageing time set to twice the forward delay during a topology change (Going deeper: brctl showstp)
- [Linux kernel `net/bridge/br_fdb.c`, `hold_time()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): the software table ages entries out after the forward delay during a topology change (Going deeper: brctl showstp)
- [Cisco: Understand and Tune Spanning Tree Protocol Timers](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html): diameter 7, message age overestimate of 1 s per bridge (Going deeper: Message Age)
- [Linux kernel `net/bridge/br_stp.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp.c): `MESSAGE_AGE_INCR`; timers copied from the root's BPDUs (Going deeper: brctl showstp, Message Age)
- [Linux kernel `net/bridge/br_stp_if.c`, `br_make_port_id()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp_if.c): port ID = priority shifted 10 bits, default priority 32 (Going deeper: brctl showstp)
