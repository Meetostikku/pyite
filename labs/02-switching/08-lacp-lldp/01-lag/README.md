# Two cables, one link: LACP

## Scenario

`sw1` (a Nokia SR Linux switch) and `sw2` (a Linux switch) are joined by two cables. Only one is in
use: the second is shut on `sw1`, because two plain cables between two switches make a loop.
Traffic between the PCs is growing, and you want both cables working, plus no outage when one is
pulled. In this lab you bundle them into one logical link.

| Node | Role | Ports |
|---|---|---|
| `sw1` | SR Linux switch, mac-vrf `lan` | ethernet-1/1 and ethernet-1/2 → sw2 (1/2 shut), ethernet-1/3 → pc1 |
| `sw2` | Linux switch, bridge `br0` | eth1 and eth2 → sw1, eth3 → pc2 |
| `pc1` | PC | `192.168.1.11/24` |
| `pc2` | PC | `192.168.1.12/24` |

## Concepts for this lab

Before bundling cables, understand how Link Aggregation Control Protocol (LACP) verifies both ends
of every wire before carrying a single user frame. For the full Link Aggregation Control Protocol
Data Unit (LACPDU) layout, hashing policies and Link Layer Discovery Protocol (LLDP) walkthrough,
see `switching-reading-lacp-lldp`.

**Why a LAG beats a spanning-tree spare link.** Spanning Tree Protocol (STP) solves redundant
cables by blocking the spare link, wasting half your bandwidth and taking seconds to fail over. A
**Link Aggregation Group (LAG)** — called a **bond** in Linux — merges parallel cables between the
*same* two switches into one logical bridge port. Because the bridge sees one port, no loop exists,
STP blocks nothing, and both cables carry traffic simultaneously.

**LACP negotiation (Institute of Electrical and Electronics Engineers (IEEE) 802.1AX / 802.3ad).**
Each switch sends **LACPDUs** on every member port to the Slow Protocols multicast Media Access
Control (MAC) address `01:80:c2:00:00:02` (EtherType `0x8809`, subtype `0x01`). Every LACPDU
carries **Actor** (this switch) and **Partner** (what it last heard from the peer) Type-Length-Value
(TLV) fields:

```figure
type: stack
title: LACPDU frame layout (IEEE 802.1AX §6.4.2.2)
layers:
  - {name: Subtype & Ver, bytes: 2, note: "0x01 · 0x01", about: "Slow Protocols Subtype (0x01 = LACP) and Version Number (0x01)"}
  - {name: Actor TLV, bytes: 20, note: "Type 0x01", highlight: true, about: "This switch's System ID, Key, Port and State"}
  - {name: Partner TLV, bytes: 20, note: "Type 0x02", highlight: true, about: "What this switch last heard from the peer"}
  - {name: Collector TLV, bytes: 16, note: "Type 0x03", about: "Collector Max Delay (2 bytes) + 12 reserved bytes"}
  - {name: Terminator + Pad, bytes: 52, note: "Type 0x00 · 50 B pad", about: "Terminator TLV (2 bytes) followed by 50 reserved zero bytes"}
```

```figure
type: header
title: LACPDU Actor Information TLV (IEEE 802.1AX §6.4.2.2), fast active member
fields:
  - {name: TLV Type, short: Type, bits: 8, value: "0x01", about: "0x01 = Actor Information (0x02 = Partner Information, identical layout)"}
  - {name: Actor Information Length, short: Len, bits: 8, value: 20, about: "Length of this TLV in bytes (always 20)"}
  - {name: Actor System Priority, short: Sys Prio, bits: 16, value: 32768, about: "Tie-breaker priority for port selection (lower wins)"}
  - {name: Actor System, short: System MAC, bits: 48, about: "6-byte base MAC address of the sending switch"}
  - {name: Actor Key, short: Key, bits: 16, about: "Operational key identifying which LAG bundle this port belongs to"}
  - {name: Actor Port Priority, short: Port Prio, bits: 16, about: "Port tie-breaker priority within the LAG"}
  - {name: Actor Port, short: Port, bits: 16, about: "Physical port number on the sending switch"}
  - {name: Expired, short: E, bits: 1, value: 0, about: "Receive machine is in Expired state"}
  - {name: Defaulted, short: D, bits: 1, value: 0, about: "Using default Partner values (no LACPDUs heard)"}
  - {name: Distributing, short: Di, bits: 1, value: 1, highlight: true, about: "Transmitting user frames on this member"}
  - {name: Collecting, short: C, bits: 1, value: 1, highlight: true, about: "Accepting incoming user frames on this member"}
  - {name: Synchronization, short: S, bits: 1, value: 1, about: "Link is IN_SYNC with the aggregator"}
  - {name: Aggregation, short: Ag, bits: 1, value: 1, about: "Link is aggregatable"}
  - {name: LACP Timeout, short: T, bits: 1, value: 1, about: "1 = Short/fast (1 s / 3 s), 0 = Long/slow (30 s / 90 s)"}
  - {name: LACP Activity, short: Ac, bits: 1, value: 1, about: "1 = Active (sends LACPDUs), 0 = Passive (replies only)"}
  - {name: Reserved, bits: 24, value: 0, about: "Reserved; set to zero"}
```

