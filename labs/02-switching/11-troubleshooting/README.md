# Switching troubleshooting

## Scenario

You look after the switches in a small office. `sw1`, in the comms room, is the core switch and the
gateway for both Virtual LANs (VLANs), the office's two separate local area networks (LANs). `sw2` is the switch on floor 2. Two cables join them,
bundled into one link with the Link Aggregation Control Protocol (LACP). Four tickets are waiting:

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
| `pc3` | Sales PC | `192.168.10.13/24`, gateway `.1` | `sw1` ethernet-1/3 |
| `sw1` | core switch, SR Linux; a gateway for each VLAN (IRB) | `192.168.10.1`, `192.168.20.1` | — |
| `sw2` | floor 2 switch, a Linux bridge | — | eth1, eth2 to `sw1` (`bond0`) |

The office design: Sales is VLAN 10 (`192.168.10.0/24`), Engineering is VLAN 20
(`192.168.20.0/24`). The link between the switches is a trunk that carries both VLANs, tagged.

## Before you start

Every fault here is one you've met in this module: access ports and trunks
(`switching-vlans-access`, `switching-vlans-trunks`), Integrated Routing and Bridging (IRB)
(`switching-inter-vlan-routing-irb`) and LACP (`switching-lacp-lldp-lag`).

## Concepts for this lab

Troubleshooting a switched network is mostly about knowing where a frame should appear next, and
checking whether it actually got there. Four mechanisms sit along the path between a user's PC and
another subnet: Address Resolution Protocol (ARP), Institute of Electrical and Electronics
Engineers (IEEE) 802.1Q Virtual LANs (VLANs), Link Aggregation Control Protocol (LACP), and
Integrated Routing and Bridging (IRB). Each leaves concrete state in the switches' tables.

### From host ping to switch Forwarding Database (FDB)

Before a host sends an IPv4 packet, it compares the destination address against its own IPv4
address and subnet mask. If the destination is in the same subnet, the host resolves the
destination's Media Access Control (MAC) address directly. If the destination is in another subnet,
the host resolves its default gateway's MAC address instead.

To resolve an IPv4 address on Ethernet, the host broadcasts an ARP Request (Request for Comments
(RFC) 826) to `ff:ff:ff:ff:ff:ff` asking who owns that IPv4 address. While waiting for a reply, the
Linux neighbor table (`ip neigh`) records the target as `INCOMPLETE` (or `FAILED` after retries
time out). If ARP never completes, the host never transmits the Internet Control Message Protocol
(ICMP) Echo Request at all — so an `INCOMPLETE` entry is proof that the Layer 2 path between the
host and its target (or gateway) is broken in at least one direction.

As soon as the host's first Ethernet frame enters a switch port, the switch records the frame's
source MAC address, incoming port, and VLAN in its Forwarding Database (FDB). Because modern
switches use Independent VLAN Learning (IVL, IEEE 802.1Q), the same MAC address is tracked
separately per VLAN. Checking the FDB on each switch along the path tells you the exact hop where
frames arrived and the exact hop where they disappeared.

```mermaid
flowchart TD
  H["Host sends ARP Request<br/>(target IP or default gateway)"] --> A["sw2 access port (eth3 / eth4)<br/>assigns PVID, learns src MAC"]
  A --> T["sw2 → sw1 trunk (bond0 / lag1)<br/>pushes 802.1Q tag, hashes across LACP members"]
  T --> F["sw1 mac-vrf (vlan10 / vlan20)<br/>learns src MAC on lag1 subinterface"]
  F --> D{"Same VLAN or<br/>other subnet?"}
  D -- "Same VLAN" --> L2["Strip tag, deliver out<br/>local access port (e.g. pc3)"]
  D -- "Other subnet" --> IRB["IRB gateway (irb0.10 / irb0.20)<br/>answers ARP, routes between VLANs"]
```

### Access ports and 802.1Q trunks

