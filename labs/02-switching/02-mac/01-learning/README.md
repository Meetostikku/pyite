# Learning from source addresses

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

Each machine has a Media Access Control (MAC) address on its network card and an Internet Protocol
(IP) address. The MAC addresses are easy to read: the last two digits match the IP address.

## Concepts for this lab

Before touching a terminal, understand what happens inside an Ethernet switch every time a frame
arrives. For a full walkthrough with worked examples, see `switching-reading-ethernet-vlans`.

**The Ethernet II frame.** Every frame on this local area network (LAN) starts with a 14-byte
header: a 6-byte destination MAC address, a 6-byte source MAC address, and a 2-byte EtherType
(`0x0800` for IPv4, `0x0806` for the Address Resolution Protocol (ARP)). A 4-byte Frame Check
Sequence (FCS) at the end lets the switch verify the frame wasn't corrupted on the wire before
processing it.

```figure
type: header
title: Ethernet II frame (IEEE 802.3)
fields:
  - {name: Destination MAC, short: Dst MAC, bits: 48, about: "6-byte MAC address of the next-hop receiver; switches look this up in the FDB"}
  - {name: Source MAC, short: Src MAC, bits: 48, highlight: true, about: "6-byte MAC address of the sender; switches learn (MAC → ingress port) from this field"}
  - {name: EtherType, bits: 16, about: "Identifies the payload protocol (e.g. 0x0800 IPv4, 0x0806 ARP)"}
  - {name: Payload, bytes: "46-1500", about: "Upper-layer packet (padded to 46 bytes minimum)"}
  - {name: Frame Check Sequence, short: FCS, bits: 32, about: "CRC-32 checksum used to detect corrupted frames"}
```

**Unicast, multicast and broadcast MACs.** A 48-bit MAC address identifies a network card (bit 0
of the first byte = `0` for unicast, `1` for multicast). When all 48 bits are `1`
(`ff:ff:ff:ff:ff:ff`), the frame is a **broadcast** addressed to every host on the LAN. Bit 1 of
the first byte marks whether the address is burned in by a manufacturer (`0`) or locally
administered in software (`1`) — every `02:...` address in this lab has bit 1 set.

**The filtering database (FDB) / MAC table.** Institute of Electrical and Electronics Engineers
(IEEE) 802.1Q (§8.8) calls a switch's lookup table the filtering database; Linux calls it the
**forwarding database (FDB)**. Each row records a MAC address, the switch port it was heard on,
whether the entry is dynamic (learned) or static (configured), and an age timer (300 seconds by
default).

**The four-step forwarding loop.** Whenever a valid frame enters on port P, the switch runs the
same hardware loop:

1. **Learn:** read the *source* MAC address and record `source MAC -> port P` in the FDB, resetting
   its age timer. If that MAC previously lived on another port, the switch immediately overwrites
   the port (a **MAC move**).
2. **Lookup:** search the FDB for the *destination* MAC address.
3. **Forward, filter, or flood:** if the destination is found on a different port Q, send the frame
   out of port Q only. If it is on the same port P it came in on, drop (filter) it. If it is
   unknown or a broadcast (`ff:ff:ff:ff:ff:ff`), **flood** a copy out of every other active port.
4. **Age:** delete any dynamic entry that hasn't sent a frame for the ageing time (300 s).

Notice two key properties of this design: **receiving a frame teaches a switch nothing** (only
transmitting populates the FDB), and **one port can hold many MAC addresses** — from `sw2`'s point
of view, every host in room A is reachable through its single uplink port `eth3`.

## Before you start

- `basics-packets`: frames, MAC addresses, and how the Address Resolution Protocol (ARP) finds
  a MAC address from an IP address.

Open each switch's node window. Its **Switch** view shows its ports and its MAC table live. `eth0`
is the lab's management network: ignore it.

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
table the **FDB** (forwarding database), which is why its command is `bridge fdb`. A port can have
*many* MAC addresses behind it: from sw2's point of view, everything in room A is "out of eth3".

```show
title: The first ping starts with a broadcast
text: pc1 doesn't know pc3's MAC yet, so it asks everyone (ARP). Only pc3 answers, straight back to pc1.
simulate:
  - {path: [pc1, sw1, pc2], label: "ARP: who has .13?", color: "#1c7ed6"}
  - {path: [pc1, sw1, sw2, pc3], label: "ARP: who has .13?", color: "#1c7ed6"}
  - {path: [pc1, sw1, sw2, pc4], label: "ARP: who has .13?", color: "#1c7ed6"}
  - {path: [pc3, sw2, sw1, pc1], label: "ARP: .13 is ...:13", color: "#2b8a3e", at: 2.6}
  - {path: [pc1, sw1, sw2, pc3], label: "ICMP echo", color: "#e8590c", at: 5}
  - {path: [pc3, sw2, sw1, pc1], label: "ICMP reply", color: "#c2255c", at: 7}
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
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ethernet-switching-table-qfx-series.html
eos:
  cmd: show mac address-table
  doc: https://www.arista.com/en/um-eos/eos-data-transfer
```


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

### What happened

sw2 learned pc1 from pc1's ARP broadcast, which reached it through the uplink, so sw2 filed pc1 under
eth3. pc3's reply taught both switches where pc3 is. sw1 has pc1 on eth1 and pc3 on eth3; sw2 has the
mirror image.

Neither switch knows pc2 or pc4. They received the broadcast, but **receiving teaches a switch
nothing**: only frames a machine *sends* do. The next lab is about what that costs. Missed the
animation? Open **Flows → History** and replay the ARP exchange.

<details class="deeper"><summary>Going deeper: why this lab is so quiet</summary>

A Linux bridge learns from *every* frame, including ones it never forwards, such as Link Layer
Discovery Protocol (LLDP) announcements. This lab turns LLDP and IPv6 off on every node, and the
switches flush their tables after boot, so the tables only fill when you send something. The
standard, IEEE 802.1Q from the Institute of Electrical and Electronics Engineers (IEEE), calls the table the filtering database (§8.8).

</details>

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

## Further consideration

1. A switch learns from source addresses it never checks. What could one machine do to everyone
   else's traffic by abusing that, and what would you want the switch to do about it?
2. Virtual machines move between physical hosts in milliseconds and may stay silent afterwards. What
   should happen to the old MAC table entry, and who should make it happen?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): §8.7 the learning process,
  §8.8 the filtering database
- [Linux bridge documentation](https://docs.kernel.org/networking/bridge.html): the Linux bridge as a
  switch
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge fdb show`
