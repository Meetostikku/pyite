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
title: Configuration BPDU (IEEE 802.1D-2004 §9.3.1)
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
  - {name: Port Identifier, short: Port ID, bits: 16, about: "1-byte port priority + 1-byte port number of the sending port"}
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
  - {from: pc1, to: sw3, label: "ARP broadcast", color: "#c92a2a", at: 0}
  - {path: [sw3, sw1, sw2, sw3, sw1, sw2, sw3], label: "copy A", color: "#c92a2a", at: 0.8, speed: 500}
  - {path: [sw3, sw2, sw1, sw3, sw2, sw1, sw3], label: "copy B", color: "#c92a2a", at: 0.8, speed: 500}
  - {from: sw2, to: pc2, label: "again", color: "#c92a2a", at: 1.3, every: 1.5, count: 3}
```

That's why this lab never turns spanning tree off: on a shared machine, a real storm would starve
every other lab.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/stp-l2/topics/topic-map/spanning-tree-monitoring-troubleshooting.html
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
