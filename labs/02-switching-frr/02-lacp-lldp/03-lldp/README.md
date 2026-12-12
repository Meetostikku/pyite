# Who is on the other end? LLDP

## Scenario

The link aggregation group (LAG) works, and the cabling sheet says it's wired straight across.
`sw1`'s port descriptions were typed from that sheet:

| sw1 port | Description (from the sheet) |
|---|---|
| eth1 | `sw2 eth1` |
| eth2 | `sw2 eth2` |

Inside a LAG a crossed pair of cables still works, so nobody would notice until someone pulls "the
eth1 cable" for maintenance and takes down the wrong one. In this lab you let the switches tell you
what is really connected.

## Concepts for this lab

In `switching-lacp-lldp-lag-frr` and `switching-lacp-lldp-hashing-frr`, you bundled two cables with Link
Aggregation Control Protocol (LACP) and balanced flows across them (see
`switching-reading-lacp-lldp` for the full background). A LAG works even when its cables are
crossed, so cabling mistakes hide until maintenance night. This lab uses the **Link Layer
Discovery Protocol (LLDP)** to discover what is actually plugged into each port.

**How LLDP works (Institute of Electrical and Electronics Engineers (IEEE) 802.1AB).** Every LLDP-enabled port periodically sends a one-way multicast
announcement — a **Link Layer Discovery Protocol Data Unit (LLDPDU)** — every **30 seconds** (`msgTxInterval`) to the
reserved **Nearest Bridge** multicast Media Access Control (MAC) address **`01:80:c2:00:00:0e`**
with EtherType **`0x88cc`**. Standard 802.1D/802.1Q bridges are required *never* to forward frames
sent to `01:80:c2:00:00:0e`, guaranteeing that every neighbour you see is directly attached to the
far end of that exact cable.

**Type-Length-Value (TLV) structure.** Inside an LLDPDU is a sequence of **TLV** blocks (7-bit
Type, 9-bit Length, followed by Value). Every LLDPDU must start with three mandatory TLVs —
Chassis ID, Port ID, and Time to Live (TTL) — and end with Type 0 (End of LLDPDU):

```figure
type: stack
title: LLDPDU TLV sequence
note: "Layout from IEEE 802.1AB-2016 §8.2."
layers:
  - {name: Chassis ID TLV, note: "Type 1 · mandatory", highlight: true, about: "Uniquely identifies the neighbour device (usually its base MAC)"}
  - {name: Port ID TLV, note: "Type 2 · mandatory", highlight: true, about: "Identifies the exact far-end port (ifname or port MAC)"}
  - {name: TTL TLV, bytes: 4, note: "Type 3 · 120 s", about: "How long the receiver keeps this neighbour record"}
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

- **Type 1 — Chassis ID (mandatory):** uniquely identifies the far box (usually its base MAC).
  Checking that every LAG member reports the same Chassis ID confirms all cables reach the same
  switch.
- **Type 2 — Port ID (mandatory):** identifies the exact far-end port. By default `lldpd` sends
  the port's MAC address; setting `portidsubtype ifname` sends the human-readable interface name
  (`eth1`, `eth2`).
- **Type 3 — TTL (mandatory):** tells the receiver how long to keep the entry before
  ageing it out (default **120 seconds** on `lldpd` / 802.1AB-2005; `(30 × 4) + 1 = 121 s` in
  802.1AB-2016; `0` means "delete immediately").
- **Optional TLVs:** System Name (Type 5), System Description (Type 6, Operating System (OS) and version), System
  Capabilities (Type 7), and Management Address (Type 8).

## Before you start

- `switching-lacp-lldp-lag-frr`: the two cables between `sw1` and `sw2`.

## Switches that introduce themselves

The **Link Layer Discovery Protocol (LLDP)** (IEEE 802.1AB, from the Institute of Electrical and
Electronics Engineers) has each device send a short message out of every port, every 30 seconds:
"I am *this system*, and this is *my port*". The neighbour stores it for the time to live (TTL) in
the message, 120 seconds by default, and never forwards it. So what you read on a port is always
the device at the far end of *that cable*.

| Field (TLV) | Example from sw1 | Answers |
|---|---|---|
| Chassis ID | `mac aa:c1:ab:91:d5:e2` (yours differs) | which box |
| Port ID | `mac aa:c1:ab:91:d5:e2`, by default | which port on that box |
| Port description | `eth1` | the port's name, when the ID isn't |
| System name | `sw1` | what people call it |
| System description | `Alpine Linux v3.20 Linux 6.8.0 …` | what software it runs |

(A TLV, type-length-value, is one labelled field in the message.)

`sw1` already runs `lldpd`, the open-source LLDP daemon, on its cables (the FRR image starts it);
`sw2` doesn't run it yet. So `sw2` hears `sw1`, but not the other way round. Notice that `sw1`
sends a MAC address as its Port ID, which tells a human nothing; `sw2` will do better.

```show
title: LLDP on the two cables
text: Live LLDP between sw1 and sw2. Before Task 1 you'll only see sw1's messages.
live:
  link: sw1:eth1
  filter: ether proto 0x88cc
  label: LLDP
  color: "#1c7ed6"