An access port connects an end host that sends and receives plain, untagged Ethernet frames. On
ingress, the switch classifies every untagged frame into the port's Port VLAN Identifier (PVID).
On egress, the switch strips the tag before sending the frame back to the host. On a Linux bridge
(`bridge vlan show`), an access port appears with `PVID Egress Untagged` beside its single VLAN
Identifier (VID).

A trunk connects two switches (or a switch and a router) and carries multiple VLANs over one link
by inserting a 4-byte IEEE 802.1Q tag after the source MAC address. That tag holds the 2-byte Tag
Protocol Identifier (TPID, `0x8100`) and a 2-byte Tag Control Information (TCI) field containing
the 12-bit VID (`1`–`4094`). Both ends of a trunk enforce an allowed-VLAN list on ingress and
egress: if one switch sends a frame tagged for a VLAN that the far end does not allow — or omits a
VLAN from its own egress list — the frame is silently dropped, and the far switch never learns the
sender's MAC in that VLAN.

For a deeper walkthrough of MAC learning, 802.1Q tagging, and inter-VLAN routing, see
`switching-reading-ethernet-vlans`.

### Link Aggregation Control Protocol (LACP)

A Link Aggregation Group (LAG, IEEE 802.1AX) bundles two or more parallel cables into one logical
interface (`bond0` on Linux, `lag1` on SR Linux). Spanning tree and VLANs treat the whole bundle as
a single port, while the forwarding plane hashes flows across the active member links.

LACP verifies dynamically that every cable in the bundle reaches the same peer and shares matching
settings. Each member sends Link Aggregation Control Protocol Data Units (LACPDUs) to the link-local multicast address
`01:80:c2:00:00:02` every 1 second in `fast` mode (3-second timeout) or every 30 seconds in `slow`
mode (90-second timeout). Each LACPDU carries the sender's System ID (priority + MAC), Operational
Key, Port ID, and State flags (`Activity`, `Timeout`, `Aggregation`, `Synchronization`,
`Collecting`, `Distributing`).

A physical link can be administratively enabled and show link-up carrier while still carrying zero
bundle traffic. Only when both ends exchange LACPDUs, match System ID and Key, and set
`Synchronization` (`IN_SYNC`), `Collecting`, and `Distributing` does the member join the active
aggregator. In Linux (`/proc/net/bonding/bond0`), every active member shares the same `Aggregator
ID` and shows the peer's MAC under `Partner Mac Address`; an unpaired member falls into its own
aggregator or shows `00:00:00:00:00:00`. For the full LACP state machine and hashing rules, see
`switching-reading-lacp-lldp`.

### Integrated Routing and Bridging (IRB) gateways

Hosts in different VLANs live in separate broadcast domains and cannot exchange Ethernet frames
directly. An Integrated Routing and Bridging (IRB) interface on a multilayer switch (`irb0.<vlan>`
on SR Linux) bridges that gap internally: it attaches one logical port to the VLAN's Layer 2 bridge
table (`mac-vrf`) and a routed IPv4 interface to the switch's Layer 3 routing table (`default`
network-instance).

When a host sends an ARP Request for its default gateway, the frame enters the VLAN's `mac-vrf` and
reaches the IRB subinterface. The IRB only answers ARP for its own configured IPv4 address. If the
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
| Did the gateway answer Address Resolution Protocol (ARP)? | the PC | `ip neigh` |
| Which VLAN is each port in? | `sw2` | `bridge vlan show` |
| Which Media Access Control (MAC) addresses arrived, on which port and VLAN? | `sw2` | `bridge fdb show br br0` |
| | `sw1` | `show network-instance vlan10 bridge-table mac-table all` |
| Which cables are in the bundle? | `sw2` | `cat /proc/net/bonding/bond0` |
| | `sw1` | `show lag lag1 lacp-state` |
| What is the gateway's address, and whom has it heard? | `sw1` | `show interface irb0`, `show arpnd arp-entries interface irb0` |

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
	Number of ports: 2              ← both cables are in the active bundle
