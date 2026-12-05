# Who is on the other end? LLDP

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

In `switching-lacp-lldp-lag` and `switching-lacp-lldp-hashing`, you bundled two cables with Link
Aggregation Control Protocol (LACP) and balanced flows across them (see
`switching-reading-lacp-lldp` for the full background). A LAG works even when its cables are
crossed, so cabling mistakes hide until maintenance night. This lab uses the **Link Layer
Discovery Protocol (LLDP)** to discover what is actually plugged into each port.

**How LLDP works (Institute of Electrical and Electronics Engineers (IEEE) 802.1AB).** Every LLDP-enabled port periodically broadcasts a one-way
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
title: LLDPDU TLV sequence (IEEE 802.1AB-2016 §8.2)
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
title: LLDP TLV format (IEEE 802.1AB-2016 §8.4.1)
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

- `switching-lacp-lldp-lag`: the two cables between `sw1` and `sw2`.

## Switches that introduce themselves

The **Link Layer Discovery Protocol (LLDP)** (IEEE 802.1AB, from the Institute of Electrical and
Electronics Engineers) has each device send a short message out of every port, every 30 seconds:
"I am *this system*, and this is *my port*". The neighbour stores it for the time to live (TTL) in
the message, 120 seconds by default, and never forwards it. So what you read on a port is always
the device at the far end of *that cable*.

| Field (TLV) | Example from sw1 | Answers |
|---|---|---|
| Chassis ID | `1A:D2:02:FF:00:00` | which box |
| Port ID | `ethernet-1/1` | which port on that box |
| System name | `sw1` | what people call it |
| System description | `SRLinux-v25.10.1 …` | what software it runs |

(A TLV, type-length-value, is one labelled field in the message.)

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/multicast-l2/topics/concept/lldp-op-md-cmd-table.html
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

Read those seven columns in SR Linux `show system lldp neighbor` left to right: local interface
(`ethernet-1/1`), neighbour `Neighbor` identifier (`02:00:00:00:0B:22`), `System Name` (`sw2`),
`Chassis ID` (`02:00:00:00:0B:22` — identical on both rows, proving both cables reach the same
switch), `First Message` age, `Last Update` age (resets every 30 s), and `Port ID` (`eth2` on
`ethernet-1/1`, `eth1` on `ethernet-1/2`).

### What happened

The cables are crossed: ethernet-1/1 goes to `sw2` eth2. `lldpcli` on `sw2` agrees from its side
(eth2 hears `ethernet-1/1`). Both rows show the same chassis ID, so both members really do go to
the same box, which is the other thing worth checking on every LAG.

**Task 2.** Fix the descriptions on `sw1` to match what LLDP reports:

```on:sw1
enter candidate
set / interface ethernet-1/1 description "sw2 eth2"
set / interface ethernet-1/2 description "sw2 eth1"
commit now
info interface ethernet-1/* description
```

Now the sheet is wrong and the switch is right. Update the sheet too.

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
- [Nokia SR Linux: LLDP](https://documentation.nokia.com/srlinux/25-10/books/interfaces/lldp.html):
  LLDP on by default, `show system lldp neighbor`