```

**Task 1.** Start the LLDP daemon on `sw2`, on its two uplinks only, and make it send its port
*names* (by default it sends a Media Access Control (MAC) address):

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

**Predict.** Which `sw2` port will `sw1` see on eth1?

Within 30 seconds:

```bash on:sw1
lldpcli show neighbors summary
```

```text
Interface:    eth1, via: LLDP
  Chassis:
    ChassisID:    mac 02:00:00:00:0b:22
    SysName:      sw2
  Port:
    PortID:       ifname eth2
    PortDescr:    eth2
    TTL:          120
-------------------------------------------------------------------------------
Interface:    eth2, via: LLDP
  Chassis:
    ChassisID:    mac 02:00:00:00:0b:22
    SysName:      sw2
  Port:
    PortID:       ifname eth1
    PortDescr:    eth1
    TTL:          120
```

Read each block top to bottom. `Interface` is `sw1`'s own port, the near end of the cable.
`ChassisID` (`mac 02:00:00:00:0b:22`) names the box at the far end, and it is the same in both
blocks, proving both cables reach the same switch. `SysName` is that box's name. `PortID` is the
far end's port, now sent as a name (`ifname eth2`) thanks to `portidsubtype ifname`. `TTL: 120`
is how many seconds `sw1` keeps the entry without hearing a fresh message.

### What happened

The cables are crossed: `sw1`'s eth1 goes to `sw2` eth2. `lldpcli show neighbors` on `sw2` agrees
from its side (eth2 hears `sw1`, port description `eth1`). Both rows show the same chassis ID, so both members really do go to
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
key the receiver files the neighbour under (see the first Going deeper below).

Step through the exchange that revealed the crossed cables. The chips show what each of sw1's ports
learns.

```show
title: What sw1 learns on each cable
text: Simulated. sw2's lldpd now sends on eth1 and eth2, with port names as the Port ID.
tables:
  "sw1: LLDP neighbours":
    columns: [local port, chassis ID, system name, port ID, TTL]
    rows: []
simulate:
  - caption: sw1 has been sending LLDP on both cables all along, but until Task 1 nothing on sw2 was listening or answering, so sw1's neighbour table was empty.
    ports:
      sw1:eth1: {text: no neighbour, tone: muted}
      sw1:eth2: {text: no neighbour, tone: muted}
  - caption: sw2 sends an LLDP message out of eth2 saying chassis 02:00:00:00:0b:22, system sw2, port eth2. That cable lands on sw1's eth1, so eth1 records sw2's eth2, not eth1 as the sheet said.
    ports: {sw1:eth1: {text: "sw2 · eth2", tone: warn}}
    tables: {"sw1: LLDP neighbours": {set: [["eth1", "02:…:0b:22", sw2, eth2, "120 s"]]}}
  - caption: Out of eth1 the message says port eth1, and it lands on sw1's eth2. The cables are crossed.
    ports: {sw1:eth2: {text: "sw2 · eth1", tone: warn}}
    tables: {"sw1: LLDP neighbours": {set: [["eth2", "02:…:0b:22", sw2, eth1, "120 s"]]}}
  - caption: Both rows show the same chassis ID, so both LAG members reach the same switch. Neither message went any further than sw1; LLDP is never forwarded, so pc1 never sees sw2's announcements.
    send: [{from: sw1, to: pc1, label: "sw2's LLDP", color: "#c92a2a", drop: "never forwarded"}]
  - caption: Task 2 makes the descriptions match what LLDP reports. If sw2 ever goes silent, sw1 keeps these entries for their TTL, 120 seconds, then removes them.
    ports:
      sw1:eth1: {text: "desc sw2 eth2", tone: ok}
      sw1:eth2: {text: "desc sw2 eth1", tone: ok}
