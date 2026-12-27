# Who is on the other end? LLDP

## Before you start

- `switching-lacp-lldp-lag`: the two cables between `sw1` and `sw2`.

## Scenario

The link aggregation group (LAG) works, and the cabling sheet says it's wired straight across.
`sw1`'s port descriptions were typed from that sheet:

| sw1 port | Description (from the sheet) |
|---|---|
| ethernet-1/1 | `sw2 eth1` |
| ethernet-1/2 | `sw2 eth2` |

Inside a LAG a crossed pair of cables still works, so nobody would notice until someone pulls "the
eth1 cable" for maintenance and takes down the wrong one. In this lab you let the switches tell you
what is really connected.

## Concepts for this lab

In `switching-lacp-lldp-lag` and `switching-lacp-lldp-hashing`, you bundled two cables with the
Link Aggregation Control Protocol (LACP) and balanced flows across them. (The reading lesson
`switching-reading-lacp-lldp` has the full background.) A LAG works even when its cables are
crossed, so cabling mistakes hide until maintenance night. This lab uses the **Link Layer Discovery
Protocol (LLDP)** to find out what is really plugged into each port.

**How LLDP works.** LLDP is a standard of the Institute of Electrical and Electronics Engineers
(IEEE): 802.1AB. Every LLDP-enabled port sends a one-way multicast announcement every **30
seconds** (`msgTxInterval`). The announcement is a Link Layer Discovery Protocol Data Unit
(**LLDPDU**). It goes to the reserved **Nearest Bridge** multicast Media Access Control (MAC)
address **`01:80:c2:00:00:0e`**, with EtherType **`0x88cc`**. Standard 802.1D/802.1Q bridges are
required *never* to forward frames sent to that address. So every neighbor you see is directly
attached, at the far end of that exact cable.

**What an LLDPDU carries.** An LLDPDU is a sequence of Type-Length-Value (**TLV**) blocks: a 7-bit
Type, a 9-bit Length, then the Value. Every LLDPDU must start with three mandatory TLVs: Chassis
ID, Port ID and Time to Live (TTL). It ends with Type 0, End of LLDPDU.

```figure
type: stack
title: LLDPDU TLV sequence
note: "Layout from IEEE 802.1AB-2016 §8.2."
layers:
  - {name: Chassis ID TLV, note: "Type 1 · mandatory", highlight: true, about: "Uniquely identifies the neighbor device (usually its base MAC)"}
  - {name: Port ID TLV, note: "Type 2 · mandatory", highlight: true, about: "Identifies the exact far-end port (ifname or port MAC)"}
  - {name: TTL TLV, bytes: 4, note: "Type 3 · 120 s", about: "How long the receiver keeps this neighbor record"}
  - {name: Optional TLVs, note: "Types 4–8", about: "Port Description, System Name, System Description, Capabilities, Management Address"}
  - {name: End of LLDPDU, bytes: 2, note: "Type 0 · Len 0", about: "Marks the end of the LLDPDU"}
```

```figure
type: header
width: 16
title: LLDP TLV format
note: "Layout from IEEE 802.1AB-2016 §8.4.1."
fields:
  - {name: TLV Type, short: Type, bits: 7, highlight: true, about: "Identifies the TLV (0 = End, 1 = Chassis ID, 2 = Port ID, 3 = TTL, 4–8 = optional)"}
  - {name: TLV Information String Length, short: Length, bits: 9, about: "Length of the value field in bytes (0–511)"}
  - {name: TLV Information String, short: Value, bytes: var, about: "Payload bytes for this TLV (omitted when Length is 0)"}
```

| Type | TLV | What it tells the receiver |
|---|---|---|
| 1 | Chassis ID (mandatory) | which box is at the far end, usually its base MAC. If every LAG member reports the same Chassis ID, all the cables reach the same switch. |
| 2 | Port ID (mandatory) | the exact far-end port. By default `lldpd` sends the port's MAC address; `portidsubtype ifname` makes it send the readable interface name (`eth1`, `eth2`). |
| 3 | TTL (mandatory) | how long to keep the entry before aging it out; `0` means "delete immediately" |
| 5–8 | optional | System Name (5), System Description (6: Operating System (OS) and version), System Capabilities (7) and Management Address (8) |

The default TTL is **120 seconds** on `lldpd` and in 802.1AB-2005. 802.1AB-2016 gives
`(30 × 4) + 1 = 121 s`.

## Switches that introduce themselves

**LLDP** has each device send a short message out of every port, every 30 seconds:
"I am *this system*, and this is *my port*". The neighbor stores it for the TTL in the message, 120 seconds by default, and never forwards it. So what you read on a port is always
the device at the far end of *that cable*.