Slave Interface: eth1
Aggregator ID: 1
Slave Interface: eth2
Aggregator ID: 1                    ← same bundle as eth1
```

And the signs of trouble:

| You see | It means |
|---|---|
| `ip neigh` shows `INCOMPLETE` for the gateway | the PC's ARP question got no answer |
| a PC's port in a VLAN other than the one its subnet belongs to | the PC is plugged into the wrong LAN, whatever its address says |
| a VLAN on one end of a trunk and not the other | frames for that VLAN are dropped where the list stops |
| a PC's MAC address in one switch's table but not the next | the frame stopped between those two switches |
| a bond member with its own Aggregator ID, or a partner MAC of `00:00:00:00:00:00` | that cable is up, but not in the bundle |
| a gateway address outside the PCs' subnet | the PCs ARP for an address nobody has |

Change one thing at a time, then test again from the user's PC. Fix the cause, not the symptom:
moving a PC's address to suit a broken switch isn't a fix.

<details class="deeper"><summary>Going deeper: proving where a frame stops</summary>

A Layer 2 fault rarely announces itself: switches drop frames silently, and a link can be up and
still carry nothing. Engineers find these faults with a few habits that work on any vendor.

- **Use learned MACs as breadcrumbs.** A switch only learns a source MAC from a frame that actually
  arrived, in the VLAN it was classified into. If a PC's MAC is in a switch's table in the expected
  VLAN, its frames reached that switch; if not, they stopped somewhere before it. Check each switch
  in turn and the gap between "learned" and "not learned" is where to look.
- **Check both directions.** An ARP request can arrive while the reply never makes it back. Look
  for the requester's MAC at the far end *and* the replier's MAC at the near end.
- **Capture at both ends of one link.** A frame seen leaving one end and not arriving at the other
  points at the link or the far port's settings; a frame never seen leaving points at the near
  switch.
- **Compare with a known-good neighbour.** A working PC in the same VLAN, or a working member of the
  same bundle, gives you a healthy example to compare field by field.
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

```mermaid
flowchart LR
  P["pc1"] -->|eth3| S2["sw2"] -->|bond0 / lag1| S1["sw1"] -->|ethernet-1/3| P3["pc3"]
```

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

**Predict:** `sw2` has learned `pc1`'s MAC address (`02:00:00:00:00:11`). In which VLAN? Is that the
VLAN `pc3` is in?

**Task 1.** Make `pc1` reach `pc3`.

Once fixed, verify that `pc1` resolves `192.168.10.13` to `REACHABLE` in `ip neigh`, receives
Internet Control Message Protocol (ICMP) Echo Replies, and appears in the expected VLAN in `sw2`'s
FDB.

## Part 2 — Ticket 2: `pc2`

`pc2` (`192.168.20.12/24`) sits in Engineering (VLAN 20) on `sw2`, while its default gateway
(`192.168.20.1`) lives on `sw1`'s `irb0.20`. For `pc2`'s ARP Request to reach `sw1`, the frame
has to cross `sw2`, the uplink and `sw1`, and arrive at each one in the right VLAN.

```mermaid
flowchart LR
  P["pc2"] -->|eth4| S2["sw2"] -->|"bond0 → lag1.20"| G["sw1 irb0.20<br/>192.168.20.1"]