```

```quiz
question: "sw1's eth1 reports neighbour sw2, port eth2. What does that tell you about the cable plugged into eth1?"
choices:
  - text: "Its far end is plugged into sw2's eth2"
    correct: true
    why: "LLDP messages are never forwarded, so what a port hears always comes from the device at the other end of that one cable, describing its own port."
  - text: "sw2's eth2 is somewhere on the path, maybe several switches away"
    why: "A bridge never forwards frames to the LLDP address, so a neighbour entry is always exactly one cable away."
  - text: "sw1's eth1 has been renamed eth2"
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
configure terminal
interface eth1
 description sw2 eth2
interface eth2
 description sw2 eth1
end
show interface description
```

Now the sheet is wrong and the switch is right. Update the sheet too.

<details class="deeper"><summary>Going deeper: how a receiver stores and forgets neighbours</summary>

LLDP has no handshake and no acknowledgments: each side announces, and each side keeps what it
hears. 802.1AB defines exactly how.

**The key.** A receiver files each neighbour under its **MSAP identifier**, the pair (Chassis ID,
Port ID). The MSAP (MAC Service Access Point) is simply "that port on that box". A frame with a
known pair refreshes the entry; a new pair creates a new one. That's why a port can list several
neighbours (a phone and the PC behind it, for example). Changing the Port ID, as Task 1 does,
changes the pair: `lldpd` then sends a shutdown frame (TTL 0) for the old pair first, so a
neighbour that honours it drops the old entry at once instead of listing the same port twice until
it ages out.

**Ageing.** Each entry lives for the TTL in the last frame received from it. With the defaults
(`msgTxInterval` 30 s, `msgTxHold` 4) the TTL is 120 s, so three announcements can be lost
before a neighbour disappears. A device that shuts LLDP down cleanly sends
a **shutdown LLDPDU** with TTL 0, and the neighbour deletes it at once.

**Fast start.** Waiting 30 s for the first announcement would be slow, so when a new neighbour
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
labctl check switching-lacp-lldp-lldp-frr
```

## Security lens

- LLDP tells anyone on the cable the switch's name, model, software version and often a management
  address: a reconnaissance gift. Run `lldpcli show neighbors details` on `sw2`: `sw1` announces
  its exact kernel version and its management addresses (`MgmtIP`).
- Notice it: `lldpcli show neighbors` on an access port should list nothing, or a phone; a
  laptop running `lldpcli` shows up as a neighbour too.
- Stop it: send LLDP only on infrastructure links, and send less (no system description) where
  you can't avoid it.

## Further consideration

1. LLDP finds miscabling, but only after it happens. How would you check every cable in a data
   centre against the plan automatically, and what would you do with a mismatch?
2. Internet Protocol (IP) phones use LLDP-MED to learn their voice VLAN, a virtual LAN (a
   separate local area network) for calls. What could a laptop that
   pretends to be a phone gain?

## Reference

- [IEEE 802.1AB-2016](https://standards.ieee.org/ieee/802.1AB/6047/): LLDP, its TLVs and timers
- [lldpd](https://lldpd.github.io/usage.html): `lldpd -I`, `lldpcli configure lldp portidsubtype`
- [lldpd(8) / lldpcli(8)](https://lldpd.github.io/usage.html): by default the MAC address is the Port ID unless the interface has an alias; `portidsubtype ifname` forces the name (What happened)
- [IEEE LLDP-V2-TC-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-TC-MIB-200906080000Z.txt): Port ID subtypes (macAddress 3, interfaceName 5, local 7) and Port ID size 1–255 bytes (What happened)
- [lldpd `src/lldp-const.h`](https://github.com/lldpd/lldpd/blob/master/src/lldp-const.h): chassis and port ID subtype numbers (What happened)
- [FRR: interface description](https://docs.frrouting.org/en/latest/zebra.html#interface-commands):
  labelling ports in FRR's configuration
- [IEEE LLDP-V2-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt): TTL = interval × hold (120 s), `txFastInit` 4, `msgFastTx` 1 s, `txCreditMax` 5, `adminStatus` txOnly/rxOnly (Going deeper: storing and forgetting)
- [lldpd `src/daemon/protocols/lldp.c`](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c): shutdown LLDPDU with TTL 0, sent when the port's ID changes (Going deeper: storing and forgetting)