| Field (TLV) | Example from sw1 | Answers |
|---|---|---|
| Chassis ID | `1A:D2:02:FF:00:00` | which box |
| Port ID | `ethernet-1/1` | which port on that box |
| System name | `sw1` | what people call it |
| System description | `SRLinux-v25.10.1 …` | what software it runs |

(Each TLV is one labeled field in the message.)

SR Linux sends LLDP out of the box; `sw2` doesn't run it yet. So `sw2` hears `sw1`, but not the
other way round.

```show
title: LLDP on the two cables
text: Live LLDP between sw1 and sw2. Before Task 1 you'll only see sw1's messages.
live:
  link: sw1:e1-1
  filter: ether proto 0x88cc
  label: LLDP
  color: "#1c7ed6"
```

**Task 1.** Start the LLDP daemon on `sw2`, on its two uplinks only, and make it send its port
*names* (by default it sends a MAC address):

```bash on:sw2
lldpd -I eth1,eth2
sleep 2
lldpcli configure lldp portidsubtype ifname
lldpcli show neighbors summary
```

```vendors
ios-xe:
  cmd: |
    lldp run
    show lldp neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-lldp.html
junos:
  cmd: show lldp neighbors
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/concept/lldp-op-md-cmd-table.html
```

**Predict.** Which `sw2` port will `sw1` see on ethernet-1/1?

Within 30 seconds:

```on:sw1
show system lldp neighbor interface ethernet-1/*
```

```text
| ethernet-1/1 | 02:00:00:00:0B:22 | sw2 | 02:00:00:00:0B:22 | 9 seconds ago | 7 seconds ago | eth2 |
| ethernet-1/2 | 02:00:00:00:0B:22 | sw2 | 02:00:00:00:0B:22 | 9 seconds ago | 7 seconds ago | eth1 |
```

Read the seven columns of SR Linux `show system lldp neighbor` left to right:

| Column | First row | Meaning |
|---|---|---|
| `Name` | `ethernet-1/1` | the local interface |
| `Neighbor` | `02:00:00:00:0B:22` | the neighbor's identifier |
| `Neighbor System Name` | `sw2` | the neighbor's name |
| `Neighbor Chassis ID` | `02:00:00:00:0B:22` | the far box; identical on both rows, proving both cables reach the same switch |
| `Neighbor First Message`, `Neighbor Last Update` | `9 seconds ago`, `7 seconds ago` | two ages; the last update resets every 30 s |
| `Neighbor Port` | `eth2` | the Port ID (`eth1` on the `ethernet-1/2` row) |

### What happened

The cables are crossed: ethernet-1/1 goes to `sw2` eth2. `lldpcli` on `sw2` agrees from its side
(eth2 hears `ethernet-1/1`). Both rows show the same chassis ID, so both members really do go to
the same box, which is the other thing worth checking on every LAG.

What `sw1` read is a Port ID TLV, and its first byte says how to read the rest. That byte is the
**subtype**. 802.1AB defines seven, among them a MAC address (3), an interface name (5) and a
locally assigned string (7). Before Task 1, `lldpd` on `sw2` would have used subtype 3 and six bytes
of MAC address, which is why `sw1` showed a MAC as its port. `portidsubtype ifname` switches it to
subtype 5 and the interface's name, so the receiver can print `eth2` (lldpcli shows the subtype
before the value: `ifname eth2`, `mac 02:00:00:00:0b:22`). This is the TLV `sw2` now sends out of eth2:

```figure
type: header
width: 16
title: Port ID TLV in the LLDPDU sw2 sends out of eth2, after Task 1
note: "Layout from IEEE 802.1AB; subtypes from the IEEE LLDP-V2-TC-MIB and lldpd's lldp-const.h."
fields:
  - {name: TLV Type, short: Type, bits: 7, value: 2, about: Port ID}
  - {name: TLV Information String Length, short: Length, bits: 9, value: 5, about: "1 byte of subtype plus 4 bytes of name"}
  - {name: Port ID Subtype, short: Subtype, bits: 8, value: 5, highlight: true, about: "interface name; 3 would be a MAC address"}
  - {name: Port ID, bytes: 4, value: "eth2", highlight: true, about: "1 to 255 bytes; its meaning depends on the subtype"}
```

The Chassis ID TLV (type 1) works the same way with its own list of subtypes: `lldpd` on `sw2`
sends subtype 4, a MAC address (`mac 02:00:00:00:0b:22` in `lldpcli`). Together the two IDs are the
key the receiver files the neighbor under (see the first Going deeper below).

Step through the exchange that revealed the crossed cables. The chips show what each of sw1's ports
learns.

