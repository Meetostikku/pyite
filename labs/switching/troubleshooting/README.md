# Switching troubleshooting

## Introduction

**What this lab is.** Every earlier lab in the module taught one mechanism and told you where to
look. Real networks don't: a user reports a symptom, and you work back from it to the cause.
Troubleshooting a switched network is mostly about knowing where a frame should appear next, and
checking whether it actually got there. This lab gives you a small office network, a few tickets
from its users, and the commands you already know.

**Where it came from.** The switching primer, `switching-primer`, tells the module's story, and each
series' first lesson tells its own topic's. This lab adds no new protocol, so it has no story of its
own; the method is in the Part How to work a ticket.

**Where this lab fits.** This is the module's last lab, after the Layer 2 security series
(`switching-l2-security-port-security` to `switching-l2-security-arp-inspection`), and draws on
the labs listed under Before you start.

## Before you start

Every fault here is one you've met in this module. You should be able to configure and read:

- **access ports and trunks** (`switching-vlans-access`, `switching-vlans-trunks`): which
  virtual LANs (VLANs) a port carries, tagged or untagged, and what a switch has learned;
<!-- only: srl -->
- **Integrated Routing and Bridging (IRB)** (`switching-inter-vlan-routing-irb`): a gateway address
<!-- /only -->
<!-- only: frr -->
- **Integrated Routing and Bridging (IRB)** (`switching-inter-vlan-routing-irb-frr`): a gateway address
<!-- /only -->
  for each VLAN inside the switch;
<!-- only: srl -->
- **Link Aggregation Control Protocol (LACP)** (`switching-lacp-lldp-lag`): two cables that work as
<!-- /only -->
<!-- only: frr -->
- **Link Aggregation Control Protocol (LACP)** (`switching-lacp-lldp-lag-frr`): two cables that work as
<!-- /only -->
  one link.

## Scenario

You look after the switches in a small office. `sw1`, in the comms room, is the core switch. It is
also the gateway for both Virtual LANs (VLANs), the office's two separate local area networks
(LANs). `sw2` is the switch on floor 2. Two cables join them, bundled into one link with LACP. Four
tickets are waiting:

1. **Ticket 1, `pc1` (Sales, floor 2):** "I can't reach anything. Not the shared Sales PC, not the
   internet."
2. **Ticket 2, `pc2` (Engineering, floor 2):** "Nothing works for me either."
3. **Ticket 3, the network monitor:** "The floor 2 uplink is two cables. One of them has carried no
   traffic since yesterday's change."
4. **Ticket 4, `pc3` (Sales, comms room):** "I can't reach anything outside Sales."

You may not see a ticket clearly until another one is fixed. That's normal: one fault often hides
another.

| Node | Role | Address | Switch port |
|---|---|---|---|
| `pc1` | Sales PC | `192.168.10.11/24`, gateway `.1` | `sw2` eth3 |
| `pc2` | Engineering PC | `192.168.20.12/24`, gateway `.1` | `sw2` eth4 |
<!-- only: srl -->
| `pc3` | Sales PC | `192.168.10.13/24`, gateway `.1` | `sw1` ethernet-1/3 |
| `sw1` | core switch, SR Linux; a gateway for each VLAN (IRB) | `192.168.10.1`, `192.168.20.1` | — |
<!-- /only -->
<!-- only: frr -->
| `pc3` | Sales PC | `192.168.10.13/24`, gateway `.1` | `sw1` eth3 |
| `sw1` | core switch, a Linux bridge on an FRR node; a gateway for each VLAN (IRB) | `192.168.10.1`, `192.168.20.1` | eth1, eth2 to `sw2` (`bond0`) |
<!-- /only -->
| `sw2` | floor 2 switch, a Linux bridge | — | eth1, eth2 to `sw1` (`bond0`) |

The office design: Sales is VLAN 10 (`192.168.10.0/24`), Engineering is VLAN 20
(`192.168.20.0/24`). The link between the switches is a trunk that carries both VLANs, tagged.

## Concepts for this lab

Troubleshooting a switched network is mostly about knowing where a frame should appear next, and
checking whether it actually got there. Four mechanisms sit along the path between a user's PC and
another subnet, and each leaves concrete state in the switches' tables:

- Address Resolution Protocol (ARP);
- Institute of Electrical and Electronics Engineers (IEEE) 802.1Q VLANs;
- LACP;
- IRB.

### From a host's ping to the switch's table

Before a host sends an IPv4 packet, it compares the destination address against its own IPv4
address and subnet mask. If the destination is in the same subnet, the host resolves the
destination's Media Access Control (MAC) address directly. If the destination is in another subnet,
the host resolves its default gateway's MAC address instead
([IETF host requirements, section 3.3.1.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1.1)).

To resolve an IPv4 address on Ethernet, the host broadcasts an ARP Request (Request for Comments
(RFC) 826) to `ff:ff:ff:ff:ff:ff` asking who owns that IPv4 address. While waiting for a reply, the
Linux neighbor table (`ip neigh`) records the target as `INCOMPLETE` (not yet resolved), and as `FAILED` once the
maximum number of probes is exceeded ([ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html)). If ARP never completes, the host has no
MAC address to send its Internet Control Message Protocol
(ICMP) Echo Request to.

So an `INCOMPLETE` entry means no ARP reply arrived: the request or the reply was lost
on the Layer 2 path, or nobody owns that address.

As soon as the host's first Ethernet frame enters a switch port, the switch records the frame's
source MAC address, incoming port, and VLAN in its Forwarding Database (FDB). With
Independent VLAN Learning (IVL, IEEE 802.1Q), each VLAN has its own filtering database, so the same MAC address is tracked separately per
VLAN ([802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf)).

Check the FDB on each switch along the path: it tells you the exact hop where frames arrived,
and the exact hop where they disappeared.

<!-- only: srl -->
```mermaid
flowchart TD
  H["Host sends ARP Request<br/>(target IP or default gateway)"] --> A["sw2 access port (eth3 / eth4)<br/>assigns PVID, learns src MAC"]
  A --> T["sw2 → sw1 trunk (bond0 / lag1)<br/>pushes 802.1Q tag, hashes across LACP members"]
  T --> F["sw1 mac-vrf (vlan10 / vlan20)<br/>learns src MAC on lag1 subinterface"]
  F --> D{"Same VLAN or<br/>other subnet?"}
  D -- "Same VLAN" --> L2["Strip tag, deliver out<br/>local access port (e.g. pc3)"]
  D -- "Other subnet" --> IRB["IRB gateway (irb0.10 / irb0.20)<br/>answers ARP, routes between VLANs"]
```

<!-- /only -->
### Access ports and 802.1Q trunks

An access port connects an end host that sends and receives plain, untagged Ethernet frames. On
ingress, the switch classifies every untagged frame into the port's Port VLAN Identifier (PVID).
On egress, the switch strips the tag before sending the frame back to the host
([802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf)). On a Linux bridge
(`bridge vlan show`), an access port appears with `PVID Egress Untagged` beside its single VLAN
Identifier (VID).

