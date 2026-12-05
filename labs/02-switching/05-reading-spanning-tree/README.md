# Loops, spanning tree and RSTP

A single cable between two switches is a single point of failure: if someone unplugs it or a fibre
breaks, half the building goes dark. Adding a second path fixes redundancy, but in Ethernet it
creates a physical **loop** — and Ethernet has no built-in way to survive one. This lesson explains
why loops destroy a local area network (LAN), how the Spanning Tree Protocol (STP) turns a looped
topology into a loop-free tree, how the Rapid Spanning Tree Protocol (RSTP) shrinks failover from
half a minute to milliseconds, and how guards keep stray switches from hijacking or breaking the
tree.

## Why a Layer 2 loop melts a LAN

Internet Protocol (IP) packets carry a Time to Live (TTL) counter that routers decrement at every
hop; a packet stuck in a routing loop dies after at most 255 hops. An Ethernet frame has **no TTL
field**.

Imagine three switches — `sw1`, `sw2` and `sw3` — wired in a triangle with no loop prevention. One
host sends a single broadcast, such as an Address Resolution Protocol (ARP) request:

1. `sw3` floods the broadcast out of both uplinks, sending one copy clockwise (`sw1`) and one copy
   counter-clockwise (`sw2`).
2. `sw1` floods its copy to `sw2`, and `sw2` floods its copy to `sw1`. Neither switch knows the
   frame already visited the triangle.
3. Both copies return to `sw3` and get flooded again. Every time a switch floods a copy onto two
   links, the traffic multiplies.

Within seconds, two catastrophic failures happen at once:

- **Broadcast storm:** copies saturate every link at line rate and peg every switch's central
  processing unit (CPU) until management access and user traffic die.
- **MAC table flapping (thrashing):** `sw1` sees the host's source Media Access Control (MAC)
  address arrive from `sw3`, then microseconds later from `sw2`, then `sw3` again. The forwarding
  database overwrites the port continuously, breaking unicast delivery too.

## The spanning tree algorithm

Radia Perlman designed the Spanning Tree Protocol (standardised in Institute of Electrical and
Electronics Engineers (IEEE) 802.1D) to solve the contradiction: keep the redundant cables plugged
in, but logically **block** enough ports so the active paths form a loop-free **tree**. If an
active cable fails, the switches unblock a spare port to restore connectivity.

Switches build the tree by exchanging small control frames called **Bridge Protocol Data Units
(BPDUs)** every 2 seconds (the **Hello Time**) to the reserved multicast MAC address
`01:80:c2:00:00:00` (IEEE 802.1D-2004 §7.12.6). Because that address is a link-local bridge group
address, switches never flood BPDUs — they process them locally and generate their own.

### Inside a Configuration BPDU

```figure
type: header
title: Configuration BPDU (IEEE 802.1D-2004 §9.3.1)
fields:
  - {name: Protocol Identifier, short: Proto ID, bits: 16, value: "0x0000", about: "Always 0x0000 for IEEE 802.1D Spanning Tree"}
  - {name: Protocol Version Identifier, short: Ver, bits: 8, value: "0x00", about: "0x00 = classic STP (802.1D), 0x02 = RSTP"}
  - {name: BPDU Type, short: Type, bits: 8, value: "0x00", about: "0x00 = Configuration BPDU, 0x02 = RST BPDU, 0x80 = TCN BPDU"}
  - {name: Topology Change Acknowledgment, short: TCA, bits: 1, about: "Acknowledges a Topology Change Notification (unused in RSTP)"}
  - {name: Unused, short: Res, bits: 6, value: 0, about: "Zero in classic STP; carries Agreement, Forwarding, Learning, Port Role (2 bits) and Proposal in RSTP"}
  - {name: Topology Change, short: TC, bits: 1, about: "Signals a topology change so switches shorten MAC ageing"}
  - {name: Root Identifier, short: Root ID, bits: 64, highlight: true, about: "8-byte Bridge ID (2-byte priority + 6-byte MAC) of the elected Root Bridge"}
  - {name: Root Path Cost, bits: 32, highlight: true, about: "Cumulative cost from the sending bridge to the Root Bridge"}
  - {name: Bridge Identifier, short: Bridge ID, bits: 64, about: "8-byte Bridge ID of the switch transmitting this BPDU"}
  - {name: Port Identifier, short: Port ID, bits: 16, about: "1-byte port priority + 1-byte port number of the sending port"}
  - {name: Message Age, bits: 16, about: "Time elapsed since the Root Bridge originated this BPDU (in 1/256 s units)"}
  - {name: Max Age, bits: 16, about: "How long a stored BPDU stays valid before expiring (default 20 s)"}
  - {name: Hello Time, bits: 16, about: "Interval between BPDUs sent by the Root Bridge (default 2 s)"}
  - {name: Forward Delay, bits: 16, about: "Time spent in Listening and in Learning before forwarding (default 15 s)"}
```