```show
title: What sw1 learns on each cable
text: Simulated. sw2's lldpd now sends on eth1 and eth2, with port names as the Port ID.
tables:
  "sw1: LLDP neighbors":
    columns: [local port, chassis ID, system name, port ID, TTL]
    rows: []
simulate:
  - caption: sw1 has been sending LLDP on both cables all along, but until Task 1 nothing on sw2 was listening or answering, so sw1's neighbor table was empty.
    ports:
      sw1:e1-1: {text: no neighbor, tone: muted}
      sw1:e1-2: {text: no neighbor, tone: muted}
  - caption: sw2 sends an LLDP message out of eth2 saying chassis 02:00:00:00:0b:22, system sw2, port eth2. That cable lands on sw1's e1-1, so e1-1 records sw2's eth2, not eth1 as the sheet said.
    ports: {sw1:e1-1: {text: "sw2 · eth2", tone: warn}}
    tables: {"sw1: LLDP neighbors": {set: [["e1-1", "02:…:0b:22", sw2, eth2, "120 s"]]}}
  - caption: Out of eth1 the message says port eth1, and it lands on sw1's e1-2. The cables are crossed.
    ports: {sw1:e1-2: {text: "sw2 · eth1", tone: warn}}
    tables: {"sw1: LLDP neighbors": {set: [["e1-2", "02:…:0b:22", sw2, eth1, "120 s"]]}}
  - caption: Both rows show the same chassis ID, so both LAG members reach the same switch. Neither message went any further than sw1; LLDP is never forwarded, so pc1 never sees sw2's announcements.
    send: [{from: sw1, to: pc1, label: "sw2's LLDP", color: "#c92a2a", drop: "never forwarded"}]
  - caption: Task 2 makes the descriptions match what LLDP reports. If sw2 ever goes silent, sw1 keeps these entries for their TTL, 120 seconds, then removes them.
    ports:
      sw1:e1-1: {text: "desc sw2 eth2", tone: ok}
      sw1:e1-2: {text: "desc sw2 eth1", tone: ok}
```

```show
title: sw1's neighbor table, one cable at a time
text: show system lldp neighbor on sw1, read one row at a time.
simplifies: Output from the lab's own run; the header, the borders and the First Message column are left out.
scene: {type: terminal, host: "sw1 (SR Linux)", prompt: "A:sw1#", from: "switching-lacp-lldp-lldp, SR Linux 25.10 show system lldp neighbor"}
simulate:
  - caption: ethernet-1/1 hears sw2, and the port sw2 names is eth2, not eth1 as the cabling sheet said.
    run:
      cmd: show system lldp neighbor interface ethernet-1/*
      out: "| ethernet-1/1 | 02:00:00:00:0B:22 | sw2 | 02:00:00:00:0B:22 | 7 seconds ago | eth2 |"
      hl: {"ethernet-1/1": info, "| eth2 |": warn}
  - caption: ethernet-1/2 hears sw2's eth1, so the cables are crossed. Both rows carry the same chassis ID, the far switch's own ID, so both LAG members reach the same switch.
    run:
      out: "| ethernet-1/2 | 02:00:00:00:0B:22 | sw2 | 02:00:00:00:0B:22 | 7 seconds ago | eth1 |"
      hl: {"| eth1 |": warn, "| sw2 | 02:00:00:00:0B:22": ok}
```

```quiz
question: "sw1's e1-1 reports neighbor sw2, port eth2. What does that tell you about the cable plugged into e1-1?"
choices:
  - text: "Its far end is plugged into sw2's eth2"
    correct: true
    why: "LLDP messages are never forwarded, so what a port hears always comes from the device at the other end of that one cable, describing its own port."
  - text: "sw2's eth2 is somewhere on the path, maybe several switches away"
    why: "A bridge never forwards frames to the LLDP address, so a neighbor entry is always exactly one cable away."
  - text: "sw1's e1-1 has been renamed eth2"
    why: "The Port ID describes the sender's port. sw1's own port names don't change; only its descriptions, which you set by hand."
```

```quiz
question: "Why is the same chassis ID on both of sw1's rows worth checking on a LAG?"
choices:
  - text: "It proves both members reach the same switch, which a LAG requires"
    correct: true
    why: "The chassis ID names the box at the far end. Two different IDs would mean a cable goes to a different switch, which LACP would also keep out of the bundle."
  - text: "It proves the cables are not crossed"
    why: "The cables here are crossed and the chassis IDs still match. Crossing shows up in the port IDs, not the chassis ID."
  - text: "It means LLDP and LACP agree on the hash policy"
    why: "Neither protocol carries the hash policy. The chassis ID is only about which device is on the other end."
```

```quiz
question: "Why did Task 1 start lldpd with `-I eth1,eth2` instead of on every interface?"
choices:
  - text: "To keep it off eth0, the shared management network, where it would announce sw2 to every other lab on the machine"
    correct: true
    why: "LLDP introduces a device to whatever is on each port. Limiting it to the real cables keeps that information where you meant it."
  - text: "Because LLDP can only run on two ports at once"
    why: "LLDP can run on every port of a switch. Limiting it is a choice about where to share the information."
  - text: "Because eth0 would forward LLDP to the internet"
    why: "LLDP frames are never forwarded beyond one link. The concern is the devices directly on the management network."
```