- **System ID (8 bytes):** 2-byte System Priority (default `32768`) + 6-byte base MAC address.
- **Operational Key (2 bytes):** identifies which bundle this port belongs to (all members of one
  LAG share the same key).
- **Port ID (4 bytes):** port priority + port number.
- **State byte (8 bit flags):** **Activity** (Active sends LACPDUs; Passive only replies — Passive
  + Passive never comes up), **Timeout** (**Fast/Short** = 1 s interval / 3 s timeout; **Slow/Long**
  = 30 s interval / 90 s timeout), **Aggregation** (aggregatable), **Synchronization** (`IN_SYNC`
  once Partner System ID and Key match across members), **Collecting** (accepting frames), and
  **Distributing** (transmitting frames). A healthy fast active member has state `0x3f`.

**Why LACP rejects miscabled links.** A member port only enters `IN_SYNC` and joins the active
aggregator when its Partner System ID and Partner Operational Key match the other members of the
bundle. If one cable is unplugged, shut on the far end, or plugged into a different switch, LACP
keeps that cable out of the bundle rather than blackholing traffic or creating a loop.

**Reading Linux bonding and SR Linux LACP output.** In `cat /proc/net/bonding/bond0`, check
`Aggregator ID` (all active members share the same ID), `Number of ports` (how many cables are
bundled), and each member's `Partner Mac Address` (`00:00:00:00:00:00` means no LACP partner
heard). In SR Linux `show lag lag1 lacp-state`, check `Synchronization` (`IN_SYNC`), `Collecting`
(`true`), `Distributing` (`true`), and `Partner Id` (must match `sw2`'s system MAC on every
member).

## Before you start

- `switching-spanning-tree-root`: why a loop of switches melts a local area network (LAN).

## Blocked, or bundled

With Spanning Tree Protocol (STP), the second cable just sits blocked: you pay for it and it carries
nothing until the first one fails. The other answer is a **link aggregation group (LAG)**: both
switches treat the cables as *one* link. One bridge port on each side means no loop, so STP has
nothing to block, and frames are shared out across the members.

Bundling has to be agreed. If one side bundles and the other doesn't, or a cable goes to the wrong
switch, the bundle becomes a loop or a black hole.

The **Link Aggregation Control Protocol (LACP)**
(IEEE 802.1AX, first published as 802.3ad by the Institute of Electrical and Electronics Engineers)
checks first. Each side sends a small LACP message on every member, once a second in *fast* mode,
saying "I'm system X, this bundle is key K, this is my port P". A cable joins the bundle only once
both ends agree they're the same pair of systems and the same bundle.

```show
title: LACP brings a member up
text: Simulated, both members at once. Each side learns its partner, then both start using the cable.
simulate:
  - {from: sw1, to: sw2, label: "LACP: sw1, prio 32768, key 1", color: "#1c7ed6", at: 0}
  - {from: sw2, to: sw1, label: "LACP: sw2, key 15, sees sw1", color: "#1c7ed6", at: 0.9}
  - {from: sw1, to: sw2, label: "LACP: in sync, distributing", color: "#2b8a3e", at: 1.8}
  - {path: [pc1, sw1, sw2, pc2], label: "frames on the LAG", color: "#e8590c", at: 2.8}
```