Four fields drive every election decision:

- **Bridge ID (8 bytes):** a 2-byte **priority** followed by the switch's 6-byte base MAC address.
  In IEEE 802.1D-2004 (with the IEEE 802.1t Extended System ID), the 2-byte priority is split into
  a 4-bit configurable priority (in steps of **4096**, from `0` to `61440`, default **32768** /
  `0x8000`) and a 12-bit Extended System ID (0 for single-instance STP, or the Virtual LAN (VLAN)
  ID in per-VLAN STP). **Lower wins.**
- **Root Path Cost (4 bytes):** the cumulative cost of all links along the path back to the root
  bridge. Faster links have lower costs. Classic 802.1D-1998 used 16-bit *short* costs;
  802.1D-2004 Table 17-3 introduced 32-bit *long* costs so 10 Gbit/s and 100 Gbit/s links remain
  distinguishable:

| Link speed | 802.1D-1998 (short cost) | 802.1D-2004 (long cost) |
|---|---|---|
| 10 Mbit/s | 100 | 2,000,000 |
| 100 Mbit/s | 19 | 200,000 |
| 1 Gbit/s | 4 | 20,000 |
| 10 Gbit/s | 2 | 2,000 |
| 100 Gbit/s | 2 (can't distinguish) | 200 |

- **Port ID (2 bytes):** a 1-byte port priority (default 128, in steps of 16) plus a 1-byte port
  number. Lower wins when two parallel links connect the same pair of switches.
- **Timers:** **Hello Time** (default 2 s) sets how often the root originates BPDUs; **Max Age**
  (default 20 s) is how long a switch keeps a stored BPDU before assuming the neighbour is gone;
  **Forward Delay** (default 15 s) is the time spent in each transitional state.

### Four steps to a loop-free tree

Every switch runs the same distributed algorithm, comparing BPDUs using a strict 4-step tie-break:
**(1) lowest Root Bridge ID → (2) lowest Root Path Cost → (3) lowest Sender Bridge ID → (4) lowest
Sender Port ID.**

1. **Elect one Root Bridge.** At boot, every switch claims to be the root. Whenever a switch hears
   a BPDU with a lower Root Bridge ID than its own, it yields and adopts that root. Eventually
   every switch agrees on the single switch with the lowest Bridge ID. Because default priorities
   tie at 32768, leaving defaults lets the *oldest* switch (lowest MAC address) become root — often
   an underpowered access switch in a wiring closet. Always set the core switch's priority to 4096
   and the backup core's to 8192.
2. **Pick one Root Port per non-root switch.** Each non-root switch picks the single port that
   offers the lowest cumulative cost to the root (breaking ties by sender Bridge ID, then sender
   Port ID, then local Port ID). Every port on the root bridge is a designated port, never a root
   port.
3. **Pick one Designated Port per link.** On every link segment, the switch with the lower path
   cost to the root (or lower Bridge ID if costs tie) becomes the **designated bridge** for that
   link, and its port becomes the **Designated Port**. Only the designated port sends BPDUs onto
   the link.
4. **Block every remaining port.** Any port that is neither a Root Port nor a Designated Port is
   placed in **Blocking** (called **Alternate** in RSTP). It still listens for BPDUs, but it
   neither learns MAC addresses nor forwards user frames — breaking the loop.

### Worked example: three switches in a triangle

Suppose `sw1` has priority 4096 (`1000.0200.0000.0b03`), `sw2` has priority 8192
(`2000.0200.0000.0b02`), and `sw3` has default priority 32768 (`8000.0200.0000.0b01`). All three
links are 10 Gbit/s (short cost 2):

- **Root:** `sw1` wins (`1000` < `2000` < `8000`). Both of `sw1`'s ports are **Designated**.
- **Root ports:** `sw2` reaches `sw1` directly for cost 2 (via `sw1`–`sw2`) or through `sw3` for
  cost 4; its port to `sw1` is its **Root Port**. Likewise, `sw3`'s port to `sw1` is its **Root
  Port** (cost 2).
- **The `sw2`–`sw3` link:** both switches advertise Root Path Cost 2 onto this link. Costs tie, so
  Sender Bridge ID decides: `sw2` (`2000...`) beats `sw3` (`8000...`). `sw2`'s port is
  **Designated**; `sw3`'s port is **Blocked**.

Now suppose the `sw1`–`sw3` cable is really 100 Mbit/s (cost 19). `sw3` compares direct cost 19
against cost 2 + 2 = 4 via `sw2`. The path through `sw2` wins, so `sw3` moves its **Root Port** to
the `sw2`–`sw3` link and **blocks** its slow port to `sw1`.

## Classic 802.1D states and why failover takes 30–50 seconds

Classic STP cannot switch a blocked port straight to forwarding: if another switch in the network
has not yet heard about the topology change, forwarding immediately would create a temporary
loop. So 802.1D forces every newly unblocked port to wait through two timed states:

```mermaid
stateDiagram-v2
  [*] --> Blocking
  Blocking --> Listening: elected Root or Designated
  Listening --> Learning: Forward Delay (15 s)
  Learning --> Forwarding: Forward Delay (15 s)
  Forwarding --> Blocking: role lost
  Listening --> Blocking: role lost
  Learning --> Blocking: role lost
```

- **Blocking:** drops user frames, does not learn MACs, listens to BPDUs.
- **Listening (15 s):** drops user frames, does not learn MACs, sends and receives BPDUs while the
  new tree settles across the network.
- **Learning (15 s):** still drops user frames, but now populates the MAC table from incoming
  source addresses so the switch won't flood everything the moment it forwards.
- **Forwarding:** learns MACs and forwards user frames normally.

A **direct** link failure (the switch sees carrier drop on its root port) costs **30 seconds**
(Listening + Learning). An **indirect** failure (BPDUs simply stop arriving without carrier drop)
adds **Max Age (20 seconds)** first, totalling **50 seconds** of outage.

## RSTP (802.1w / 802.1D-2004): sub-second convergence

Waiting 30–50 seconds drops voice calls and times out Transmission Control Protocol (TCP) sessions.
**Rapid Spanning Tree Protocol (RSTP)** — originally IEEE 802.1w, folded into IEEE 802.1D-2004
(§17) and later IEEE 802.1Q (§13) — keeps the exact same root election and path-cost math, but
replaces passive timers with active handshakes.

### Simplified states and explicit backup roles

RSTP merges Disabled, Blocking and Listening into one state — **Discarding** — leaving just three
states: **Discarding**, **Learning** and **Forwarding**. It also splits "blocked" into two
explicit roles:

- **Alternate port:** a backup path to the root via a *different* switch. If the Root Port fails,
  an Alternate port transitions to Root Port and **Forwarding immediately** — zero wait.
- **Backup port:** a backup port connected to the *same* shared segment (such as a hub) where this
  switch already has a Designated Port.

### Proposal and Agreement (sync)

When a new point-to-point link comes up, both switches start with the port in **Discarding** and
send a BPDU with the **Proposal** bit set. The switch further from the root recognises the
superior BPDU, selects that port as its new Root Port, and **syncs**: it immediately moves all of
its *other* non-edge designated ports into **Discarding** so no loop can possibly exist. Only then
does it send back an **Agreement** BPDU. Both ends move to **Forwarding** in milliseconds, and the
sync ripples outward hop by hop.

```mermaid
sequenceDiagram
  participant sw2 as sw2 (closer to root)
  participant sw3 as sw3 (further from root)
  Note over sw2,sw3: Link comes up, both ends Discarding
  sw2->>sw3: RSTP BPDU (Proposal, cost 2)
  Note over sw3: Accepts eth2 as Root Port,<br/>syncs other non-edge ports to Discarding
  sw3->>sw2: RSTP BPDU (Agreement)
  Note over sw2,sw3: Both ends move to Forwarding (< 1 s)
```

RSTP also improves failure detection and MAC flushing:

- **3× Hello Time:** every switch sends BPDUs every 2 seconds (not just the root). Missing 3
  consecutive BPDUs (**6 seconds**, instead of 20 s Max Age) declares the neighbour dead.
- **Fast MAC flush:** when a non-edge port moves to Forwarding, the switch floods BPDUs with the
  **Topology Change** flag set. Every switch that receives a Topology Change immediately flushes MAC
  addresses learned on all other non-edge ports, instead of waiting for classic STP's slow
  TCN-to-root-and-shorten-ageing cycle.

## Edge ports and spanning tree guards

Even with RSTP, access ports facing PCs and links facing other teams' switches create operational
and security risks. Four features close those gaps:

| Feature | Where to apply | Problem it solves | What happens when triggered |
|---|---|---|---|
| **Edge port (PortFast)** | Access ports facing single hosts | A PC can't form a loop, yet classic STP delays it 30 s (breaking Dynamic Host Configuration Protocol (DHCP)) and link flaps trigger Topology Change messages | Moves straight to Forwarding on link-up and never generates Topology Change messages; reverts to normal STP if a BPDU arrives |
| **BPDU guard** | Every edge / access port | Someone plugs a rogue switch or loop into a desk port | Immediately disables (**err-disabled**) the port on receiving any BPDU; stays down until an admin (or recovery timer) restores it |
| **Root guard** | Switch-to-switch ports facing downstream or lab switches | A downstream switch sends a superior BPDU (e.g. priority 0) and hijacks the Root Bridge role | Blocks the port (**root-inconsistent**) and ignores the superior BPDU; automatically recovers once superior BPDUs stop |
| **Loop guard** | Non-designated (Root and Alternate) fibre uplinks | A unidirectional fibre failure stops BPDUs from arriving; after Max Age / 6 s, the blocked port wrongly transitions to Forwarding and creates a loop | Keeps the port blocked (**loop-inconsistent**) instead of forwarding when BPDUs vanish; recovers when BPDUs return |

### Per-VLAN vs Multiple Spanning Tree (a quick map)

Classic 802.1D and 802.1w build **one tree for all VLANs**, which means a blocked link carries no
VLANs at all. Cisco's proprietary **Per-VLAN Spanning Tree (PVST) / Rapid-PVST+** runs a separate spanning tree per VLAN so
odd VLANs can use one uplink and even VLANs another, at the cost of CPU and BPDU chatter for every
VLAN. The IEEE standard **Multiple Spanning Tree Protocol (MSTP, IEEE 802.1Q §13)** is the middle
ground: map hundreds of VLANs onto a small number of spanning tree instances (for example two
instances for two uplinks).

## Check your understanding

1. Three switches are wired in a triangle with all default priorities (32768). Their base MAC
   addresses are `sw1: ...0b:03`, `sw2: ...0b:02`, `sw3: ...0b:01`. Which switch becomes the Root
   Bridge, and why is that usually undesirable?

   <details class="deeper"><summary>Answer</summary>

   `sw3` wins because the priorities tie at 32768 and `...0b:01` is the lowest MAC address. That is
   undesirable because the lowest MAC often belongs to the oldest access switch rather than the
   core, pulling traffic across suboptimal links.

   </details>

2. On a link between two non-root switches, both switches advertise Root Path Cost 4. How does STP
   decide which end is the Designated Port and which end blocks?

   <details class="deeper"><summary>Answer</summary>

   The tie-breaker after Root Path Cost is the **Sender Bridge ID** (priority + MAC). The switch
   with the lower Bridge ID becomes the Designated Port (forwarding), and the other switch's port
   blocks.

   </details>

3. Why does RSTP require a switch to *sync* (block its other non-edge designated ports) before
   sending an Agreement BPDU?

   <details class="deeper"><summary>Answer</summary>

   Syncing guarantees that immediately unblocking the new Root Port cannot close a loop through any
   downstream switch. Once the downstream ports are safely in Discarding, the Agreement lets the
   upstream link forward at once, and the sync then negotiates downstream hop by hop.

   </details>

4. You have a port connecting to an Engineering lab switch that legitimately runs STP, and a port
   connecting to a receptionist's PC. Which guard belongs on each port, and why?

   <details class="deeper"><summary>Answer</summary>

   Put **Root guard** on the lab switch port: it allows normal BPDUs so the lab switch can
   participate in STP, while blocking it if it ever claims to be the root. Put **Edge port + BPDU
   guard** on the receptionist's PC port: a PC should never send BPDUs, so any BPDU means an
   unauthorised switch was plugged in and the port should shut immediately.

   </details>

## Where you'll see this

- `switching-spanning-tree-root`: watching a simulated broadcast storm, reading live BPDUs, and
  setting bridge priorities to elect a core root and backup root.
- `switching-spanning-tree-costs`: adjusting port path cost, pulling a cable to measure classic
  30-second STP failover, and stepping through an RSTP proposal/agreement failover simulation.
- `switching-spanning-tree-guards`: testing BPDU guard against a rogue bridge and root guard
  against a priority-0 lab switch.
