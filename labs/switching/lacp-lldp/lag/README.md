# Two cables, one link: LACP

## Introduction

**Two cables, one link.** Two switches joined by two cables have a loop, so spanning tree blocks
one of them. The Link Aggregation Control Protocol (LACP) lets both cables carry traffic as one
logical link, and checks both ends of every cable before a single user frame crosses it.

**Why bundle instead of block.** Spanning Tree Protocol (STP) deals with a second cable by blocking
it. That wastes half your bandwidth, and failing over to the spare takes seconds.

A Link Aggregation
Group (LAG) does something else: it merges parallel cables between the *same* two switches into one
logical bridge port. Linux calls a LAG a **bond**. The bridge sees one port, so there is no loop.
STP has nothing to block, and both cables carry traffic at the same time.

**Where it came from.** `switching-reading-lacp-lldp` tells how vendors sold bundling before there
was a standard, and why the standard carries a protocol of its own.

**Where the Linux bond came from.** The Linux bonding driver, the kernel's documentation says,
"originally came from Donald Becker's beowulf patches for kernel 2.0"
([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)).

**The standard.** The work on LACP began in the Institute of Electrical and Electronics Engineers (IEEE) 802.3ad task force, whose standard was approved in March 2000
([task force page](https://www.ieee802.org/3/ad/)).

**Where this lab fits.** This is the first of three labs on link aggregation, after the spanning
tree series and `switching-reading-lacp-lldp`. You bundle two cables into one LAG.
The next lab, `hashing`, asks how the LAG shares traffic between its cables, and `lldp` has the
switches tell each other who is at the far end of each cable.

## Before you start

- `switching-spanning-tree-root`: why a loop of switches melts a local area network (LAN), and
  how spanning tree stops that by blocking the extra link.

## Scenario

<!-- only: srl -->
`sw1` (a Nokia SR Linux switch) and `sw2` (a Linux switch) are joined by two cables. Only one is in
use: the second is shut on `sw1`, because two plain cables between two switches make a loop.
<!-- /only -->
<!-- only: frr -->
`sw1` and `sw2` are two Linux switches, joined by two cables. (`sw1` is an FRR node, and its bridging
is Linux's.) Only one cable is in use. `sw1` leaves the second out of its bridge, because two plain
cables between two switches make a loop.
<!-- /only -->
Traffic between the PCs is growing, and you want both cables working, plus no outage when one is
pulled. In this lab you bundle them into one logical link.

| Node | Role | Ports |
|---|---|---|
<!-- only: srl -->
| `sw1` | SR Linux switch, mac-vrf (SR Linux's bridge) `lan` | ethernet-1/1 and ethernet-1/2 → sw2 (1/2 shut), ethernet-1/3 → pc1 |
<!-- /only -->
<!-- only: frr -->
| `sw1` | Linux switch on an FRR node, bridge `br0` | eth1 and eth2 → sw2 (eth2 up, not in `br0`), eth3 → pc1 |
<!-- /only -->
| `sw2` | Linux switch, bridge `br0` | eth1 and eth2 → sw1, eth3 → pc2 |
| `pc1` | PC | `192.168.1.11/24` |
| `pc2` | PC | `192.168.1.12/24` |

## Concepts for this lab

This lab bundles two cables into one link. The protocol that makes that safe is the Link
Aggregation Control Protocol (LACP). Its job is to check both ends of every cable before a single
user frame crosses it. The reading lesson `switching-reading-lacp-lldp` has the full message layout,
the hashing policies and a walk through the Link Layer Discovery Protocol (LLDP).

**The bond's mode.** The bond in this lab is the Linux bonding driver. It offers several
bonding modes; the one this lab uses is named after the standard, 802.3ad,
and the documentation lists a partner switch that supports it as a prerequisite
([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)).

**What LACP sends.** LACP is a standard of the Institute of Electrical and Electronics Engineers
(IEEE), defined in 802.1AX; the work began as 802.3ad, the name Linux still uses. Each switch sends a small message on every member port,
a Link Aggregation Control Protocol Data Unit (**LACPDU**). It goes to the Slow Protocols multicast
Media Access Control (MAC) address `01:80:c2:00:00:02`, with EtherType `0x8809` and subtype `0x01`.
Each LACPDU carries two blocks of Type-Length-Value (TLV) fields:

- **Actor:** what this switch says about itself.
- **Partner:** what this switch last heard from the switch at the other end.

```figure
type: stack
title: LACPDU frame layout
note: "Layout as in the Linux bonding driver, include/net/bond_3ad.h."
layers:
  - {name: Subtype & Ver, bytes: 2, note: "0x01 · 0x01", about: "Slow Protocols Subtype (0x01 = LACP) and Version Number (0x01)"}
  - {name: Actor TLV, bytes: 20, note: "Type 0x01", highlight: true, about: "This switch's System ID, Key, Port and State"}
  - {name: Partner TLV, bytes: 20, note: "Type 0x02", highlight: true, about: "What this switch last heard from the peer"}
  - {name: Collector TLV, bytes: 16, note: "Type 0x03", about: "Collector Max Delay (2 bytes) + 12 reserved bytes"}
  - {name: Terminator + Pad, bytes: 52, note: "Type 0x00 · 50 B pad", about: "Terminator TLV (2 bytes) followed by 50 reserved zero bytes"}
```

```figure
type: header
title: LACPDU Actor Information TLV, fast active member
note: "Layout as in the Linux bonding driver, include/net/bond_3ad.h."
fields:
  - {name: TLV Type, short: Type, bits: 8, value: "0x01", about: "0x01 = Actor Information (0x02 = Partner Information, identical layout)"}
  - {name: Actor Information Length, short: Len, bits: 8, value: 20, about: "Length of this TLV in bytes (always 20)"}
  - {name: Actor System Priority, short: Sys Prio, bits: 16, value: 32768, about: "Tie-breaker priority for port selection (lower wins)"}
  - {name: Actor System, short: System MAC, bits: 48, about: "6-byte base MAC address of the sending switch"}
  - {name: Actor Key, short: Key, bits: 16, about: "Operational key identifying which LAG this port belongs to"}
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

The Actor block (and the Partner block, which has the same layout) holds four things:

- **System ID (8 bytes):** who the switch is. It is a 2-byte System Priority (`32768` in Cisco's
  output, `65535` by default on a Linux bond) plus the switch's 6-byte base MAC address.
- **Operational Key (2 bytes):** which LAG this port belongs to. All members of one LAG share
  the same key.
- **Port ID (4 bytes):** port priority plus port number.
- **State byte (8 bit flags):** how the port is doing. The six flags this lab uses:

| Flag | Meaning |
|---|---|
| **Activity** | Active sends LACPDUs; Passive only replies. Passive at both ends never comes up. |
| **Timeout** | **Fast/Short**: one LACPDU every 1 s, 3 s timeout. **Slow/Long**: every 30 s, 90 s timeout. |
| **Aggregation** | the port can be bundled (aggregatable) |
| **Synchronization** | `IN_SYNC` once the Partner System ID and Key match across the members |
| **Collecting** | accepting user frames |
| **Distributing** | sending user frames |

A healthy fast, active member has all six set: state `0x3f`.

**Why LACP keeps a miscabled link out.** A member port joins the LAG only when it sees the same
partner as the other members. That means the same Partner System ID and the same Partner
Operational Key. Only then does it reach `IN_SYNC` and join the active aggregator, the logical interface inside the switch
that collects the LAG's members.

Say one cable is unplugged, shut at the
far end, or plugged into a different switch. LACP keeps that cable out of the LAG, rather than
black-holing traffic on it or making a loop.

<!-- only: srl -->
**What to look at in the output.** Each side shows the LAG its own way:
<!-- /only -->
<!-- only: frr -->
**What to look at in the output.** Both switches here bond the Linux way, so one file,
`cat /proc/net/bonding/bond0`, tells you everything on either side:
<!-- /only -->

<!-- only: srl -->
| Where | Field | What it tells you |
|---|---|---|
| `sw2`: `cat /proc/net/bonding/bond0` | `Aggregator ID` | which aggregator a member joined; all active members share the same ID |
| | `Number of ports` | how many cables are bundled |
| | each member's `Partner Mac Address` | who answered on that cable; `00:00:00:00:00:00` means no LACP partner heard |
| `sw1`: `show lag lag1 lacp-state` | `Synchronization` | `IN_SYNC` when the member is in the LAG |
| | `Collecting`, `Distributing` | `true` when the member receives and sends user frames |
| | `Partner Id` | must match `sw2`'s system MAC on every member |
<!-- /only -->
<!-- only: frr -->
| Field | What it tells you |
|---|---|
| `Aggregator ID` | which aggregator a member joined; all active members share the same ID |
| `Number of ports` | how many cables are bundled |
| each member's `Partner Mac Address` | who answered on that cable; `00:00:00:00:00:00` means no LACP partner heard |
| `port state` under `details actor lacp pdu` and `details partner lacp pdu` | the state byte; `63` (`0x3f`) is a healthy fast, active member that is in sync, collecting and distributing |
<!-- /only -->

## Blocked, or bundled

With STP, the second cable just sits blocked: you pay for it and it carries nothing until the
first one fails. The other answer is a **LAG**: both switches treat the cables as *one* link. One
bridge port on each side means no loop, so STP has nothing to block, and frames are shared out across
the members.

Bundling has to be agreed. If one side bundles and the other doesn't, or a cable goes to the wrong
switch, the LAG becomes a loop or a black hole.

**LACP** checks first. Each side sends a small LACP message on every member, once a second in *fast*
mode, saying "I'm system X, this LAG is key K, this is my port P". A cable joins the LAG only once
both ends agree they're the same pair of systems and the same LAG.

<!-- only: srl -->
```show
title: LACP brings a member up
text: Simulated, both members at once. Each side learns its partner, then both start using the cable.
simulate:
  - caption: "sw1 sends an LACP message on each member cable: its System ID (priority 32768 and its MAC), key 32768 for this LAG (SR Linux's default admin key), and its port state. It doesn't know a partner yet."
    send:
      - from: sw1
        to: sw2
        label: "LACP: sw1, prio 32768, key 32768"
        color: "#1c7ed6"
        pdu: {proto: LACPDU, Actor priority: 32768, Actor system: sw1's MAC, Actor key: 32768, Partner: not known yet}
        tag: [Actor key, Partner]
  - caption: "sw2 answers with its own System ID and key 15, and echoes sw1's details back as its Partner. Each side now knows who is on the other end of the cable."
    send:
      - from: sw2
        to: sw1
        label: "LACP: sw2, key 15, sees sw1"
        color: "#1c7ed6"
        pdu: {proto: LACPDU, Actor system: 02:00:00:00:0b:21, Actor key: 15, Partner system: sw1's MAC, Partner key: 32768}
        tag: [Actor key, Partner key]
  - caption: "sw1 sees itself echoed back and the same partner and key on both members, so both are in sync. Each side marks them Collecting and Distributing: the cables are in the LAG."
    send:
      - from: sw1
        to: sw2
        label: "LACP: in sync, distributing"
        color: "#2b8a3e"
        pdu: {proto: LACPDU, Actor key: 32768, Partner system: 02:00:00:00:0b:21, Partner key: 15, State: "Sync, Collecting, Distributing"}
        new: [Partner system, Partner key, State]
        tag: [State]
  - caption: "Frames between pc1 and pc2 now cross the LAG. Spanning tree and forwarding see one link, not two cables."
    send:
      - {path: [pc1, sw1, sw2, pc2], label: "frames on the LAG", color: "#e8590c"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: LACP brings a member up
text: Simulated, both members at once. Each side learns its partner, then both start using the cable.
simulate:
  - caption: "sw1 sends an LACP message on each member cable: its System ID (priority 65535, the Linux bond's default, and its MAC), the key of its bond0 (15 here), and its port state. It doesn't know a partner yet."
    send:
      - from: sw1
        to: sw2
        label: "LACP: sw1, prio 65535, key 15"
        color: "#1c7ed6"
        pdu: {proto: LACPDU, Actor priority: 65535, Actor system: sw1's MAC, Actor key: 15, Partner: not known yet}
        tag: [Actor key, Partner]
  - caption: "sw2 answers with its own System ID and its bond0 key, and echoes sw1's details back as its Partner. Each side now knows who is on the other end of the cable."
    send:
      - from: sw2
        to: sw1
        label: "LACP: sw2, sees sw1"
        color: "#1c7ed6"
        pdu: {proto: LACPDU, Actor system: 02:00:00:00:0b:21, Actor key: 15, Partner system: sw1's MAC}
        tag: [Actor system, Partner system]
  - caption: "sw1 sees itself echoed back and the same partner and key on both members, so both are in sync. Each side marks them Collecting and Distributing: the cables are in the LAG."
    send:
      - from: sw1
        to: sw2
        label: "LACP: in sync, distributing"
        color: "#2b8a3e"
        pdu: {proto: LACPDU, Actor system: sw1's MAC, Partner system: 02:00:00:00:0b:21, State: "Sync, Collecting, Distributing"}
        new: [Partner system, State]
        tag: [State]
  - caption: "Frames between pc1 and pc2 now cross the LAG. Spanning tree and forwarding see one link, not two cables."
    send:
      - {path: [pc1, sw1, sw2, pc2], label: "frames on the LAG", color: "#e8590c"}
```
<!-- /only -->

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

Each option in the first line does one job. `mode 802.3ad` makes the bond speak LACP. `lacp_rate
fast` sets the Timeout bit in sw2's LACPDUs, which asks the *partner* to send every second (the
partner's own setting decides how fast sw2 is asked to send). `miimon 100` polls each member's
link (carrier) every 100 ms, so a pulled cable does not have to wait for three LACP intervals.

<details class="deeper"><summary>Going deeper: reading /proc/net/bonding/bond0 line by line</summary>

The file has three parts: the bond's settings, the aggregator in use, and one block per member.

| Line | Meaning |
|---|---|
| `Bonding Mode: IEEE 802.3ad Dynamic link aggregation` | LACP mode |
| `Transmit Hash Policy: layer2 (0)` | how outgoing frames pick a member (next lab) |
| `MII Status`, `MII Polling Interval (ms): 100` | carrier state and the `miimon` interval |
| `LACP rate: fast` | what this bond asks its partner for |
| `Aggregator selection policy (ad_select): stable` | which aggregator to use when several form |
| `System priority`, `System MAC address` | this bond's System ID (`65535` and the bond's MAC by default) |
| `Active Aggregator Info:` `Aggregator ID`, `Number of ports`, `Actor Key`, `Partner Key`, `Partner Mac Address` | the LAG in use and who is at the other end |
| per member: `Slave Interface`, `MII Status`, `Speed`, `Duplex`, `Link Failure Count` | the cable itself |
| per member: `Aggregator ID` | which aggregator it joined: must equal the active one to carry traffic |
| per member: `Actor Churn State` | `none` is good; `churned` means it couldn't agree with a partner for 60 s |
| per member: `details actor lacp pdu` / `details partner lacp pdu` | the System ID, key, port priority, port number and `port state` byte each side sent |

Two Linux details explain what you see. The bond builds its **operational key** from each member's
speed and duplex, so a 1 Gb/s cable and a 10 Gb/s cable can never join the same aggregator. And
with `ad_select stable`, the bond keeps the aggregator it chose until every member of it fails,
<!-- only: srl -->
which is why, in this lab, `sw2` stayed on eth1's aggregator even though that cable led to a shut
port.
<!-- /only -->
<!-- only: frr -->
which is why, in this lab, `sw2` stayed on eth1's aggregator even though that cable led to a port
outside sw1's bridge.
<!-- /only -->

`port state 63` in a details block is `0x3f`: the healthy fast active member from the Concepts
figure. `port state 71` (`0x47`: Activity, Timeout, Aggregation, Defaulted) is a member that has
never heard a partner.

</details>

<!-- only: srl -->
**Predict.** `sw1` doesn't speak LACP yet, and its end of one cable is shut. What does `sw2` show
<!-- /only -->
<!-- only: frr -->
**Predict.** `sw1` doesn't speak LACP yet, and its end of one cable isn't in its bridge. What does `sw2` show
<!-- /only -->
as its partner? Does **pc2 pings pc1** still work?

`Partner Mac Address: 00:00:00:00:00:00` and `Number of ports: 1`: `sw2` has heard nobody, so it
picks one cable and uses it on its own.

Look at which one: the active `Aggregator ID` is eth1's, and
<!-- only: srl -->
eth1 leads to sw1's shut ethernet-1/2. The ping fails.
<!-- /only -->
<!-- only: frr -->
eth1 leads to sw1's eth2, which isn't in sw1's bridge, so whatever arrives there goes nowhere. The ping fails.
<!-- /only -->

Without a partner, `sw2` can't tell a cable
that works from one that goes nowhere: in this lab the link stays up at both ends either way. That's exactly
the check LACP adds.

<!-- only: srl -->
Step through what sw2 did on its own, with one cable that works and one that leads to a shut port.
<!-- /only -->
<!-- only: frr -->
Step through what sw2 did on its own, with one cable that works and one that leads to a port outside sw1's bridge.
<!-- /only -->

<!-- only: srl -->
```show
title: A bond with no partner picks a cable blind
text: Simulated. sw2 now runs LACP on eth1 and eth2; sw1 doesn't speak LACP yet, and its e1-2 is down.
start:
  ports:
    sw1:e1-2: {text: down, tone: muted}
tables:
  "sw2: bond0 members":
    columns: [member, partner MAC, aggregator]
    rows:
      - [eth1, "00:00:00:00:00:00", "1"]
      - [eth2, "00:00:00:00:00:00", "2"]
simulate:
  - caption: sw2 sends LACP messages on both members, once a second in fast mode. sw1 isn't running LACP, so nothing answers on either cable.
    send:
      - {from: sw2, to: sw1, label: "LACP from sw2", color: "#1c7ed6"}
    tables: {"sw2: bond0 members": {set: [[eth1, "00:00:00:00:00:00", "1 (active)"]]}}
  - caption: With no partner heard, every member stays in its own aggregator, and the Linux bond picks one to use on its own. It picks eth1's, and eth1 leads to sw1's e1-2, which is down. Both ends still show link up in this lab, so sw2 can't tell.
    ports: {sw2:eth1: {text: "active · no partner", tone: warn}}
  - caption: pc2's ping leaves sw2 on eth1 and is lost at sw1's shut port. The good cable, eth2, sits unused.
    send: [{path: [pc2, sw2, sw1], label: "ping", color: "#c92a2a", drop: "e1-2 is down"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: A bond with no partner picks a cable blind
text: Simulated. sw2 now runs LACP on eth1 and eth2; sw1 doesn't speak LACP yet, and its eth2 is up but not in its bridge.
start:
  ports:
    sw1:eth2: {text: not bridged, tone: muted}
tables:
  "sw2: bond0 members":
    columns: [member, partner MAC, aggregator]
    rows:
      - [eth1, "00:00:00:00:00:00", "1"]
      - [eth2, "00:00:00:00:00:00", "2"]
simulate:
  - caption: sw2 sends LACP messages on both members, once a second in fast mode. sw1 isn't running LACP, so nothing answers on either cable.
    send:
      - {from: sw2, to: sw1, label: "LACP from sw2", color: "#1c7ed6"}
    tables: {"sw2: bond0 members": {set: [[eth1, "00:00:00:00:00:00", "1 (active)"]]}}
  - caption: With no partner heard, every member stays in its own aggregator, and the Linux bond picks one to use on its own. It picks eth1's, and eth1 leads to sw1's eth2, which isn't in sw1's bridge. Both ends still show link up in this lab, so sw2 can't tell.
    ports: {sw2:eth1: {text: "active · no partner", tone: warn}}
  - caption: pc2's ping leaves sw2 on eth1 and is lost at sw1's eth2, which isn't bridged. The good cable, eth2, sits unused.
    send: [{path: [pc2, sw2, sw1], label: "ping", color: "#c92a2a", drop: "eth2 is not bridged"}]
```
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `sw1`, take ethernet-1/1 out of the mac-vrf, make both cables members of `lag1` with
LACP, and put `lag1` in the mac-vrf:
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `sw1`, build the same bond: both cables into `bond0` with LACP, and `bond0` into
the bridge in place of eth1. Bring eth2 up as you go:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```bash on:sw1
ip link add bond0 type bond mode 802.3ad lacp_rate fast miimon 100
for i in eth1 eth2; do ip link set $i nomaster; ip link set $i down; ip link set $i master bond0; done
ip link set bond0 master br0
ip link set bond0 up
ip link set eth1 up
ip link set eth2 up
cat /proc/net/bonding/bond0
```

Then label the cable you just brought into service, in FRR's configuration:

```on:sw1
configure terminal
interface eth2
 description sw2 eth2
end
```
<!-- /only -->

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
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-lacp-interfaces-ex-series.html
```

### What happened

<!-- only: srl -->
Both members show `IN_SYNC` on `sw1`, with sw2's system ID as `Partner Id`. On `sw2`, run
<!-- /only -->
<!-- only: frr -->
On `sw1`, both members show sw2's MAC address as `Partner Mac Address`, and `Number of ports: 2`.
On `sw2`, run
<!-- /only -->
**sw2: the bond and its partner**: `Number of ports: 2`, and each member's partner is `sw1`'s
system MAC address. The two sides compared notes on every cable. They found the same partner and
the same key at the other end. Only then did they set *collecting* and *distributing*: receive and
send user frames.

<!-- only: srl -->
Each side has one port in its bridge now, `lag1.0` on `sw1` and `bond0` on `sw2`, so the second
cable adds capacity without adding a loop. If you had cabled ethernet-1/2 to a third switch, LACP
<!-- /only -->
<!-- only: frr -->
Each side has one port in its bridge now, `bond0` on both switches, so the second cable adds
capacity without adding a loop. If you had cabled sw1's eth2 to a third switch, LACP
<!-- /only -->
would see a different partner there and keep that member out.

Step through what Task 2 started: one LACP exchange on each cable, then the LAG at work.

<!-- only: srl -->
```show
title: Both members join the LAG
text: Simulated. sw1's lag1 and sw2's bond0 both run LACP, active and fast, on both cables.
start:
  ports:
    sw1:e1-1: {text: detached, tone: warn}
    sw1:e1-2: {text: detached, tone: warn}
tables:
  "sw2: bond0 members":
    columns: [member, partner, state]
    rows:
      - [eth1, "none heard", "in use alone"]
      - [eth2, "none heard", "not in use"]
simulate:
  - caption: sw1 sends LACP messages on both of its members, each saying who sw1 is (system priority and MAC) and which LAG (key) the port belongs to.
    send:
      - {from: sw1, to: sw2, label: "LACP: sw1, key", color: "#1c7ed6"}
  - caption: sw2 now hears the same partner, sw1's system ID, on eth1 and on eth2, with the same key. Both cables lead to the same switch and the same LAG, so both may join one aggregator.
    send:
      - {from: sw2, to: sw1, label: "LACP: sw2, sees sw1", color: "#1c7ed6"}
    tables: {"sw2: bond0 members": {set: [[eth1, "sw1's MAC", in sync], [eth2, "sw1's MAC", in sync]]}}
  - caption: Each side marks both members in sync, then collecting and distributing; the state byte reaches 0x3f. Only now do user frames use the cables.
    ports:
      sw1:e1-1: {text: "in sync · 0x3f", tone: ok}
      sw1:e1-2: {text: "in sync · 0x3f", tone: ok}
    tables: {"sw2: bond0 members": {set: [[eth1, "sw1's MAC", "collecting + distributing"], [eth2, "sw1's MAC", "collecting + distributing"]]}}
  - caption: Each switch has a single bridge port toward the other, so spanning tree sees one link and no loop. pc2's ping crosses whichever member the hash picks.
    send: [{path: [pc2, sw2, sw1, pc1], label: "ping on the LAG", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Both members join the LAG
text: Simulated. sw1's bond0 and sw2's bond0 both run LACP, active and fast, on both cables.
start:
  ports:
    sw1:eth1: {text: detached, tone: warn}
    sw1:eth2: {text: detached, tone: warn}
tables:
  "sw2: bond0 members":
    columns: [member, partner, state]
    rows:
      - [eth1, "none heard", "in use alone"]
      - [eth2, "none heard", "not in use"]
simulate:
  - caption: sw1 sends LACP messages on both of its members, each saying who sw1 is (system priority and MAC) and which LAG (key) the port belongs to.
    send:
      - {from: sw1, to: sw2, label: "LACP: sw1, key", color: "#1c7ed6"}
  - caption: sw2 now hears the same partner, sw1's system ID, on eth1 and on eth2, with the same key. Both cables lead to the same switch and the same LAG, so both may join one aggregator.
    send:
      - {from: sw2, to: sw1, label: "LACP: sw2, sees sw1", color: "#1c7ed6"}
    tables: {"sw2: bond0 members": {set: [[eth1, "sw1's MAC", in sync], [eth2, "sw1's MAC", in sync]]}}
  - caption: Each side marks both members in sync, then collecting and distributing; the state byte reaches 0x3f. Only now do user frames use the cables.
    ports:
      sw1:eth1: {text: "in sync · 0x3f", tone: ok}
      sw1:eth2: {text: "in sync · 0x3f", tone: ok}
    tables: {"sw2: bond0 members": {set: [[eth1, "sw1's MAC", "collecting + distributing"], [eth2, "sw1's MAC", "collecting + distributing"]]}}
  - caption: Each switch has a single bridge port toward the other, so spanning tree sees one link and no loop. pc2's ping crosses whichever member the hash picks.
    send: [{path: [pc2, sw2, sw1, pc1], label: "ping on the LAG", color: "#e8590c"}]
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Before Task 2, why did sw2's bond send pc2's ping into a cable that led nowhere?"
choices:
  - text: "With no LACP partner heard, sw2 couldn't check either cable, so it used one on its own and happened to pick the one to sw1's shut port"
    correct: true
    why: "LACP's check is that the far end answers on that cable. With nobody answering, the link-up signal was all sw2 had, and both cables looked up."
  - text: "sw2 always uses the cable with the lowest port number"
    why: "Which aggregator becomes active depends on the bonding driver's selection, not simply the port number. The problem is that it had no partner information to choose by."
  - text: "LACP blocked the good cable"
    why: "LACP blocks nothing here; it had no partner to bundle with. A working partner is what lets it put good cables into use."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before Task 2, why did sw2's bond send pc2's ping into a cable that led nowhere?"
choices:
  - text: "With no LACP partner heard, sw2 couldn't check either cable, so it used one on its own and happened to pick the one to sw1's unbridged port"
    correct: true
    why: "LACP's check is that the far end answers on that cable. With nobody answering, the link-up signal was all sw2 had, and both cables looked up."
  - text: "sw2 always uses the cable with the lowest port number"
    why: "Which aggregator becomes active depends on the bonding driver's selection, not simply the port number. The problem is that it had no partner information to choose by."
  - text: "LACP blocked the good cable"
    why: "LACP blocks nothing here; it had no partner to bundle with. A working partner is what lets it put good cables into use."
```
<!-- /only -->

```quiz
question: "After Task 2, what had to be true on each cable before it could carry user frames?"
choices:
  - text: "Both ends heard each other's LACP messages and agreed they were the same pair of systems and the same LAG key"
    correct: true
    why: "Only then are the members in sync, collecting and distributing. A cable to a different switch would show a different partner and stay out."
  - text: "Both cables had to be the same length"
    why: "LACP checks speed and duplex, and the partner's identity; cable length doesn't matter."
  - text: "Spanning tree had to unblock it"
    why: "Spanning tree sees only the LAG, not its members. LACP decides which members carry traffic."
```

```quiz
question: "Someone recables sw1's second cable into a third switch, sw3. What does LACP on sw1 do with it?"
choices:
  - text: "Keeps it out of the LAG, because the partner on that cable is sw3, not sw2"
    correct: true
    why: "All members of one LAG must see the same partner system and key. A different partner means a different switch, so the member isn't used."
  - text: "Adds it, because it's configured as a member"
    why: "Configuration only says what you intended. LACP checks what's really there before it lets the cable carry frames."
  - text: "Takes the whole LAG down"
    why: "The member to sw2 still has the right partner and keeps working. Only the wrong one is left out."
```

## Summary

- Two plain cables between two switches make a loop, so spanning tree blocks one. A Link Aggregation Group (LAG) makes them one logical link, and both carry traffic.
- LACP checks every cable before user frames cross it. Each switch sends LACPDUs that name itself (Actor) and what it last heard from the far end (Partner).
- A member joins the LAG only when it sees the same Partner System ID and key as the other members, so a miscabled link stays out.
- At least one end must be Active. Fast mode sends one message a second and gives up on a silent partner after 3 seconds; slow mode takes 90.
- With no partner heard, the first bond picked a cable on its own, one that led nowhere, and the ping failed. A link that is up does not prove the far end is right.
- You then built the other end of the LAG. Both members came into sync, collecting and distributing, with the same partner on each.
- Each switch now has a single bridge port toward the other, so the second cable adds capacity without a loop.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link Aggregation Group (LAG) | parallel cables between the same two switches merged into one logical bridge port | Concepts for this lab |
| Bond | Linux's name for a LAG | Concepts for this lab |
| LACPDU | the small message each switch sends on every member port | Concepts for this lab |
| Actor and Partner | what this switch says about itself, and what it last heard from the other end | Concepts for this lab |
| System ID | a 2-byte priority plus the switch's MAC address: who the switch is | Concepts for this lab |
| Operational Key | the number that says which LAG a port belongs to | Concepts for this lab |
| Active and Passive | an Active port sends LACPDUs; a Passive port only replies | Concepts for this lab |
| Aggregator | the logical interface inside the switch that collects the LAG's members | Concepts for this lab |
| Collecting and distributing | receiving and sending user frames on a member | What happened |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check switching-lacp-lldp-lag
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check switching-lacp-lldp-lag-frr
```
<!-- /only -->

## Security lens

- LACP trusts what it hears. A device on a member port that copies the partner's system ID and key
  can join the LAG and receive a share of the traffic.
<!-- only: srl -->
- Notice it: `show lag lag1 lacp-state` lists a `Partner Id` per member; every member should show
  the same one.
<!-- /only -->
<!-- only: frr -->
- Notice it: `cat /proc/net/bonding/bond0` lists a `Partner Mac Address` per member; every member
  should show the same one.
<!-- /only -->
- Stop it: LAG member ports belong in locked rooms.

## Further consideration

1. A LAG with static bundling and no LACP also works, until a cable is moved to the wrong switch.
   What happens then, and why does LACP catch it?
2. Two cables to *two different* switches can't form a LAG without help. What problem does
   multi-chassis LAG, or multihoming in an Ethernet virtual private network (VPN), solve, and what new risk does it add?

## Reference

- [IEEE 802.1AX-2020](https://standards.ieee.org/ieee/802.1AX/6768/): Link Aggregation, superseding 802.1AX-2014
- [IEEE 802.3ad task force page](https://www.ieee802.org/3/ad/): 802.3ad approved March 2000 as IEEE 802.3ad-2000 (Introduction)
- [Linux include/net/bond_3ad.h and drivers/net/bonding/bond_3ad.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/drivers/net/bonding/bond_3ad.c): LACPDU layout (subtype 0x01, actor and partner blocks), multicast address 01:80:c2:00:00:02, 30 s slow and 1 s fast periodic times, 60 s churn detection, port key from speed and duplex
- [Cisco: Troubleshoot EtherChannels on Catalyst 9000](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html): LACP flags (activity, timeout 3 x 30 s or 3 x 1 s) and system priority 32768
<!-- only: srl -->
- [Nokia SR Linux: LAG](https://documentation.nokia.com/srlinux/25-10/books/interfaces/lag.html):
  `aggregate-id`, `lag-type lacp`, `show lag … lacp-state`
<!-- /only -->
<!-- only: frr -->
- [FRR: interface description](https://docs.frrouting.org/en/latest/zebra.html#interface-commands):
  labeling ports in FRR's configuration
<!-- /only -->
- [Linux kernel: bonding driver](https://docs.kernel.org/networking/bonding.html): `mode 802.3ad`,
  `lacp_rate` (asks the partner's rate), `miimon`, `ad_select stable`, `ad_actor_sys_prio` default
  65535, `ad_actor_system` defaults to the bond's MAC, `/proc/net/bonding/bond0` (Task notes; Going
  deeper: /proc/net/bonding)
- [Linux kernel `drivers/net/bonding/bond_3ad.c`](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c): operational key from speed and duplex, 60 s churn detection, port state bits (Going deeper: /proc/net/bonding)
- [Cisco: Troubleshoot EtherChannels on Catalyst 9000 Switches](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html): LACP system priority 32768 in Cisco output (System ID)
- [Linux bonding documentation](https://docs.kernel.org/networking/bonding.html): origin in Donald Becker's beowulf patches for kernel 2.0; mode 802.3ad and its prerequisites (Concepts and Introduction)