**Task 1.** On `sw2`, make a bond in 802.3ad (LACP) mode, move eth1 and eth2 into it, and put the
bond in the bridge instead:

```bash on:sw2
ip link add bond0 type bond mode 802.3ad lacp_rate fast miimon 100
for i in eth1 eth2; do ip link set $i nomaster; ip link set $i down; ip link set $i master bond0; done
ip link set bond0 master br0
ip link set bond0 up
ip link set eth1 up
ip link set eth2 up
cat /proc/net/bonding/bond0
```

**Predict.** `sw1` doesn't speak LACP yet, and its end of one cable is shut. What does `sw2` show
as its partner? Does **pc2 pings pc1** still work?

`Partner Mac Address: 00:00:00:00:00:00` and `Number of ports: 1`: `sw2` has heard nobody, so it
picks one cable and uses it on its own. Look at which one: the active `Aggregator ID` is eth1's, and
eth1 leads to sw1's shut ethernet-1/2. The ping fails. Without a partner, `sw2` can't tell a cable
that works from one that goes nowhere: in this lab the link stays up at both ends either way. That's exactly
the check LACP adds.

**Task 2.** On `sw1`, take ethernet-1/1 out of the mac-vrf, make both cables members of `lag1` with
LACP, and put `lag1` in the mac-vrf:

```on:sw1
enter candidate
delete / network-instance lan interface ethernet-1/1.0
delete / interface ethernet-1/1 subinterface 0
set / interface ethernet-1/2 description "sw2 eth2"
set / interface ethernet-1/1 ethernet aggregate-id lag1
set / interface ethernet-1/2 ethernet aggregate-id lag1
set / interface ethernet-1/2 admin-state enable
set / interface lag1 admin-state enable
set / interface lag1 lag lag-type lacp
set / interface lag1 lag lacp lacp-mode ACTIVE
set / interface lag1 lag lacp interval FAST
set / interface lag1 subinterface 0 type bridged
set / network-instance lan interface lag1.0
commit now
show lag lag1 lacp-state
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/1
     channel-group 1 mode active
    interface GigabitEthernet1/0/2
     channel-group 1 mode active
    show lacp 1 neighbor
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html
junos:
  cmd: show lacp interfaces ae0
  doc: https://juniper.net/documentation/en_US/junos13.2/topics/reference/command-summary/show-lacp-interfaces-ex-series.html
```

### What happened

Both members show `IN_SYNC` on `sw1`, with sw2's system ID as `Partner Id`. On `sw2`, run
**sw2: the bond and its partner**: `Number of ports: 2`, and each member's partner is `sw1`'s
system Media Access Control (MAC) address. The two sides compared notes on every cable, found the same partner and the same key at
the other end, and only then set *collecting* and *distributing*: receive and send user frames.

Each side has one port in its bridge now, `lag1.0` on `sw1` and `bond0` on `sw2`, so the second
cable adds capacity without adding a loop. If you had cabled ethernet-1/2 to a third switch, LACP
would see a different partner there and keep that member out.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-lacp-lldp-lag
```

## Security lens

- LACP trusts what it hears. A device on a member port that copies the partner's system ID and key
  can join the bundle and receive a share of the traffic.
- Notice it: `show lag lag1 lacp-state` lists a `Partner Id` per member; every member should show
  the same one.
- Stop it: LAG member ports belong in locked rooms; some switches can also pin the expected partner
  system ID.

## Further consideration

1. A LAG with static bundling and no LACP also works, until a cable is moved to the wrong switch.
   What happens then, and why does LACP catch it?
2. Two cables to *two different* switches can't form a LAG without help. What problem does
   multi-chassis LAG, or multihoming in an Ethernet virtual private network (VPN), solve, and what new risk does it add?

## Reference

- [IEEE 802.1AX-2020](https://standards.ieee.org/ieee/802.1AX/6768/): link aggregation and LACP
- [Linux kernel: bonding driver](https://docs.kernel.org/networking/bonding.html): `mode 802.3ad`,
  `lacp_rate`, `/proc/net/bonding/bond0`
- [Nokia SR Linux: LAG](https://documentation.nokia.com/srlinux/25-10/books/interfaces/lag.html):
  `aggregate-id`, `lag-type lacp`, `show lag … lacp-state`