```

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

```on:sw1
info network-instance vlan20
show network-instance vlan20 bridge-table mac-table all
```

**Predict:** `pc2`'s port is in VLAN 20, and `sw1` has VLAN 20 on its end of the link. Has `sw1`
ever seen `pc2`'s MAC address? Where did the frame stop?

**Task 2.** Make `pc2` reach its gateway.

After applying your fix, re-run the ping from `pc2` and check `show network-instance vlan20
bridge-table mac-table all` on `sw1`: `pc2`'s MAC should now appear via `lag1.20`.

## Part 3 — Ticket 3: the idle cable

Both cables are plugged in and both ports are up. The question is whether both ends agree they are
one bundle. Because LACP negotiates per physical port, a misconfiguration on either switch leaves
one link carrying 100% of traffic while the second sits idle without triggering a physical
link-down alarm.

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

Inspect both ends of the bundle. On `sw2`, `/proc/net/bonding/bond0` shows each slave's `Aggregator
ID`, `Actor Churn State`, and `Partner Mac Address`. On `sw1`, `show lag lag1 lacp-state` lists
each configured LAG member with a `State` column that reads synchronization (`IN_SYNC` or
`OUT_SYNC`), then aggregatable, collecting and distributing (`True` or `False`), as in
`IN_SYNC/True/True/True`, while `info interface ethernet-1/*` reveals the actual configuration on
each physical port.

```bash on:sw2
cat /proc/net/bonding/bond0
```

```on:sw1
show lag lag1 lacp-state
info interface ethernet-1/*
```

**Predict:** compare the two `eth` entries in `sw2`'s bond. Which one has a partner, and what does
`sw1`'s LACP table say about the other cable?

**Task 3.** Make both cables carry traffic in the bundle.

Give LACP a few seconds after committing (fast rate sends one LACPDU per second), then confirm
that both members show `IN_SYNC`, `collecting: true`, and `distributing: true` on `sw1` and share
the same `Aggregator ID` on `sw2`.

## Part 4 — Ticket 4: `pc3`

`pc3` (`192.168.10.13/24`) is plugged directly into `sw1` `ethernet-1/3`, so its frames never cross
the inter-switch trunk. Yet it cannot reach its default gateway (`192.168.10.1`) or any host
outside Sales.

Check whether `pc3` gets an ARP reply for `192.168.10.1`, then inspect `sw1`'s IRB subinterfaces
and ARP table. `show interface irb0` prints each subinterface's administrative/operational state
and configured IPv4 prefix; `show arpnd arp-entries interface irb0` lists the hosts that have
completed ARP with the gateway.

```bash on:pc3
ping -c 2 -W 1 192.168.10.1
ip neigh
```

```on:sw1
show interface irb0
show arpnd arp-entries interface irb0
```

**Predict:** `pc3` asks "who has `192.168.10.1`?" Which interface on `sw1` should answer, and what
does its output tell you?

**Task 4.** Make `pc3` reach its gateway.

Once `pc3` can ping `192.168.10.1`, verify that `show arpnd arp-entries interface irb0` on `sw1`
shows `pc3` resolved as `dynamic` on `irb0.10`.

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT: what was
wrong, on which device, and what would have caught it before a user did. Then ping `pc2`
(`192.168.20.12`) from `pc1`: that only works when every fix is in.

## Implementation notes

- `sw2` is a Linux bridge with VLAN filtering on, so its ports are set with `bridge vlan add` and
  `bridge vlan del` (`switching-vlans-access`). Its bond is the same 802.3ad bond as in
  `switching-lacp-lldp-lag`.
- `sw1` is SR Linux. Change it in a candidate: `enter candidate`, your `set` or `delete` lines, then
  `commit now`.
- Your changes are lost if the lab restarts. That's fine here: the checks look at the running state.
- An LACP change takes a few seconds to settle: up to three fast LACP messages, one a second.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-troubleshooting
```

## Further consideration

1. Some of these faults came from one change window. What would you check, on both ends of a link,
   before closing a change like that?
2. Ticket 3 had no user complaint. Which counters or alarms would catch a bundle that is running on
   one cable?
3. Port descriptions are typed by people. How far would you trust one during an outage, and what
   would you read instead?
4. Write the five commands you'd run, in order, for any "a PC on this switch can't reach anything"
   ticket.

## Reference

- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): Ethernet Address Resolution Protocol (ARP)
- [IEEE 802.1Q](https://standards.ieee.org/ieee/802.1Q/10323/): VLANs, access ports, IVL and tagged trunks
- [IEEE 802.1AX](https://standards.ieee.org/ieee/802.1AX/6768/): link aggregation and LACP
- [Linux bonding driver](https://www.kernel.org/doc/html/latest/networking/bonding.html): 802.3ad
  mode and `/proc/net/bonding`
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan` and `bridge fdb`