**Task 2.** Fix the descriptions on `sw1` to match what LLDP reports:

```on:sw1
enter candidate
set / interface ethernet-1/1 description "sw2 eth2"
set / interface ethernet-1/2 description "sw2 eth1"
commit now
info interface ethernet-1/* description
```

Now the sheet is wrong and the switch is right. Update the sheet too.

<details class="deeper"><summary>Going deeper: how a receiver stores and forgets neighbors</summary>

LLDP has no handshake and no acknowledgments: each side announces, and each side keeps what it
hears. 802.1AB defines exactly how.

**The key.** A receiver files each neighbor under its **MAC Service Access Point (MSAP) identifier**, the pair (Chassis ID,
Port ID). The MSAP is simply "that port on that box". A frame with a
known pair refreshes the entry; a new pair creates a new one. That's why a port can list several
neighbors (a phone and the PC behind it, for example). Changing the Port ID, as Task 1 does,
changes the pair: `lldpd` then sends a shutdown frame (TTL 0) for the old pair first, so a
neighbor that honors it drops the old entry at once instead of listing the same port twice until
it ages out.

**Aging.** Each entry lives for the TTL in the last frame received from it. With the defaults
(`msgTxInterval` 30 s, `msgTxHold` 4) the TTL is 120 s, so three announcements can be lost
before a neighbor disappears. A device that shuts LLDP down cleanly sends
a **shutdown LLDPDU** with TTL 0, and the neighbor deletes it at once.

**Fast start.** Waiting 30 s for the first announcement would be slow, so when a new neighbor
appears, 802.1AB (2009 edition) sends a short burst: `txFastInit` (4) frames, one every
`msgFastTx` (1 s), then settles at 30 s. A credit counter (`txCreditMax`, 5) stops a flapping port
from flooding announcements.

**Direction is configurable.** Each port can transmit and receive, only transmit, only receive, or
neither (802.1AB's `adminStatus`). On untrusted access ports, "receive only" lets you see what's
plugged in without telling it anything about the switch.

</details>

<details class="deeper"><summary>Going deeper: LLDP and the management network</summary>

`lldpd` talks on every interface unless told otherwise, including `eth0`, the containers' shared
management network. There it would announce `sw2` to every other lab on this machine. That's why
Task 1 limits it with `-I eth1,eth2`: send LLDP only on the cables you mean.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-lacp-lldp-lldp
```

## Security lens

- LLDP tells anyone on the cable the switch's name, model, software version and often a management
  address: a reconnaissance gift. Look at the system description `sw1` sees from `sw2`: it includes
  the exact kernel version.
- Notice it: `show system lldp neighbor` on an access port should list nothing, or a phone; a
  laptop running `lldpcli` shows up as a neighbor too.
- Stop it: send LLDP only on infrastructure links, and send less (no system description) where
  you can't avoid it.

## Further consideration

1. LLDP finds miscabling, but only after it happens. How would you check every cable in a data
   center against the plan automatically, and what would you do with a mismatch?
2. Internet Protocol (IP) phones use LLDP-MED to learn their voice virtual LAN (VLAN), a
   separate local area network for calls. What could a laptop that pretends to be a phone gain?

## Reference

- [IEEE 802.1AB-2016](https://standards.ieee.org/ieee/802.1AB/6047/): LLDP, its TLVs and timers
- [lldpd(8) / lldpcli(8)](https://lldpd.github.io/usage.html): `lldpd -I`, `lldpcli configure lldp
  portidsubtype`; by default the MAC address is the Port ID unless the interface has an alias;
  `portidsubtype ifname` forces the name (What happened)
- [IEEE LLDP-V2-TC-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-TC-MIB-200906080000Z.txt): Port ID subtypes (macAddress 3, interfaceName 5, local 7) and Port ID size 1–255 bytes (What happened)
- [lldpd `src/lldp-const.h`](https://github.com/lldpd/lldpd/blob/master/src/lldp-const.h): chassis and port ID subtype numbers (What happened)
- [Nokia SR Linux: LLDP](https://documentation.nokia.com/srlinux/25-10/books/interfaces/lldp.html):
  LLDP on by default, `show system lldp neighbor`
- [IEEE LLDP-V2-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt): TTL = interval × hold (120 s), `txFastInit` 4, `msgFastTx` 1 s, `txCreditMax` 5, `adminStatus` txOnly/rxOnly (Going deeper: storing and forgetting)
- [lldpd `src/daemon/protocols/lldp.c`](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c): shutdown LLDPDU with TTL 0, sent when the port's ID changes (Going deeper: storing and forgetting)