A trunk connects two switches (or a switch and a router) and carries multiple VLANs over one link.
It does that by inserting a 4-byte IEEE 802.1Q tag after the source MAC address ([Wireshark](https://wiki.wireshark.org/VLAN)). The tag holds:

- the 2-byte Tag Protocol Identifier (TPID, `0x8100`);
- a 2-byte Tag Control Information (TCI) field, which contains the 12-bit VID (`1`–`4094`).

On a Linux bridge, a port that is not a member of a frame's VLAN drops the frame on ingress
([br_vlan.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_vlan.c)), and a VLAN left off a port's list is not sent out of it.
A frame is silently dropped if one switch sends it tagged for a VLAN that the far end does not allow. The same happens
if a switch omits a VLAN from its own egress list. Either way, the far switch never learns the
sender's MAC in that VLAN.

For a deeper walkthrough of MAC learning, 802.1Q tagging, and inter-VLAN routing, see
`switching-reading-ethernet-vlans`.

### Link aggregation and LACP

A Link Aggregation Group (LAG, IEEE 802.1AX) bundles two or more parallel cables into one logical
<!-- only: srl -->
interface (`bond0` on Linux, `lag1` on SR Linux). The bridge sees the whole LAG as
<!-- /only -->
<!-- only: frr -->
interface (`bond0` on both switches here; `lag1` on SR Linux, `Port-channel1` on Cisco, per [Cisco](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html)). The bridge sees the whole LAG as
<!-- /only -->
a single port, while the Linux bonding driver chooses a member link for each frame with a transmit hash policy
([bonding documentation](https://www.kernel.org/doc/html/latest/networking/bonding.html)).

LACP checks, continuously, that every cable in the LAG reaches the same peer and has matching
settings. Each member sends Link Aggregation Control Protocol Data Units (LACPDUs) to the
link-local multicast address `01:80:c2:00:00:02` ([bond_3ad.c](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c)):

- every 1 second in `fast` mode (3-second timeout);
- every 30 seconds in `slow` mode (90-second timeout)
  ([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html)).

Each LACPDU carries the sender's (Actor) and last-heard far end's (Partner) System ID (priority + MAC), Operational
Key, Port ID, and State flags (`Activity`, `Timeout`, `Aggregation`, `Synchronization`,
`Collecting`, `Distributing`), as the Linux driver's LACPDU structure and state bits show
([bond_3ad.h](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h), [if_bonding.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h)).

A physical link can be administratively enabled and show carrier (link up) while still carrying no
LAG traffic. Only when both ends exchange LACPDUs, match System ID and Key, and set
<!-- only: srl -->
`Synchronization` (`IN_SYNC`), `Collecting`, and `Distributing` does the member join the active
aggregator.
<!-- /only -->
<!-- only: frr -->
`Synchronization`, `Collecting`, and `Distributing` does the member join the active aggregator.
<!-- /only -->

In Linux (`/proc/net/bonding/bond0`), every active member shares the same `Aggregator
ID` and shows the peer's MAC under `Partner Mac Address`; an unpaired member falls into its own
aggregator or shows `00:00:00:00:00:00`, because the driver treats an all-zero partner MAC as no partner
([bond_3ad.c](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c)). For the full LACP state machine and hashing rules, see
`switching-reading-lacp-lldp`.

### IRB gateways

Hosts in different VLANs live in separate broadcast domains and cannot exchange Ethernet frames
<!-- only: srl -->
directly. In this lab, an IRB interface on a multilayer switch (`irb0.<vlan>`
on SR Linux) bridges that gap internally: it attaches one logical port to the VLAN's Layer 2 bridge
table (`mac-vrf`) and a routed IPv4 interface to the switch's Layer 3 routing table (`default`
network-instance).
<!-- /only -->
<!-- only: frr -->
directly. In this lab, an IRB interface on a multilayer switch bridges that gap
internally. On `sw1` it is a VLAN interface on the bridge (`vlan10`, a `type vlan id 10` link on
`br0`): one side sits in the VLAN's bridge table, the other holds a routed IPv4 address in the
Linux routing table.
<!-- /only -->

<!-- only: srl -->
When a host sends an ARP Request for its default gateway, the frame enters the VLAN's `mac-vrf` and
reaches the IRB subinterface. The IRB only answers ARP for its own configured IPv4 address ([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)).
<!-- /only -->
<!-- only: frr -->
FRR holds those addresses in its configuration and installs them on the
interfaces. SR Linux calls the same thing `irb0.10`; Cisco calls it a Switch Virtual Interface (SVI), the `interface Vlan10` kind
([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan.html)).

When a host sends an ARP Request for its default gateway, the frame enters the VLAN on `br0` and
reaches the VLAN interface. The IRB only answers ARP for its own configured IPv4 address ([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)).
<!-- /only -->

If the
IRB's address or prefix does not match the hosts' configured gateway, the IRB ignores the ARP
Request completely — even though Layer 2 switching inside the VLAN is working fine.

## How to work a ticket

Start at the user's PC and follow the frame, one switch port at a time. Each question rules
something out:

```mermaid
flowchart TD
  A["Does the PC get an ARP answer<br/>from its gateway?"] -->|yes| A1["Look beyond the gateway"]
  A -->|no| B["Which VLAN does the PC's<br/>access port put it in?"]
  B -->|wrong| B1["access port"]
  B -->|right| C["Does the next link<br/>carry that VLAN, on both ends?"]
  C -->|no| C1["trunk"]
  C -->|yes| D["Does the gateway's address<br/>match the PC's subnet?"]
  D -->|no| D1["gateway (IRB)"]
```

| Question | Where | Command |
|---|---|---|
| Did the gateway answer ARP? | the PC | `ip neigh` |
| Which VLAN is each port in? | `sw2` | `bridge vlan show` |
| Which MAC addresses arrived, on which port and VLAN? | `sw2` | `bridge fdb show br br0` |
<!-- only: srl -->
| | `sw1` | `show network-instance vlan10 bridge-table mac-table all` |
| Which cables are in the LAG? | `sw2` | `cat /proc/net/bonding/bond0` |
| | `sw1` | `show lag lag1 lacp-state` |
| What is the gateway's address, and whom has it heard? | `sw1` | `show interface irb0`, `show arpnd arp-entries interface irb0` |
<!-- /only -->
<!-- only: frr -->
| | `sw1` | `bridge fdb show br br0 dynamic` |
| Which cables are in the LAG? | `sw2`, `sw1` | `cat /proc/net/bonding/bond0` |
| What is the gateway's address, and whom has it heard? | `sw1` | `ip -br addr show type vlan`, `ip neigh show dev vlan10` |
| What does FRR hold for an interface? | `sw1` (vtysh) | `show interface vlan10`, `show running-config` |
<!-- /only -->

### What healthy output looks like

You can only spot a bad answer if you know a good one. Here is a healthy switch on another floor,
with VLAN 30 for its PCs on eth3 and eth4, and a two-cable bond to the core:

```text
$ bridge vlan show
port              vlan-id
eth3              30 PVID Egress Untagged   ← access port: frames from this PC go into VLAN 30
eth4              30 PVID Egress Untagged
bond0             1 PVID Egress Untagged
                  30                        ← trunk: VLAN 30 crosses the uplink, tagged
                  40

$ bridge fdb show br br0 | grep -v permanent
02:00:00:00:30:21 dev eth3 vlan 30 master br0   ← a PC, learned on its own port
02:00:00:00:30:01 dev bond0 vlan 30 master br0  ← the gateway, learned across the uplink

$ grep -E "Slave Interface|Aggregator ID|Number of ports" /proc/net/bonding/bond0
	Aggregator ID: 1
	Number of ports: 2              ← both cables are in the active LAG
Slave Interface: eth1
Aggregator ID: 1
Slave Interface: eth2
Aggregator ID: 1                    ← same LAG as eth1
```

And the signs of trouble:

| You see | It means |
|---|---|
| `ip neigh` shows `INCOMPLETE` for the gateway | the PC's ARP question got no answer |
| two different MAC addresses answer an ARP request for one address | two hosts are using the same address, and each gets some of its traffic |
| a gateway address outside the PCs' subnet | the PCs ARP for an address nobody has |
| a PC's MAC address in one switch's table but not the next | the frame stopped between those two switches |
| an interface or bond shown as `DOWN` | nothing crosses that link, in any VLAN |
| a VLAN on one end of a trunk and not the other | frames for that VLAN are dropped where the list stops |
| a bridge port in the `blocking` state | spanning tree is keeping that link out of use, to stop a loop ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)) |
| a bond member with its own Aggregator ID, or a partner MAC of `00:00:00:00:00:00` | that cable is up, but not in the LAG |
| a PC's port in a VLAN other than the one its subnet belongs to | the PC is plugged into the wrong LAN, whatever its address says |

Change one thing at a time, then test again from the user's PC. Fix the cause, not the symptom:
moving a PC's address to suit a broken switch isn't a fix.

<details class="deeper"><summary>Going deeper: proving where a frame stops</summary>

A Layer 2 fault can be silent: a switch can drop frames without an error, and a link can be up and
still carry nothing. A few habits help find these faults.

- **Use learned MACs as breadcrumbs.** A switch only learns a source MAC from a frame that actually
  arrived, in the VLAN it was classified into. If a PC's MAC is in a switch's table in the expected
  VLAN, its frames reached that switch; if not, they stopped somewhere before it. Check each switch
  in turn and the gap between "learned" and "not learned" is where to look.
- **Check both directions.** An ARP request can arrive while the reply never makes it back. Look
  for the requester's MAC at the far end *and* the replier's MAC at the near end.
- **Capture at both ends of one link.** A frame seen leaving one end and not arriving at the other
  points at the link or the far port's settings; a frame never seen leaving points at the near
  switch.
- **Compare with a known-good neighbor.** A working PC in the same VLAN, or a working member of the
  same LAG, gives you a healthy example to compare field by field.
- **Change one thing, then re-test everything.** Faults hide each other. After each fix, run every
  ticket's test again: a ticket that seemed solved can reappear, and one that seemed unrelated can
  now show its real cause.

Write down what you checked and what you saw at each step. A ticket closed with "this is what was
wrong, this is the output that proved it" is one the next engineer can trust.

</details>

## Part 1 — Ticket 1: `pc1`

`pc1` (`192.168.10.11/24`) and `pc3` (`192.168.10.13/24`) are in the same subnet, so `pc1` sends
its ARP Request directly for `192.168.10.13` without involving a router. That makes this a pure
Layer 2 test across `sw2`, the uplink trunk, and `sw1`.

<!-- only: srl -->
```mermaid
flowchart LR
  P["pc1"] -->|eth3| S2["sw2"] -->|bond0 / lag1| S1["sw1"] -->|ethernet-1/3| P3["pc3"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  P["pc1"] -->|eth3| S2["sw2"] -->|bond0 / bond0| S1["sw1"] -->|eth3| P3["pc3"]
```
<!-- /only -->

Start on `pc1` to confirm the failure and check its ARP cache, then inspect `sw2`'s VLAN
assignments and learned MAC addresses. In `bridge fdb show`, each dynamic line lists the learned
MAC address, the port (`dev`), and the VLAN (`vlan <id>`) where the switch classified the frame.

```bash on:pc1
ping -c 2 -W 1 192.168.10.13
ip neigh
```

```bash on:sw2
bridge vlan show
bridge fdb show br br0 | grep -v permanent
```

<!-- only: srl -->
```show
title: A same-VLAN ARP across two switches, and the MACs it leaves behind
text: Step through a healthy ARP from pc1 to pc3, and the MAC table entry each switch learns on the way. Then look for those entries in the lab.
simplifies: The flood copies to other ports, and the 802.1Q tag's priority bits, are left out.
tables:
  "MAC breadcrumbs":
    columns: [where, MAC learned, on port, in VLAN]
    rows: []
simulate:
  - caption: "pc1 and pc3 share 192.168.10.0/24, so pc1 broadcasts an ARP (Address Resolution Protocol) request for 192.168.10.13 itself. The frame leaves pc1 untagged: a PC doesn't know about VLANs."
    send:
      - path: [pc1, sw2]
        label: "ARP who-has .10.13"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Source MAC: 02:00:00:00:00:11, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.11, Target IP: 192.168.10.13, 802.1Q tag: none}
        tag: [Target IP, 802.1Q tag]
  - caption: "sw2 puts every untagged frame from eth3 into that port's PVID (Port VLAN Identifier) and learns pc1's MAC there. From now on the frame belongs to that VLAN and only that one."
    tables: {"MAC breadcrumbs": {set: [[sw2, 02:00:00:00:00:11, eth3, "eth3's PVID"]]}}
  - caption: "sw2 floods the broadcast within that VLAN, which includes the trunk: it sends it out of bond0 with an 802.1Q tag carrying the VLAN ID (VID). sw1 takes it in on lag1 and learns pc1's MAC in the matching mac-vrf."
    send:
      - path: [sw2, sw1]
        label: "ARP · 802.1Q tagged"
        color: "#1c7ed6"
        pdu: {proto: ARP request (802.1Q), Source MAC: 02:00:00:00:00:11, Destination MAC: ff:ff:ff:ff:ff:ff, VID: "eth3's PVID", Target IP: 192.168.10.13}
        new: [VID]
        tag: [VID]
    tables: {"MAC breadcrumbs": {set: [[sw1, 02:00:00:00:00:11, "lag1.<VID>", "the same VID"]]}}
  - caption: "pc3 is on ethernet-1/3.0, in mac-vrf vlan10. sw1 delivers the broadcast there, untagged, only if the frame came in as VLAN 10: a frame in any other VLAN never reaches vlan10's ports."
    send: [{path: [sw1, pc3], label: "ARP who-has .10.13", color: "#1c7ed6"}]
  - caption: "pc3 answers with a unicast ARP reply. sw1 learns pc3's MAC on ethernet-1/3.0, and the reply retraces the path, tagged 10 on the trunk, so sw2 learns pc3 on bond0."
    send:
      - path: [pc3, sw1, sw2, pc1]
        label: "ARP is-at"
        color: "#2b8a3e"
        pdu: {proto: ARP reply, Source MAC: 02:00:00:00:00:13, Destination MAC: 02:00:00:00:00:11, Sender IP: 192.168.10.13, Target IP: 192.168.10.11}
        tag: [Sender IP]
    tables: {"MAC breadcrumbs": {set: [["sw1 (reply)", 02:00:00:00:00:13, ethernet-1/3.0, "10"], ["sw2 (reply)", 02:00:00:00:00:13, bond0, "10"]]}}
  - caption: "Reading it: on a healthy path every row is there, and every VLAN column reads the same. Check each switch in turn; the first one where an entry is missing, or sits in an unexpected VLAN, is where to look."
```
<!-- /only -->
<!-- only: frr -->
```show
title: A same-VLAN ARP across two switches, and the MACs it leaves behind
text: Step through a healthy ARP from pc1 to pc3, and the MAC table entry each switch learns on the way. Then look for those entries in the lab.
simplifies: The flood copies to other ports, and the 802.1Q tag's priority bits, are left out.
tables:
  "MAC breadcrumbs":
    columns: [where, MAC learned, on port, in VLAN]
    rows: []
simulate:
  - caption: "pc1 and pc3 share 192.168.10.0/24, so pc1 broadcasts an ARP (Address Resolution Protocol) request for 192.168.10.13 itself. The frame leaves pc1 untagged: a PC doesn't know about VLANs."
    send:
      - path: [pc1, sw2]
        label: "ARP who-has .10.13"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Source MAC: 02:00:00:00:00:11, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.11, Target IP: 192.168.10.13, 802.1Q tag: none}
        tag: [Target IP, 802.1Q tag]
  - caption: "sw2 puts every untagged frame from eth3 into that port's PVID (Port VLAN Identifier) and learns pc1's MAC there. From now on the frame belongs to that VLAN and only that one."
    tables: {"MAC breadcrumbs": {set: [[sw2, 02:00:00:00:00:11, eth3, "eth3's PVID"]]}}
  - caption: "sw2 floods the broadcast within that VLAN, which includes the trunk: it sends it out of bond0 with an 802.1Q tag carrying the VLAN ID (VID). sw1's bridge takes it in on its own bond0 and learns pc1's MAC there, in that VID."
    send:
      - path: [sw2, sw1]
        label: "ARP · 802.1Q tagged"
        color: "#1c7ed6"
        pdu: {proto: ARP request (802.1Q), Source MAC: 02:00:00:00:00:11, Destination MAC: ff:ff:ff:ff:ff:ff, VID: "eth3's PVID", Target IP: 192.168.10.13}
        new: [VID]
        tag: [VID]
    tables: {"MAC breadcrumbs": {set: [[sw1, 02:00:00:00:00:11, bond0, "the same VID"]]}}
  - caption: "pc3 is on sw1's eth3, an access port in VLAN 10. sw1 delivers the broadcast there, untagged, only if the frame came in as VLAN 10: a frame in any other VLAN never reaches VLAN 10's ports."
    send: [{path: [sw1, pc3], label: "ARP who-has .10.13", color: "#1c7ed6"}]
  - caption: "pc3 answers with a unicast ARP reply. sw1 learns pc3's MAC on eth3, and the reply retraces the path, tagged 10 on the trunk, so sw2 learns pc3 on bond0."
    send:
      - path: [pc3, sw1, sw2, pc1]
        label: "ARP is-at"
        color: "#2b8a3e"
        pdu: {proto: ARP reply, Source MAC: 02:00:00:00:00:13, Destination MAC: 02:00:00:00:00:11, Sender IP: 192.168.10.13, Target IP: 192.168.10.11}
        tag: [Sender IP]
    tables: {"MAC breadcrumbs": {set: [["sw1 (reply)", 02:00:00:00:00:13, eth3, "10"], ["sw2 (reply)", 02:00:00:00:00:13, bond0, "10"]]}}
  - caption: "Reading it: on a healthy path every row is there, and every VLAN column reads the same. Check each switch in turn; the first one where an entry is missing, or sits in an unexpected VLAN, is where to look."
```
<!-- /only -->

**Predict:** `sw2` has learned `pc1`'s MAC address (`02:00:00:00:00:11`). In which VLAN? Is that the
VLAN `pc3` is in?

**Task 1.** Make `pc1` reach `pc3`.

Once fixed, verify that `pc1` resolves `192.168.10.13` to `REACHABLE` in `ip neigh`, receives
ICMP Echo Replies, and appears in the expected VLAN in `sw2`'s
FDB.

## Part 2 — Ticket 2: `pc2`

`pc2` (`192.168.20.12/24`) sits in Engineering (VLAN 20) on `sw2`, while its default gateway
<!-- only: srl -->
(`192.168.20.1`) lives on `sw1`'s `irb0.20`. For `pc2`'s ARP Request to reach `sw1`, the frame
<!-- /only -->
<!-- only: frr -->
(`192.168.20.1`) lives on `sw1`'s `vlan20`. For `pc2`'s ARP Request to reach `sw1`, the frame
<!-- /only -->
has to cross `sw2`, the uplink and `sw1`, and arrive at each one in the right VLAN.

<!-- only: srl -->
```mermaid
flowchart LR
  P["pc2"] -->|eth4| S2["sw2"] -->|"bond0 → lag1.20"| G["sw1 irb0.20<br/>192.168.20.1"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  P["pc2"] -->|eth4| S2["sw2"] -->|"bond0, VLAN 20"| G["sw1 vlan20<br/>192.168.20.1"]
```
<!-- /only -->

Follow the frame hop by hop: check ARP on `pc2`, what `sw2` knows about its ports and VLANs, and
whether `sw1` has ever learned `pc2`'s MAC address (`02:00:00:00:00:12`). The last place that
saw the frame tells you where to look next.

```bash on:pc2
ping -c 2 -W 1 192.168.20.1
ip neigh
```

```bash on:sw2
bridge vlan show
```

<!-- only: srl -->
```on:sw1
info network-instance vlan20
show network-instance vlan20 bridge-table mac-table all
```
<!-- /only -->
<!-- only: frr -->
```bash on:sw1
bridge vlan show
bridge fdb show br br0 dynamic
```
<!-- /only -->

<!-- only: srl -->
```show
title: "Crossing the trunk: each end checks its own VLAN list"
text: Step through a healthy ARP from pc2 to its gateway, and the checks a frame passes at each end of the uplink.
simplifies: The bond's hashing over the two cables, and the copies flooded to other ports, are left out.
tables:
  "VLAN 20, hop by hop":
    columns: [check, read it with, healthy sign]
    rows: []
simulate:
  - caption: "pc2's gateway, 192.168.20.1, is on sw1, so pc2 broadcasts an ARP request for it. sw2 puts the untagged frame into eth4's PVID, VLAN 20."
    send:
      - path: [pc2, sw2]
        label: "ARP who-has .20.1"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Source MAC: 02:00:00:00:00:12, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.20.12, Target IP: 192.168.20.1}
        tag: [Target IP]
    tables: {"VLAN 20, hop by hop": {set: [[sw2 access port, "bridge vlan show (eth4)", "20 PVID Egress Untagged"]]}}
  - caption: "Before the frame leaves sw2, the egress check: a port sends a VLAN's frames only if that VLAN is on the port's own list. On a trunk that list is bond0's."
    tables: {"VLAN 20, hop by hop": {set: [[sw2 trunk egress, "bridge vlan show (bond0)", "20 listed, tagged"]]}}
  - caption: "The frame crosses the uplink with an 802.1Q tag, VID 20. Then the ingress check on sw1: a tagged frame is taken in only by a subinterface for that VID, here lag1.20 in mac-vrf vlan20."
    send:
      - path: [sw2, sw1]
        label: "ARP · VID 20"
        color: "#1c7ed6"
        pdu: {proto: ARP request (802.1Q), Source MAC: 02:00:00:00:00:12, VID: 20, Target IP: 192.168.20.1}
        new: [VID]
        tag: [VID]
    tables: {"VLAN 20, hop by hop": {set: [[sw1 trunk ingress, "info network-instance vlan20", lag1.20 a member]]}}
  - caption: "sw1 learns pc2's MAC on lag1.20, and irb0.20, which holds 192.168.20.1, answers. The reply goes back the same way, tagged 20, and passes the same two checks in the other direction."
    send:
      - {path: [sw1, sw2, pc2], label: "ARP is-at (irb0.20)", color: "#2b8a3e"}
    tables: {"VLAN 20, hop by hop": {set: [[sw1 learned pc2, "show network-instance vlan20 bridge-table mac-table all", "02:00:00:00:00:12 via lag1.20"]]}}
  - caption: "Reading it: a trunk has two lists, one per end, and a VLAN crosses only if both have it. A frame that one switch learned and the next one never did stopped between them: read both ends."
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Crossing the trunk: each end checks its own VLAN list"
text: Step through a healthy ARP from pc2 to its gateway, and the checks a frame passes at each end of the uplink.
simplifies: The bond's hashing over the two cables, and the copies flooded to other ports, are left out.
tables:
  "VLAN 20, hop by hop":
    columns: [check, read it with, healthy sign]
    rows: []
simulate:
  - caption: "pc2's gateway, 192.168.20.1, is on sw1, so pc2 broadcasts an ARP request for it. sw2 puts the untagged frame into eth4's PVID, VLAN 20."
    send:
      - path: [pc2, sw2]
        label: "ARP who-has .20.1"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Source MAC: 02:00:00:00:00:12, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.20.12, Target IP: 192.168.20.1}
        tag: [Target IP]
    tables: {"VLAN 20, hop by hop": {set: [[sw2 access port, "sw2: bridge vlan show (eth4)", "20 PVID Egress Untagged"]]}}
  - caption: "Before the frame leaves sw2, the egress check: a port sends a VLAN's frames only if that VLAN is on the port's own list. On a trunk that list is bond0's."
    tables: {"VLAN 20, hop by hop": {set: [[sw2 trunk egress, "sw2: bridge vlan show (bond0)", "20 listed, tagged"]]}}
  - caption: "The frame crosses the uplink with an 802.1Q tag, VID 20. Then the ingress check on sw1: its bridge takes a tagged frame in only if that VID is on its own bond0's list."
    send:
      - path: [sw2, sw1]
        label: "ARP · VID 20"
        color: "#1c7ed6"
        pdu: {proto: ARP request (802.1Q), Source MAC: 02:00:00:00:00:12, VID: 20, Target IP: 192.168.20.1}
        new: [VID]
        tag: [VID]
    tables: {"VLAN 20, hop by hop": {set: [[sw1 trunk ingress, "sw1: bridge vlan show (bond0)", "20 listed, tagged"]]}}
  - caption: "sw1 learns pc2's MAC on bond0 in VLAN 20, and the gateway interface vlan20, which holds 192.168.20.1, answers. The reply goes back the same way, tagged 20, and passes the same two checks in the other direction."
    send:
      - {path: [sw1, sw2, pc2], label: "ARP is-at (vlan20)", color: "#2b8a3e"}
    tables: {"VLAN 20, hop by hop": {set: [[sw1 learned pc2, "sw1: bridge fdb show br br0 dynamic", "02:00:00:00:00:12 dev bond0 vlan 20"]]}}
  - caption: "Reading it: a trunk has two lists, one per end, and a VLAN crosses only if both have it. A frame that one switch learned and the next one never did stopped between them: read both ends."
```
<!-- /only -->

**Predict:** list every port, and every VLAN list, that `pc2`'s frame must pass on its way to
`sw1`. Has `sw1` ever seen `pc2`'s MAC address? Where did the frame stop?

**Task 2.** Make `pc2` reach its gateway.

<!-- only: srl -->
After applying your fix, re-run the ping from `pc2` and check `show network-instance vlan20
bridge-table mac-table all` on `sw1`: `pc2`'s MAC should now appear via `lag1.20`.
<!-- /only -->
<!-- only: frr -->
After applying your fix, re-run the ping from `pc2` and check `bridge fdb show br br0 dynamic` on
`sw1`: `pc2`'s MAC should now appear on `bond0` in VLAN 20.
<!-- /only -->

## Part 3 — Ticket 3: the idle cable

Both cables are plugged in and both ports are up. The question is whether both ends agree they are
one LAG. LACP negotiates per physical port. So a misconfiguration on either switch can leave one
link carrying 100% of the traffic while the second sits idle, and no physical link-down alarm
fires.

<!-- only: srl -->
```mermaid
flowchart LR
  subgraph sw2
    B["bond0"] --- E1["eth1"]
    B --- E2["eth2"]
  end
  subgraph sw1
    L["lag1"] --- P1["ethernet-1/1"]
    L --- P2["ethernet-1/2"]
  end
  E1 <-->|"cable 1"| P1
  E2 <-->|"cable 2"| P2
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  subgraph sw2
    B["bond0"] --- E1["eth1"]
    B --- E2["eth2"]
  end
  subgraph sw1
    L["bond0"] --- P1["eth1"]
    L --- P2["eth2"]
  end
  E1 <-->|"cable 1"| P1
  E2 <-->|"cable 2"| P2
```
<!-- /only -->

<!-- only: srl -->
Inspect both ends of the LAG:

- On `sw2`, `/proc/net/bonding/bond0` shows, for each slave (Linux's word for a member), its
  `Aggregator ID`, `Actor Churn State`, and `Partner Mac Address`.
- On `sw1`, `show lag lag1 lacp-state` lists each configured LAG member with a `State` column. It
  reads synchronization (`IN_SYNC` or `OUT_SYNC`), then aggregatable, collecting and distributing
  (`True` or `False`), as in `IN_SYNC/True/True/True`.
- On `sw1`, `info interface ethernet-1/*` shows the actual configuration on each physical port.
<!-- /only -->
<!-- only: frr -->
Inspect both ends of the LAG. On each switch, `/proc/net/bonding/bond0` shows the bond's
`Number of ports`, and for each slave (Linux's word for a member) its `Aggregator ID`, `Actor Churn State`, and
`Partner Mac Address`. `ip -d link show <port>` shows the port's state. Through `master`, it also
shows which bond or bridge (if any) the port belongs to. A bond member also gets a `bond_slave` line
with its LACP state.
<!-- /only -->

```bash on:sw2
cat /proc/net/bonding/bond0
```

<!-- only: srl -->
```on:sw1
show lag lag1 lacp-state
info interface ethernet-1/*
```
<!-- /only -->
<!-- only: frr -->
```bash on:sw1
cat /proc/net/bonding/bond0
ip -d link show eth1; ip -d link show eth2
```
<!-- /only -->

<!-- only: srl -->
```show
title: How two cables become one LAG with LACP
text: Step through a healthy LACP negotiation on both uplink cables, and the state each switch reports when a member is in the LAG.
simplifies: The two cables are shown negotiating side by side and slowed down; real LACPDUs on fast rate go every second for as long as the link is up.
start:
  ports:
    sw1:e1-1: {text: link up, tone: muted}
    sw1:e1-2: {text: link up, tone: muted}
    sw2:eth1: {text: link up, tone: muted}
    sw2:eth2: {text: link up, tone: muted}
tables:
  "the LAG":
    columns: [cable, "sw1: show lag lag1 lacp-state", "sw2: /proc/net/bonding/bond0"]
    rows:
      - [ethernet-1/1 – eth1, "-", "-"]
      - [ethernet-1/2 – eth2, "-", "-"]
simulate:
  - caption: "Link up is only the start. On each cable, each end sends an LACPDU (Link Aggregation Control Protocol Data Unit) to 01:80:c2:00:00:02: who it is, its LAG's key, and its port."
    send:
      - path: [sw1, sw2]
        label: LACPDU
        color: "#1c7ed6"
        pdu: {proto: LACPDU, Destination MAC: 01:80:c2:00:00:02, Actor system: "sw1's system ID", Actor key: lag1's key, Actor port: "the member's port", Actor state: "Activity, Timeout, Aggregation"}
        tag: [Actor system, Actor state]
      - {path: [sw2, sw1], label: LACPDU, color: "#1c7ed6", at: 0.4}
  - caption: "Each end copies what it heard into the Partner fields of its own next LACPDU. Now both ends of the cable know the same pair of systems and keys, and each sets Synchronization."
    send:
      - path: [sw2, sw1]
        label: "LACPDU · partner known"
        color: "#2b8a3e"
        pdu: {proto: LACPDU, Actor system: "sw2's system ID", Partner system: "sw1's system ID", Partner key: lag1's key, Actor state: "+ Synchronization"}
        new: [Partner system, Partner key, Actor state]
        tag: [Partner system, Actor state]
      - {path: [sw1, sw2], label: "LACPDU · partner known", color: "#2b8a3e", at: 0.4}
  - caption: "With both sides in sync, each end sets Collecting and Distributing: the member now carries the LAG's traffic. The same exchange runs on each cable on its own; this is what a healthy pair reports."
    ports:
      sw1:e1-1: {text: IN_SYNC · dist, tone: ok}
      sw1:e1-2: {text: IN_SYNC · dist, tone: ok}
      sw2:eth1: {text: in aggregator, tone: ok}
      sw2:eth2: {text: in aggregator, tone: ok}
    tables:
      "the LAG":
        set:
          - [ethernet-1/1 – eth1, IN_SYNC/True/True/True, "same Aggregator ID, partner MAC set"]
          - [ethernet-1/2 – eth2, IN_SYNC/True/True/True, "same Aggregator ID, partner MAC set"]
  - caption: "Frames are hashed across both members: one flow sticks to one cable, so different flows use both."
    send:
      - {from: sw2, to: sw1, label: flow A, color: "#e8590c"}
      - {from: sw2, to: sw1, label: flow B, color: "#e8590c", at: 0.5}
  - caption: "Reading it: a cable can be up and carry nothing. Read both ends for each cable: a member that isn't in sync, sits in its own aggregator, or shows a partner MAC of 00:00:00:00:00:00 is not in the LAG. Then compare that end with the working cable's end, setting by setting."
```
<!-- /only -->
<!-- only: frr -->
```show
title: How two cables become one LAG with LACP
text: Step through a healthy LACP negotiation on both uplink cables, and the state each switch reports when a member is in the LAG.
simplifies: The two cables are shown negotiating side by side and slowed down; real LACPDUs on fast rate go every second for as long as the link is up.
start:
  ports:
    sw1:eth1: {text: link up, tone: muted}
    sw1:eth2: {text: link up, tone: muted}
    sw2:eth1: {text: link up, tone: muted}
    sw2:eth2: {text: link up, tone: muted}
tables:
  "the LAG":
    columns: [cable, "sw1: /proc/net/bonding/bond0", "sw2: /proc/net/bonding/bond0"]
    rows:
      - [eth1 – eth1, "-", "-"]
      - [eth2 – eth2, "-", "-"]
simulate:
  - caption: "Link up is only the start. On each cable, each end sends an LACPDU (Link Aggregation Control Protocol Data Unit) to 01:80:c2:00:00:02: who it is, its LAG's key, and its port."
    send:
      - path: [sw1, sw2]
        label: LACPDU
        color: "#1c7ed6"
        pdu: {proto: LACPDU, Destination MAC: 01:80:c2:00:00:02, Actor system: "sw1's system ID", Actor key: bond0's key, Actor port: "the member's port", Actor state: "Activity, Timeout, Aggregation"}
        tag: [Actor system, Actor state]
      - {path: [sw2, sw1], label: LACPDU, color: "#1c7ed6", at: 0.4}
  - caption: "Each end copies what it heard into the Partner fields of its own next LACPDU. Now both ends of the cable know the same pair of systems and keys, and each sets Synchronization."
    send:
      - path: [sw2, sw1]
        label: "LACPDU · partner known"
        color: "#2b8a3e"
        pdu: {proto: LACPDU, Actor system: "sw2's system ID", Partner system: "sw1's system ID", Partner key: "sw1 bond0's key", Actor state: "+ Synchronization"}
        new: [Partner system, Partner key, Actor state]
        tag: [Partner system, Actor state]
      - {path: [sw1, sw2], label: "LACPDU · partner known", color: "#2b8a3e", at: 0.4}
  - caption: "With both sides in sync, each end sets Collecting and Distributing: the member now carries the LAG's traffic. The same exchange runs on each cable on its own; this is what a healthy pair reports."
    ports:
      sw1:eth1: {text: in aggregator, tone: ok}
      sw1:eth2: {text: in aggregator, tone: ok}
      sw2:eth1: {text: in aggregator, tone: ok}
      sw2:eth2: {text: in aggregator, tone: ok}
    tables:
      "the LAG":
        set:
          - [eth1 – eth1, "Number of ports 2, same Aggregator ID", "same Aggregator ID, partner MAC set"]
          - [eth2 – eth2, "Number of ports 2, same Aggregator ID", "same Aggregator ID, partner MAC set"]
  - caption: "Frames are hashed across both members: one flow sticks to one cable, so different flows use both."
    send:
      - {from: sw2, to: sw1, label: flow A, color: "#e8590c"}
      - {from: sw2, to: sw1, label: flow B, color: "#e8590c", at: 0.5}
  - caption: "Reading it: a cable can be up and carry nothing. Read both ends for each cable: a member that sits in its own aggregator, or shows a partner MAC of 00:00:00:00:00:00, is not in the LAG. Then compare that end with the working cable's end, setting by setting."
```
<!-- /only -->

<!-- only: srl -->
**Predict:** compare the two `eth` entries in `sw2`'s bond. Which one has a partner, and what does
`sw1`'s LACP table say about the other cable?
<!-- /only -->
<!-- only: frr -->
**Predict:** what does each switch say about each of the two cables, and do the two ends agree?
<!-- /only -->

**Task 3.** Make both cables carry traffic in the LAG.

<!-- only: srl -->
Give LACP a few seconds after committing (fast rate sends one LACPDU per second), then confirm
that both members show `IN_SYNC`, `collecting: true`, and `distributing: true` on `sw1` and share
the same `Aggregator ID` on `sw2`.
<!-- /only -->
<!-- only: frr -->
Give LACP a few seconds after your change (fast rate sends one LACPDU per second), then confirm
that both switches report `Number of ports: 2`, and that every slave shares the active
`Aggregator ID` and shows a non-zero `Partner Mac Address`.
<!-- /only -->

## Part 4 — Ticket 4: `pc3`

<!-- only: srl -->
`pc3` (`192.168.10.13/24`) is plugged directly into `sw1` `ethernet-1/3`, so its frames never cross
<!-- /only -->
<!-- only: frr -->
`pc3` (`192.168.10.13/24`) is plugged directly into `sw1` `eth3`, so its frames never cross
<!-- /only -->
the inter-switch trunk. Yet it cannot reach its default gateway (`192.168.10.1`) or any host
outside Sales.

<!-- only: srl -->
Check whether `pc3` gets an ARP reply for `192.168.10.1`, then inspect `sw1`'s IRB subinterfaces
and ARP table. `show interface irb0` prints each subinterface's administrative/operational state
and configured IPv4 prefix; `show arpnd arp-entries interface irb0` lists the hosts that have
completed ARP with the gateway.
<!-- /only -->
<!-- only: frr -->
Check whether `pc3` gets an ARP reply for `192.168.10.1`, then inspect `sw1`'s VLAN interfaces and
ARP table. `ip -br addr show type vlan` prints each VLAN interface's state and IPv4 prefix;
`ip neigh show dev vlan10` lists the hosts the gateway has resolved; and `show interface vlan10`
in vtysh shows what FRR holds for that interface.
<!-- /only -->

```bash on:pc3
ping -c 2 -W 1 192.168.10.1
ip neigh
```

<!-- only: srl -->
```on:sw1
show interface irb0
show arpnd arp-entries interface irb0
```
<!-- /only -->
<!-- only: frr -->
```bash on:sw1
ip -br addr show type vlan
ip neigh show dev vlan10
```
<!-- /only -->

<!-- only: srl -->
```show
title: How the gateway answers, and where its answer shows
text: Step through a healthy ARP from pc3 to its gateway on sw1, then a routed ping to Engineering.
simplifies: The copies of pc3's broadcast flooded toward sw2, and ARP between sw1 and pc2, are left out.
tables:
  "sw1: show arpnd arp-entries interface irb0":
    columns: [IPv4 address, MAC, type]
    rows: []
simulate:
  - caption: "pc3 pings 192.168.10.1, its gateway. It broadcasts an ARP request, which enters sw1 on ethernet-1/3.0 and floods inside mac-vrf vlan10, the Sales VLAN, to every member, including irb0.10."
    send:
      - path: [pc3, sw1]
        label: "ARP who-has .10.1"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Source MAC: 02:00:00:00:00:13, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.13, Target IP: 192.168.10.1}
        tag: [Target IP]
  - caption: "An IRB (Integrated Routing and Bridging) interface answers ARP only for an address it holds. A healthy irb0.10 holds the PCs' gateway in their own subnet, so it replies with its MAC and learns pc3 in return."
    send:
      - path: [sw1, pc3]
        label: "ARP is-at (irb0.10)"
        color: "#2b8a3e"
        pdu: {proto: ARP reply, Destination MAC: 02:00:00:00:00:13, Sender IP: 192.168.10.1, Sender MAC: "irb0's MAC", Target IP: 192.168.10.13}
        tag: [Sender IP]
    tables: {"sw1: show arpnd arp-entries interface irb0": {set: [[192.168.10.13, 02:00:00:00:00:13, dynamic]]}}
    ports: {pc3:eth1: {text: gateway known, tone: ok}}
  - caption: "Now pc3 can leave Sales. It pings pc2, 192.168.20.12: the frame goes to irb0.10's MAC, sw1 routes it in the default network-instance out of irb0.20, and it crosses the trunk tagged 20 to sw2 and pc2."
    send:
      - path: [pc3, sw1, sw2, pc2]
        label: ICMP echo request
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Source IP: 192.168.10.13, Destination IP: 192.168.20.12, Destination MAC: "irb0's MAC"}
        tag: [Destination IP]
      - {path: [pc2, sw2, sw1, pc3], label: ICMP echo reply, color: "#c2255c", at: 2.4}
  - caption: "Reading it: if pc3's frame reaches sw1 but its ip neigh still shows the gateway INCOMPLETE, the question moves to the gateway: compare what it has configured with what the PCs expect. show interface irb0 shows its interfaces and addresses; the ARP table shows whom the gateway has heard."
```
<!-- /only -->
<!-- only: frr -->
```on:sw1
show interface vlan10
```

```show
title: How the gateway answers, and where its answer shows
text: Step through a healthy ARP from pc3 to its gateway on sw1, then a routed ping to Engineering.
simplifies: The copies of pc3's broadcast flooded toward sw2, and ARP between sw1 and pc2, are left out.
tables:
  "sw1: ip neigh show dev vlan10":
    columns: [address, MAC, state]
    rows: []
simulate:
  - caption: "pc3 pings 192.168.10.1, its gateway. It broadcasts an ARP request, which enters sw1's bridge on eth3, an access port in VLAN 10, and floods to every member of VLAN 10, including the bridge's own VLAN interface, vlan10."
    send:
      - path: [pc3, sw1]
        label: "ARP who-has .10.1"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Source MAC: 02:00:00:00:00:13, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.13, Target IP: 192.168.10.1}
        tag: [Target IP]
  - caption: "A gateway interface answers ARP only for an address it holds. A healthy vlan10 holds the PCs' gateway in their own subnet, so sw1 replies with vlan10's MAC and learns pc3 in return."
    send:
      - path: [sw1, pc3]
        label: "ARP is-at (vlan10)"
        color: "#2b8a3e"
        pdu: {proto: ARP reply, Destination MAC: 02:00:00:00:00:13, Sender IP: 192.168.10.1, Sender MAC: "vlan10's MAC", Target IP: 192.168.10.13}
        tag: [Sender IP]
    tables: {"sw1: ip neigh show dev vlan10": {set: [[192.168.10.13, 02:00:00:00:00:13, REACHABLE]]}}
    ports: {pc3:eth1: {text: gateway known, tone: ok}}
  - caption: "Now pc3 can leave Sales. It pings pc2, 192.168.20.12: the frame goes to vlan10's MAC, sw1's kernel routes it out of vlan20, and it crosses the trunk tagged 20 to sw2 and pc2."
    send:
      - path: [pc3, sw1, sw2, pc2]
        label: ICMP echo request
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Source IP: 192.168.10.13, Destination IP: 192.168.20.12, Destination MAC: "vlan10's MAC"}
        tag: [Destination IP]
      - {path: [pc2, sw2, sw1, pc3], label: ICMP echo reply, color: "#c2255c", at: 2.4}
  - caption: "Reading it: if pc3's frame reaches sw1 but its ip neigh still shows the gateway INCOMPLETE, the question moves to the gateway: compare what it has configured with what the PCs expect. ip -br addr show type vlan shows its VLAN interfaces and addresses; ip neigh show dev vlan10 shows whom the gateway has heard."
```
<!-- /only -->

**Predict:** `pc3` asks "who has `192.168.10.1`?" Which interface on `sw1` should answer, and what
does its output tell you?

**Task 4.** Make `pc3` reach its gateway.

<!-- only: srl -->
Once `pc3` can ping `192.168.10.1`, verify that `show arpnd arp-entries interface irb0` on `sw1`
shows `pc3` resolved as `dynamic` on `irb0.10`.
<!-- /only -->
<!-- only: frr -->
Once `pc3` can ping `192.168.10.1`, verify that `ip neigh show dev vlan10` on `sw1` shows `pc3`'s
address `REACHABLE` (right after the first ping it can still read `STALE` or `DELAY` for a few
seconds, until `sw1` confirms it).
<!-- /only -->

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT: what was
wrong, on which device, and what would have caught it before a user did. Then ping `pc2`
(`192.168.20.12`) from `pc1`: that only works when every fix is in.

## Implementation notes

<!-- only: srl -->
- `sw2` is a Linux bridge with VLAN filtering on, so its ports are set with `bridge vlan add` and
  `bridge vlan del` (`switching-vlans-access`). Its bond is the same 802.3ad bond as in
  `switching-lacp-lldp-lag`.
- `sw1` is SR Linux. Change it in a candidate: `enter candidate`, your `set` or `delete` lines, then
  `commit now`.
<!-- /only -->
<!-- only: frr -->
- Both switches are Linux bridges with VLAN filtering on, so their ports are set with
  `bridge vlan add` and `bridge vlan del` (`switching-vlans-access`), and their bonds are the same
  802.3ad bond as in `switching-lacp-lldp-lag-frr`.
- `sw1` is an FRR node. Its ports, bridge and bond are Linux (a `bash on:sw1` shell); its
  interface descriptions and gateway addresses are FRR configuration, changed in vtysh with
  `configure terminal`, then `interface <name>`, then your lines, then `end`.
<!-- /only -->
- Your changes are lost if the lab restarts. That's fine here: the checks look at the running state.
- An LACP change takes a few seconds to settle: up to three fast LACP messages, one a second.

## Summary

- A host sends to a neighbor in its own subnet directly, and hands everything else to its default gateway. Either way it must first resolve a MAC address with ARP.
- A switch learns a source MAC address from each frame that arrives, per VLAN, so the learned addresses along a path show how far the frames got.
- An access port carries one VLAN untagged to a host. A trunk carries several VLANs over one link, each marked with an 802.1Q tag.
- A LAG makes parallel cables one logical interface, and LACP checks every member from both ends.
- An IRB interface joins a VLAN's Layer 2 table to the switch's routing table, so hosts can leave their VLAN.
- You worked from a user's symptom toward its cause: start at the user's PC, follow the frame hop by hop, and compare what you see with a healthy example.
- You changed one thing at a time and tested again from the user's PC, because one fault can hide another.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ARP request | a broadcast asking who owns an IPv4 address | From a host's ping to the switch's table |
| Forwarding Database (FDB) | the switch's record of each source MAC address, its port and its VLAN | From a host's ping to the switch's table |
| Access port | a port to an end host that sends and receives untagged frames | Access ports and 802.1Q trunks |
| Trunk | a link that carries multiple VLANs, using 802.1Q tags | Access ports and 802.1Q trunks |
| Link Aggregation Group (LAG) | two or more parallel cables bundled into one logical interface | Link aggregation and LACP |
| LACPDU | the message each LAG member sends to the far end | Link aggregation and LACP |
| Integrated Routing and Bridging (IRB) | an interface that connects a VLAN's Layer 2 table to the switch's routing table | IRB gateways |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check switching-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check switching-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. Some of these faults came from one change window. What would you check, on both ends of a link,
   before closing a change like that?
2. Ticket 3 had no user complaint. Which counters or alarms would catch a LAG that is running on
   one cable?
3. Port descriptions are typed by people. How far would you trust one during an outage, and what
   would you read instead?
4. Write the five commands you'd run, in order, for any "a PC on this switch can't reach anything"
   ticket.

## Reference

- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): Ethernet Address Resolution Protocol (ARP): the broadcast request, and answering only for one's own address (Concepts)
- [RFC 5227 §1](https://www.rfc-editor.org/rfc/rfc5227.html#section-1): two hosts with one IPv4 address, and why both answer ARP
- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): the current edition (active, published December 2022), covering VLAN bridges
- [IEEE 802.1AX](https://standards.ieee.org/ieee/802.1AX/4176/): link aggregation and LACP (active standard)
- [Linux bonding driver](https://www.kernel.org/doc/html/latest/networking/bonding.html): 802.3ad
  mode and `/proc/net/bonding`; the transmit hash policy
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan` and `bridge fdb`
<!-- only: frr -->
- [FRR: interface commands](https://docs.frrouting.org/en/latest/zebra.html#interface-commands):
  `description` and `ip address` on an interface
<!-- /only -->
- [RFC 1122 §3.3.1.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1.1): the local or remote decision using the address mask (From a host's ping to the switch's table)

- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): neighbor states incomplete and failed (From a host's ping to the switch's table)
- [IEEE 802.1Q Annex B draft](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-clb-suggested-changes-0908.pdf): independent VLAN learning (From a host's ping to the switch's table)
- [IEEE 802.1Q conformance text](https://grouper.ieee.org/groups/802/1/files/public/docs2011/bg-pelissier-conformanceproposal-0611-v02.pdf): PVID and untagged egress (Access ports and 802.1Q trunks)
- [Wireshark VLAN page](https://wiki.wireshark.org/VLAN): the 4-byte tag after the source MAC (Access ports and 802.1Q trunks)
- Linux kernel [net/bridge/br_vlan.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_vlan.c): ingress filtering by VLAN membership (Access ports and 802.1Q trunks)

- Linux kernel [bond_3ad.c](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c), [bond_3ad.h](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h) and [if_bonding.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): the LACP destination address, timers (1 s and 30 s, with timeouts of three times those), the LACPDU fields and the state bits; a zero partner MAC means no partner (Link aggregation and LACP)
- [Cisco: Troubleshoot EtherChannels on Catalyst 9000 Switches](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html): the LACP timers as 3 x 30 s and 3 x 1 s; the Port-channel1 interface (Link aggregation and LACP)
- [Cisco: Understanding Rapid Spanning Tree Protocol](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html): spanning tree keeps blocked ports out of use (signs of trouble)
<!-- only: frr -->
- [Cisco Catalyst 9000 VLAN configuration guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan.html): the switch virtual interface (SVI) used to route between VLANs (IRB gateways)
<!-- /only -->
