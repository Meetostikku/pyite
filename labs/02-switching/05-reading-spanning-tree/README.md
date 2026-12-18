# Loops, spanning tree and RSTP

A single cable between two switches is a single point of failure: if someone unplugs it or a fibre
breaks, half the building goes dark. Adding a second path fixes redundancy, but in Ethernet it
creates a physical **loop**, and Ethernet has no built-in way to survive one. This lesson explains:

- why loops destroy a local area network (LAN);
- how the Spanning Tree Protocol (STP) turns a looped topology into a loop-free tree;
- how the Rapid Spanning Tree Protocol (RSTP) replaces half a minute of timer waits with a handshake;
- how guards keep stray switches from hijacking or breaking the tree.

## Why a Layer 2 loop melts a LAN

Internet Protocol (IP) packets carry a Time to Live (TTL) counter that routers decrement at every
hop. A packet stuck in a routing loop dies after at most 255 hops. An Ethernet frame has **no TTL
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

- **Broadcast storm:** copies saturate every link at line rate. They peg every switch's central
  processing unit (CPU) until management access and user traffic die.
- **MAC table flapping (thrashing):** `sw1` sees the host's source Media Access Control (MAC)
  address arrive from `sw3`, then microseconds later from `sw2`, then `sw3` again. The forwarding
  database overwrites the port continuously, breaking unicast delivery too.

Step through the first rounds of that storm on the triangle, with sw1's MAC table flapping beside it.

```show
title: One ARP request becomes a broadcast storm
text: Three switches in a triangle with no spanning tree. pc1 on sw3 sends one ARP request.
simplifies: Only the first rounds are drawn, slowed down. A real storm runs at line rate and multiplies thousands of times a second.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch}
    sw2: {at: [380, 40], kind: switch}
    sw3: {at: [230, 230], kind: switch}
    pc1: {at: [460, 230], kind: host}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc1]
tables:
  "sw1: where is pc1's MAC?":
    columns: [MAC, port]
    rows: []
simulate:
  - caption: pc1 sends one ARP request. sw3 floods it out of both uplinks, one copy toward sw1 and one toward sw2. sw1 learns pc1 behind its port facing sw3.
    send:
      - {from: pc1, to: sw3, label: ARP broadcast, color: "#1c7ed6"}
      - {from: sw3, to: sw1, label: copy A, color: "#1c7ed6", at: 0.7}
      - {from: sw3, to: sw2, label: copy B, color: "#1c7ed6", at: 0.7}
    tables: {"sw1: where is pc1's MAC?": {set: [[pc1, "facing sw3"]]}}
  - caption: sw1 floods copy A on toward sw2, and sw2 floods copy B on toward sw1. Neither knows the frame has already been round the triangle; nothing in an Ethernet header records that.
    send:
      - {from: sw1, to: sw2, label: copy A, color: "#1c7ed6"}
      - {from: sw2, to: sw1, label: copy B, color: "#c92a2a"}
  - caption: Copy B arrives at sw1 from sw2, still with pc1's source MAC. sw1 moves pc1's entry to its port facing sw2, a moment after learning it facing sw3. That's MAC flapping, and unicast for pc1 now goes the wrong way.
    tables: {"sw1: where is pc1's MAC?": {set: [[pc1, "facing sw2 (flap)"]]}}
  - caption: Both copies reach sw3 again and are flooded again, including back out to pc1. With no Time to Live, no copy ever dies, every new broadcast adds more, and within seconds every link is full.
    send:
      - {from: sw2, to: sw3, label: copy A, color: "#c92a2a"}
      - {from: sw1, to: sw3, label: copy B, color: "#c92a2a"}
      - {from: sw3, to: pc1, label: copies, color: "#c92a2a", at: 0.7}
    links: {sw1:sw2: blocked, sw2:sw3: blocked, sw3:sw1: blocked}
```

```quiz
question: "A routing loop eventually clears itself, but a switching loop doesn't. What makes the difference?"
choices:
  - text: "IP packets carry a Time to Live that routers lower at each hop; Ethernet frames have no such field"
    correct: true
    why: "A looping IP packet is dropped after at most 255 hops. A looping Ethernet frame is copied by every switch for ever, because nothing in it ever runs out."
  - text: "Switches are faster than routers, so the frames circle too fast to be dropped"
    why: "Speed makes a storm worse, but it isn't the cause. Even a slow switch would loop the frame for ever, because nothing tells it to stop."
  - text: "Routers learn about the loop from their routing protocol; switches have no protocol at all"
    why: "Routing protocols don't stop packets already in a loop; the TTL does. Switches do have a protocol for loops, spanning tree, which is what the next section is about."
```

```quiz
question: "During the storm, sw1 sees pc1's source MAC arrive on two different ports in turn. What does that do to traffic for pc1?"
choices:
  - text: "Its MAC table entry keeps moving between ports, so unicast frames for pc1 are often sent the wrong way"
    correct: true
    why: "Each copy overwrites the entry with the port it arrived on. Unicast delivery to pc1 breaks along with the broadcast storm."
  - text: "Nothing: unicast frames ignore the MAC table during a storm"
    why: "Unicast frames always use the MAC table. A table that flaps sends them out of whichever port the last copy arrived on."
  - text: "sw1 locks the entry to the first port it learned"
    why: "Plain learning has no lock. Every frame from pc1's MAC updates the entry, which is why the table thrashes."
```

## The spanning tree algorithm

Radia Perlman designed the Spanning Tree Protocol (standardised in Institute of Electrical and
Electronics Engineers (IEEE) 802.1D) to solve the contradiction: keep the redundant cables plugged
in, but logically **block** enough ports so the active paths form a loop-free **tree**. If an
active cable fails, the switches unblock a spare port to restore connectivity.

Switches build the tree by exchanging small control frames called **Bridge Protocol Data Units
(BPDUs)**. They send them every 2 seconds (the **Hello Time**) to the reserved multicast MAC address
`01:80:c2:00:00:00` (IEEE 802.1D-2004 §7.12). That address is a link-local bridge group address, so
switches never flood BPDUs. They process them locally and generate their own.

### Inside a Configuration BPDU

```figure
type: header
title: Configuration BPDU
note: "Layout from IEEE 802.1D-2004 §9.3.1."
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
  - {name: Port Identifier, short: Port ID, bits: 16, about: "4-bit port priority + 12-bit port number of the sending port"}
  - {name: Message Age, bits: 16, about: "Time elapsed since the Root Bridge originated this BPDU (in 1/256 s units)"}
  - {name: Max Age, bits: 16, about: "How long a stored BPDU stays valid before expiring (default 20 s)"}
  - {name: Hello Time, bits: 16, about: "Interval between BPDUs sent by the Root Bridge (default 2 s)"}
  - {name: Forward Delay, bits: 16, about: "Time spent in Listening and in Learning before forwarding (default 15 s)"}
```

Four fields drive every election decision:

- **Bridge ID (8 bytes):** a 2-byte **priority** followed by the switch's 6-byte base MAC address.
  **Lower wins.** IEEE 802.1D-2004 (with the IEEE 802.1t Extended System ID) splits the 2-byte
  priority in two. The first part is a 4-bit configurable priority, set in steps of **4096** from
  `0` to `61440` (default **32768**, `0x8000`). The second is a 12-bit Extended System ID: 0 for
  single-instance STP, or the Virtual LAN (VLAN) ID in per-VLAN STP.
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

- **Port ID (2 bytes):** a 4-bit port priority (default 128, set in steps of 16, because the
  priority is only the top 4 bits of the 16-bit field) plus a 12-bit port number (IEEE 802.1Q
  §14.2.7). Lower wins when two parallel links connect the same pair of switches.
- **Timers:**
  - **Hello Time** (default 2 s) sets how often the root originates BPDUs.
  - **Max Age** (default 20 s) is how long a switch keeps a stored BPDU before assuming the
    neighbour is gone.
  - **Forward Delay** (default 15 s) is the time spent in each transitional state.

### Four steps to a loop-free tree

Every switch runs the same distributed algorithm, comparing BPDUs using a strict 4-step tie-break:
**(1) lowest Root Bridge ID → (2) lowest Root Path Cost → (3) lowest Sender Bridge ID → (4) lowest
Sender Port ID.**

1. **Elect one Root Bridge.** At boot, every switch claims to be the root. Whenever a switch hears
   a BPDU with a lower Root Bridge ID than its own, it yields and adopts that root. Eventually
   every switch agrees on the single switch with the lowest Bridge ID. Because default priorities
   tie at 32768, leaving defaults lets the switch with the lowest MAC address become root. That is
   frequently an older one, often an underpowered access switch in a wiring closet. Always set the core switch's priority to 4096
   and the backup core's to 8192.
2. **Pick one Root Port per non-root switch.** Each non-root switch picks the single port that
   offers the lowest cumulative cost to the root (breaking ties by sender Bridge ID, then sender
   Port ID, then local Port ID). Every port on the root bridge is a designated port, never a root
   port.
3. **Pick one Designated Port per link.** On every link segment, one switch becomes the
   **designated bridge** for that link: the one with the lower path cost to the root (or the lower
   Bridge ID if costs tie). Its port becomes the **Designated Port**. Only the designated port sends BPDUs onto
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

Here are both worked examples on one stage. The first steps build the tree; the last ones slow down
the sw1–sw3 cable and show sw3 change its mind.

```show
title: sw1, sw2 and sw3 build their tree, then one link gets slower
text: Priorities 4096, 8192 and 32768. Every link starts at 10 Gbit/s, short cost 2.
simplifies: The election is drawn as a few rounds of BPDUs; in reality every switch sends them every 2 seconds and the tree settles within a second or two with RSTP.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: priority 4096}
    sw2: {at: [380, 40], kind: switch, label: priority 8192}
    sw3: {at: [230, 230], kind: switch, label: priority 32768}
  links: [{sw1-sw2: cost 2}, {sw2-sw3: cost 2}, {sw3-sw1: cost 2}]
tables:
  "each switch's best BPDU":
    columns: [switch, root, root path cost, root port]
    rows:
      - [sw1, sw1, "0", "-"]
      - [sw2, sw2, "0", "-"]
      - [sw3, sw3, "0", "-"]
simulate:
  - caption: At boot every switch claims to be root and says so in its BPDUs. sw1's Bridge ID, priority 4096, is lower than anything else it hears, so sw1 stays root.
    send:
      - {from: sw1, to: sw2, label: "root 4096…", color: "#1c7ed6"}
      - {from: sw1, to: sw3, label: "root 4096…", color: "#1c7ed6"}
      - {from: sw2, to: sw3, label: "root 8192…", color: "#1c7ed6"}
  - caption: sw2 and sw3 each hear a lower Root Bridge ID and yield. Each picks the port with the lowest cost to sw1 as its Root Port, the direct link at cost 2, rather than cost 4 through the other switch.
    ports:
      sw2:sw1: {text: root · fwd, tone: ok}
      sw3:sw1: {text: root · fwd, tone: ok}
      sw1:sw2: {text: desig · fwd, tone: ok}
      sw1:sw3: {text: desig · fwd, tone: ok}
    tables: {"each switch's best BPDU": {set: [[sw2, sw1, "2", "facing sw1"], [sw3, sw1, "2", "facing sw1"]]}}
  - caption: On the sw2–sw3 link both advertise Root Path Cost 2. The next tie-breaker is the sender Bridge ID, and sw2's 8192 beats sw3's 32768, so sw2's end is Designated. sw3's end is left over and blocks.
    send:
      - {from: sw2, to: sw3, label: "root sw1, cost 2", color: "#1c7ed6"}
    ports:
      sw2:sw3: {text: desig · fwd, tone: ok}
      sw3:sw2: {text: blocking, tone: warn}
    links: {sw2:sw3: blocked}
  - caption: "What if: the sw1–sw3 cable is really 100 Mbit/s, short cost 19. sw3 compares 19 direct with 2 + 2 = 4 through sw2. The path through sw2 is cheaper."
    tables: {"each switch's best BPDU": {set: [[sw3, sw1, "4", "facing sw2"]]}}
  - caption: sw3's Root Port moves to the sw2 link, which now forwards. On the slow link sw1 is closer to the root, so sw1's end stays Designated and sw3's end blocks instead.
    links: {sw2:sw3: up, sw1:sw3: blocked}
    ports:
      sw3:sw2: {text: root · fwd, tone: ok}
      sw3:sw1: {text: blocking, tone: warn}
```

```quiz
question: "All three switches are left at priority 32768. Which one becomes root?"
choices:
  - text: "The one with the lowest MAC address, because the priorities tie"
    correct: true
    why: "The Bridge ID is priority followed by MAC. With equal priorities the MAC decides, which is why the oldest switch often wins by accident."
  - text: "The fastest switch, because it has the cheapest links"
    why: "Link cost matters for root ports, not for the root election. The root is decided by Bridge ID alone."
  - text: "The switch that boots first"
    why: "Booting first only lets it claim root briefly. As soon as it hears a lower Bridge ID it yields, whatever the order."
```

```quiz
question: "With the slow sw1–sw3 link (cost 19), why does sw3 block its port facing sw1 rather than its port facing sw2?"
choices:
  - text: "Its cheapest way to the root is through sw2 (cost 4), so that port is its Root Port, and on the slow link sw1's end is Designated"
    correct: true
    why: "Each non-root switch keeps its single cheapest path to the root. The slow link's other end belongs to the root itself, which is always Designated, so sw3's end is the one left over."
  - text: "Slow links are always blocked"
    why: "Speed only matters through the cost sum. A slow link that is still the cheapest path to the root would forward."
  - text: "sw2 has a lower Bridge ID than sw1"
    why: "sw1 has the lowest Bridge ID (4096) of all three. sw3's decision here comes from root path cost, not Bridge IDs."
```

## Classic 802.1D states and why failover takes 30–50 seconds

Classic STP cannot switch a blocked port straight to forwarding. Another switch in the network may
not have heard about the topology change yet, and forwarding immediately would create a temporary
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

<details class="deeper"><summary>Going deeper: how classic STP announces a topology change</summary>

When a port moves to forwarding or out of it, some MAC table entries in the network are now wrong:
hosts that were reached one way are now reached another. Classic 802.1D fixes this in three steps,
and the slowness of the fix is part of why it was replaced.

1. **Tell the root.** The switch that saw the change sends a **Topology Change Notification (TCN)
   BPDU** (type `0x80`, just 4 bytes) out of its root port. It repeats it every Hello Time until the
   next switch up acknowledges it. That switch sets the **Topology Change Acknowledgment (TCA)** flag
   in a configuration BPDU. Each switch repeats this toward the root, hop by hop.
2. **The root tells everyone.** The root then sets the **Topology Change** flag in every configuration BPDU it
   sends, for Max Age + Forward Delay (20 + 15 = 35 s by default).
3. **Everyone forgets faster.** While the flag is set, every switch uses the Forward Delay (15 s) as
   its MAC ageing time instead of 300 s. Stale entries vanish within 15 s and hosts are relearned.

The cost: for half a minute after any change, large parts of the network flood more unknown unicast
than usual. A host port flapping (a PC rebooting) triggers the whole cycle, which is one reason
access ports are made edge ports: edge ports never cause a topology change.

</details>

Step through a classic 802.1D recovery on the triangle, with the clock running.

```show
title: Classic STP takes 30 seconds to use the spare link
text: sw1 is root; sw3's port facing sw2 is blocking. The sw1–sw3 cable fails.
simplifies: The timers are shown as steps with the time they take; Hellos are left out.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: root}
    sw2: {at: [380, 40], kind: switch}
    sw3: {at: [230, 230], kind: switch}
    pc1: {at: [460, 230], kind: host}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc1]
start:
  ports:
    sw3:sw1: {text: root · fwd, tone: ok}
    sw3:sw2: {text: blocking, tone: warn}
  links: {sw2:sw3: blocked}
tables:
  "sw3's port facing sw2":
    columns: [time, state, "forwards?", "learns?"]
    rows: [["0 s", blocking, "no", "no"]]
simulate:
  - caption: The sw1–sw3 cable fails. sw3 sees carrier drop on its Root Port at once, so it doesn't need to wait Max Age. Its best remaining path to sw1 is through sw2, so the blocked port becomes its new Root Port.
    links: {sw3:sw1: down}
    ports: {sw3:sw1: {text: down, tone: muted}, sw3:sw2: {text: root · listening, tone: warn}}
    tables: {"sw3's port facing sw2": {set: [["0 s", listening, "no", "no"]]}}
  - caption: Classic STP may not forward yet; another switch might not know about the change, and forwarding now could make a loop. The port listens for 15 seconds (Forward Delay).
    tables: {"sw3's port facing sw2": {set: [["15 s", learning, "no", "yes"]]}}
    ports: {sw3:sw2: {text: root · learning, tone: warn}}
  - caption: For the next 15 seconds it learns MAC addresses but still drops user frames, so it won't flood everything the moment it opens.
    send: [{from: pc1, to: sw3, label: "user frame", color: "#e8590c"}, {from: sw3, to: sw2, label: "user frame", color: "#e8590c", at: 0.7, drop: "still learning"}]
  - caption: After 30 seconds in all, the port forwards and pc1 can reach sw1 again. Had BPDUs simply stopped without the carrier dropping, sw3 would first have waited Max Age, 20 seconds more, for 50 in all.
    links: {sw2:sw3: up}
    ports: {sw3:sw2: {text: root · fwd, tone: ok}}
    tables: {"sw3's port facing sw2": {set: [["30 s", forwarding, "yes", "yes"]]}}
    send: [{path: [pc1, sw3, sw2, sw1], label: "user frame", color: "#2b8a3e"}]
```

```quiz
question: "Why does a classic 802.1D port spend 15 seconds in Learning before Forwarding, instead of going straight to Forwarding?"
choices:
  - text: "So it fills its MAC table first and doesn't flood every frame the moment it opens"
    correct: true
    why: "Learning lets the switch see source addresses without forwarding anything. When it starts forwarding it already knows where many hosts are."
  - text: "So the neighbour has time to send its own MAC address"
    why: "Switches don't exchange MAC addresses; they learn from user frames' source addresses, which Learning lets them do safely."
  - text: "Because the link needs 15 seconds to come up"
    why: "The link is already up; the wait is a deliberate timer, Forward Delay, to keep the tree loop-free while news spreads."
```

```quiz
question: "BPDUs stop arriving on sw3's Root Port, but the cable stays up (a fault in the far switch). How long until classic STP forwards on the alternate path?"
choices:
  - text: "About 50 seconds: 20 s Max Age to notice, then 15 s Listening and 15 s Learning"
    correct: true
    why: "Without a carrier drop, sw3 only gives up on the old BPDU when it ages out after Max Age. Then the usual two Forward Delay periods follow."
  - text: "About 30 seconds, as for a cable failure"
    why: "30 seconds is the direct case, where sw3 sees the carrier drop at once. An indirect failure adds Max Age first."
  - text: "About 6 seconds"
    why: "Three missed Hellos (6 seconds) is RSTP's detection time. Classic STP waits the full 20-second Max Age."
```

## RSTP (802.1w / 802.1D-2004): convergence without timers

Waiting 30–50 seconds drops voice calls and times out Transmission Control Protocol (TCP) sessions.
**RSTP** was originally IEEE 802.1w. It was folded into IEEE 802.1D-2004 (§17) and later IEEE 802.1Q
(§13). It keeps the exact same root election and path-cost math, but replaces passive timers with
active handshakes.

### Simplified states and explicit backup roles

RSTP merges Disabled, Blocking and Listening into one state — **Discarding** — leaving just three
states: **Discarding**, **Learning** and **Forwarding**. It also splits "blocked" into two
explicit roles:

- **Alternate port:** a backup path to the root via a *different* switch. If the Root Port fails,
  an Alternate port transitions to Root Port and **Forwarding immediately** — zero wait.
- **Backup port:** a backup port connected to the *same* shared segment (such as a hub) where this
  switch already has a Designated Port.

### Proposal and Agreement (sync)

When a new point-to-point link comes up, both switches start with the port in **Discarding**. Each
sends a BPDU with the **Proposal** bit set. The switch further from the root recognises the
superior BPDU and selects that port as its new Root Port. Then it **syncs**: it immediately moves
all of its *other* non-edge designated ports into **Discarding**, so no loop can possibly exist.
Only then does it send back an **Agreement** BPDU. Both ends move to **Forwarding** as soon as the
Agreement arrives, with no timer. (The real time depends on each switch's BPDU processing.) The
sync then ripples outward hop by hop.

```mermaid
sequenceDiagram
  participant sw2 as sw2 (closer to root)
  participant sw3 as sw3 (further from root)
  Note over sw2,sw3: Link comes up, both ends Discarding
  sw2->>sw3: RSTP BPDU (Proposal, cost 2)
  Note over sw3: Accepts eth2 as Root Port,<br/>syncs other non-edge ports to Discarding
  sw3->>sw2: RSTP BPDU (Agreement)
  Note over sw2,sw3: Both ends move to Forwarding (no timer wait)
```

```show
title: Proposal, agreement and the sync rippling down the tree
text: sw2 and sw3 were cut off from the root and running as their own little tree. Step through what happens when the sw1–sw2 cable is plugged in.
simplifies: One spanning tree for all VLANs, point-to-point links, and slowed down; the real handshake has no timer to wait for, and how long it takes depends on how fast each switch processes BPDUs. Hello BPDUs every 2 seconds and the Topology Change MAC flush are not shown.
stage:
  nodes:
    sw1: {at: [190, 30], kind: switch, label: priority 4096}
    sw2: {at: [190, 150], kind: switch, label: priority 8192}
    sw3: {at: [190, 270], kind: switch, label: priority 32768}
    pc1: {at: [350, 150], kind: host}
  links: [{sw1-sw2: cost 2}, {sw2-sw3: cost 2}, sw2-pc1]
start:
  links: {sw1:sw2: down}
  ports:
    sw2:sw3: {text: desig · fwd, tone: ok}
    sw3:sw2: {text: root · fwd, tone: ok}
    sw2:pc1: {text: edge · fwd, tone: ok}
tables:
  "Root each switch believes in":
    columns: [switch, root bridge, root path cost]
    rows:
      - [sw1, sw1, 0]
      - [sw2, sw2, 0]
      - [sw3, sw2, 2]
simulate:
  - caption: Someone plugs in the sw1–sw2 cable. A link that has just come up starts Discarding at both ends, and each end calls its port Designated, because neither switch has heard the other's BPDUs yet.
    links: {sw1:sw2: blocked}
    ports:
      sw1:sw2: {text: desig · discard, tone: warn}
      sw2:sw1: {text: desig · discard, tone: warn}
  - caption: Both ends send a BPDU with the Proposal flag set. sw1's names a better root (sw1, priority 4096) than the one sw2 believed in (itself, 8192). sw1 ignores sw2's inferior BPDU; sw2 accepts sw1 as root and makes this port its Root Port, still Discarding.
    send:
      - {from: sw1, to: sw2, label: "Proposal · root sw1", color: "#1c7ed6"}
      - {from: sw2, to: sw1, label: "Proposal · root sw2", color: "#1c7ed6"}
    ports: {sw2:sw1: {text: root · discard, tone: warn}}
    tables: {"Root each switch believes in": {set: [[sw2, sw1, 2]]}}
  - caption: Before sw2 may agree, it syncs. Every other non-edge Designated port goes to Discarding, here the port facing sw3, so the new path through sw1 cannot close a loop further down the tree. The edge port facing pc1 keeps forwarding, because a single host can't make a loop.
    links: {sw2:sw3: blocked}
    ports: {sw2:sw3: {text: desig · discard, tone: warn}}
  - caption: Now sw2 sends an Agreement out its new Root Port. sw1's Designated port moves straight to Forwarding on receiving it, and so does sw2's Root Port, a handshake with no timer to wait for, instead of classic STP's 30 seconds of timers.
    send:
      - {from: sw2, to: sw1, label: Agreement, color: "#2b8a3e"}
    links: {sw1:sw2: up}
    ports:
      sw1:sw2: {text: desig · fwd, tone: ok}
      sw2:sw1: {text: root · fwd, tone: ok}
  - caption: The sync ripples down one hop. sw2's port facing sw3 is Designated and Discarding, so it sends its own Proposal naming the new root, sw1, at cost 2. sw3 updates its root and cost; its Root Port stays the same port, and it has no other non-edge Designated ports to sync.
    send:
      - {from: sw2, to: sw3, label: "Proposal · root sw1, cost 2", color: "#1c7ed6"}
    tables: {"Root each switch believes in": {set: [[sw3, sw1, 4]]}}
  - caption: sw3 answers with an Agreement, and sw2's port facing sw3 goes straight back to Forwarding. The whole tree now hangs off sw1, rebuilt in a few BPDU exchanges. The non-edge ports that moved to Forwarding start a topology change, which flushes stale MAC addresses.
    send:
      - {from: sw3, to: sw2, label: Agreement, color: "#2b8a3e"}
    links: {sw2:sw3: up}
    ports: {sw2:sw3: {text: desig · fwd, tone: ok}}
```

<details class="deeper"><summary>Going deeper: when RSTP falls back to timers</summary>

The proposal/agreement handshake is only safe on links where exactly two switches meet, so RSTP
checks two things about every port before using it.

- **Link type.** A full-duplex port is assumed **point-to-point**; a half-duplex port is assumed
  **shared** (a hub could hide more switches). On a shared port, RSTP falls back to the old wait:
  discarding, then learning for the Forward Delay, then forwarding.
- **The neighbour's version.** If an RSTP port receives an old configuration BPDU (version 0), it
  starts sending old-style BPDUs on that port and uses the 802.1D timers there. It keeps listening
  for a while (the **Migrate Time**, 3 s) before deciding. So the links that face a classic STP
  switch converge at classic STP speed.

**Edge ports** skip both checks: they go to forwarding at once. If an edge port ever receives a
BPDU, it immediately loses its edge status and becomes an ordinary spanning tree port.

**On Linux.** The kernel bridge implements only classic 802.1D STP, not RSTP. Linux switches that
need RSTP or the Multiple Spanning Tree Protocol (MSTP) run the user-space daemon `mstpd`, which
takes over the bridge's spanning tree. The spanning tree labs use the kernel's classic STP. That is
why their failover takes 30 seconds, and why the RSTP behaviour appears as stepped simulations.

</details>

RSTP also improves failure detection and MAC flushing:

- **3× Hello Time:** every switch sends BPDUs every 2 seconds (not just the root). Missing 3
  consecutive BPDUs (**6 seconds**, instead of 20 s Max Age) declares the neighbour dead.
- **Fast MAC flush:** when a non-edge port moves to Forwarding, the switch floods BPDUs with the
  **Topology Change** flag set. Every switch that receives a Topology Change immediately flushes MAC
  addresses learned on all other non-edge ports. It doesn't wait for classic STP's slow cycle of a
  TCN to the root followed by shortened ageing.

The proposal card above showed a new link joining. Here is the other RSTP speed-up: a Root Port
failing over to an Alternate port, with the Topology Change flush.

```show
title: RSTP fails over to the Alternate port at once
text: sw1 is root. sw3's port facing sw2 is Alternate, Discarding. The sw1–sw3 cable fails.
simplifies: Slowed down; the real failover time depends on how fast each switch detects the failure and processes BPDUs. One spanning tree for all VLANs.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: root}
    sw2: {at: [380, 40], kind: switch}
    sw3: {at: [230, 230], kind: switch}
    pc1: {at: [460, 230], kind: host}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc1]
start:
  ports:
    sw3:sw1: {text: root · fwd, tone: ok}
    sw3:sw2: {text: alt · discard, tone: warn}
    sw3:pc1: {text: edge · fwd, tone: ok}
  links: {sw2:sw3: blocked}
tables:
  "sw2: MAC table":
    columns: [MAC, port]
    rows: [[pc1, "facing sw1"]]
simulate:
  - caption: The sw1–sw3 cable fails. sw3 loses its Root Port, and its Alternate port already holds a valid path to the root through sw2.
    links: {sw3:sw1: down}
    ports: {sw3:sw1: {text: down, tone: muted}}
  - caption: The Alternate port becomes the Root Port and goes straight to Forwarding, with no Listening or Learning wait. It's safe because an Alternate port leads toward the root, so it can't close a loop.
    links: {sw2:sw3: up}
    ports: {sw3:sw2: {text: root · fwd, tone: ok}}
  - caption: A non-edge port moved to Forwarding, so sw3 sends BPDUs with the Topology Change flag. sw2 flushes MAC addresses it learned on its other non-edge ports, including pc1's stale entry facing sw1.
    send: [{from: sw3, to: sw2, label: "BPDU · TC", color: "#2b8a3e"}]
    tables: {"sw2: MAC table": {del: [pc1]}}
  - caption: sw2 forwards the Topology Change on to sw1. The next frame from pc1 is relearned on the right port, through sw3, instead of waiting 300 seconds for the old entry to age out.
    send:
      - {from: sw2, to: sw1, label: "BPDU · TC", color: "#2b8a3e"}
      - {path: [pc1, sw3, sw2], label: "src pc1", color: "#e8590c", at: 0.8}
    tables: {"sw2: MAC table": {set: [[pc1, "facing sw3"]]}}
```

```quiz
question: "Why can an RSTP Alternate port go straight to Forwarding when the Root Port fails, when classic STP had to wait 30 seconds?"
choices:
  - text: "The Alternate port was already known to be a loop-free backup path to the root, so using it can't create a loop"
    correct: true
    why: "RSTP keeps the Alternate role ready in advance. Replacing the Root Port with it keeps exactly one path to the root, so no timers are needed."
  - text: "RSTP uses shorter timers: 1 second instead of 15"
    why: "RSTP keeps Forward Delay for some fallback cases. Its speed comes from roles and handshakes, not from shortening the timers."
  - text: "RSTP doesn't block ports at all"
    why: "RSTP still discards on Alternate and Backup ports; that's how it keeps the tree loop-free."
```

```quiz
question: "In RSTP, which switch must sync (move its other non-edge Designated ports to Discarding) before sending an Agreement?"
choices:
  - text: "The switch that accepts the Proposal as its new Root Port, the one further from the root"
    correct: true
    why: "It's about to open a new path toward the root, so it first makes sure nothing below it can close a loop through that path, then agrees."
  - text: "The root bridge"
    why: "The root never has a Root Port and never sends Agreements for one. It's the switches below it that sync as the tree rebuilds."
  - text: "Every switch in the network at once"
    why: "Sync is hop by hop: each switch syncs its own ports, then sends Proposals one level further down. That's why it ripples outward."
```

## Edge ports and spanning tree guards

Even with RSTP, access ports facing PCs and links facing other teams' switches create operational
and security risks. Four features close those gaps:

| Feature | Where to apply | Problem it solves | What happens when triggered |
|---|---|---|---|
| **Edge port (PortFast)** | Access ports facing single hosts | A PC can't form a loop, yet classic STP delays it 30 s (breaking Dynamic Host Configuration Protocol (DHCP)) and link flaps trigger Topology Change messages | Moves straight to Forwarding on link-up and never generates Topology Change messages; reverts to normal STP if a BPDU arrives |
| **BPDU guard** | Every edge / access port | Someone plugs a rogue switch or loop into a desk port | Immediately disables (**err-disabled**) the port on receiving any BPDU; stays down until an admin (or recovery timer) restores it |
| **Root guard** | Switch-to-switch ports facing downstream or lab switches | A downstream switch sends a superior BPDU (e.g. priority 0) and hijacks the Root Bridge role | Blocks the port (**root-inconsistent**) and ignores the superior BPDU; automatically recovers once superior BPDUs stop |
| **Loop guard** | Non-designated (Root and Alternate) fibre uplinks | A unidirectional fibre failure stops BPDUs from arriving; after Max Age / 6 s, the blocked port wrongly transitions to Forwarding and creates a loop | Keeps the port blocked (**loop-inconsistent**) instead of forwarding when BPDUs vanish; recovers when BPDUs return |

Here are BPDU guard and root guard side by side on one access switch.

```show
title: BPDU guard on a desk port, root guard on a lab-switch port
text: sw2 is an access switch under the root, sw1. pc1's port is an edge port with BPDU guard; the port facing lab has root guard.
simplifies: Slowed down. Recovery from err-disabled (by an administrator or a timer) is not shown.
stage:
  nodes:
    sw1: {at: [230, 30], kind: switch, label: root · 4096}
    sw2: {at: [230, 160], kind: switch}
    pc1: {at: [40, 260], kind: host, label: desk port}
    lab: {at: [420, 260], kind: switch, label: lab switch}
  links: [sw1-sw2, sw2-pc1, sw2-lab]
start:
  ports:
    sw2:pc1: {text: "edge · BPDU guard", tone: ok}
    sw2:lab: {text: "desig · root guard", tone: ok}
simulate:
  - caption: Someone plugs a small switch in at the desk, and it starts sending BPDUs into sw2's edge port. A desk port should never hear a BPDU, so BPDU guard shuts the port at once, err-disabled.
    send: [{from: pc1, to: sw2, label: BPDU, color: "#c92a2a", drop: "BPDU guard"}]
    links: {sw2:pc1: down}
    ports: {sw2:pc1: {text: err-disabled, tone: bad}}
  - caption: The lab switch runs spanning tree legitimately, so its ordinary BPDUs are fine. Then someone sets its priority to 0, and its BPDUs claim to be a better root than sw1.
    send:
      - {from: lab, to: sw2, label: "BPDU · root lab", color: "#1c7ed6"}
      - {from: lab, to: sw2, label: "BPDU · priority 0", color: "#c92a2a", at: 1.2, drop: "root guard"}
  - caption: Root guard ignores the superior BPDU and blocks the port, root-inconsistent, so the root stays sw1. Unlike BPDU guard it recovers by itself once the superior BPDUs stop.
    links: {sw2:lab: blocked}
    ports: {sw2:lab: {text: root-inconsistent, tone: bad}}
```

```quiz
question: "Why does the port facing the lab switch get root guard and not BPDU guard?"
choices:
  - text: "The lab switch legitimately sends BPDUs; root guard allows them and only blocks the port if it claims to be root"
    correct: true
    why: "BPDU guard would shut the port on the first ordinary BPDU. Root guard lets the lab switch take part in spanning tree but never take over the root role."
  - text: "BPDU guard only works on ports with a PC"
    why: "BPDU guard works on any port. It's simply the wrong tool where BPDUs are expected, because it would shut the port at once."
  - text: "Root guard also stops loops inside the lab"
    why: "Root guard protects the root role. Loops inside the lab are the lab switch's own spanning tree's job."
```

```quiz
question: "A fibre uplink's receive side fails, so sw3 stops hearing BPDUs on its Alternate port while the link still looks up. What does loop guard do?"
choices:
  - text: "Keeps the port blocked (loop-inconsistent) instead of letting it become Designated and forward"
    correct: true
    why: "Missing BPDUs on a non-designated port might mean a one-way failure, not a vanished neighbour. Forwarding would then create a loop, so loop guard holds the port blocked until BPDUs return."
  - text: "Shuts the port down as err-disabled, like BPDU guard"
    why: "Loop guard doesn't disable the port. It keeps it in a blocked state and recovers by itself when BPDUs arrive again."
  - text: "Moves the port to Forwarding faster, to restore service"
    why: "That's exactly the dangerous behaviour loop guard prevents. Without it, the port would forward after the BPDU timed out and close a loop."
```

### Per-VLAN vs Multiple Spanning Tree (a quick map)

Classic 802.1D and 802.1w build **one tree for all VLANs**, which means a blocked link carries no
VLANs at all. Cisco's proprietary **Per-VLAN Spanning Tree (PVST) / Rapid-PVST+** runs a separate
spanning tree per VLAN. Odd VLANs can then use one uplink and even VLANs another, at the cost of CPU
and BPDU chatter for every VLAN. The IEEE standard **MSTP (IEEE 802.1Q §13)** is the middle ground.
It maps hundreds of VLANs onto a small number of spanning tree instances (for example two instances
for two uplinks).

An MST **region** is a group of switches that agree on three things: a configuration name, a
revision number and the table that maps each VLAN to an instance. A BPDU doesn't carry the whole
table, only a digest of it, so two switches whose tables differ by a single VLAN see different
digests and end up in different regions.

Inside a region, **instance 0** (the Internal Spanning Tree, IST) always runs. Each further instance
(a Multiple Spanning Tree Instance, MSTI) gets its own root and its own port roles. Every VLAN follows
the tree of the instance it is mapped to. The instances don't send BPDUs of their own. Each switch
sends one BPDU per port, carrying the IST's information plus one short record per instance. At the
edge of a region only the IST's information goes out. So a switch outside sees the whole region as
one big bridge, and a port there forwards or blocks every VLAN together.

```show
title: Two MST instances share out the uplinks, until one switch's map differs
text: sw1 is the root of instance 1 (VLAN 10) and of instance 0; sw2 is the root of instance 2 (VLAN 20). Watch sw3's two uplinks.
simplifies: Slowed down, three switches; the BPDU's per-instance records are shown as one line, and the timers and the proposal/agreement handshake are left out.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: "root of 1"}
    sw2: {at: [420, 40], kind: switch, label: "root of 2"}
    sw3: {at: [250, 200], kind: switch}
    pc10: {at: [90, 300], kind: host, label: VLAN 10}
    pc20: {at: [410, 300], kind: host, label: VLAN 20}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc10, sw3-pc20]
tables:
  "VLAN map (every switch)":
    columns: [VLAN, instance]
    rows: [["10", "1"], ["20", "2"]]
  "sw3: uplinks":
    columns: [port, instance 1, instance 2]
    rows:
      - [to sw1, "?", "?"]
      - [to sw2, "?", "?"]
simulate:
  - caption: sw1 sends sw3 one BPDU. Besides the instance 0 information it names the region and carries a digest of its VLAN map, plus one record per instance. sw3's name, revision and digest match, so all three switches are one region.
    send:
      - from: sw1
        to: sw3
        label: MSTP BPDU
        color: "#1c7ed6"
        pdu: {proto: MSTP BPDU, Region name: campus, Revision: 1, VLAN map: digest (matches), Records: "MSTI 1, MSTI 2"}
        tag: [Region name, Revision, Records]
      - {from: sw2, to: sw3, label: MSTP BPDU, color: "#1c7ed6", at: 0.4}
  - caption: In instance 1, sw1 has the lowest priority and is the root. sw3's port to sw1 becomes its Root Port; its port to sw2 is Alternate and discards for instance 1, because sw2's port on that link is Designated.
    ports: {sw3:sw1: {text: "1 root", tone: ok}, sw3:sw2: {text: "1 alt", tone: warn}}
    tables: {"sw3: uplinks": {set: [[to sw1, root · fwd, "?"], [to sw2, alt · discard, "?"]]}}
  - caption: Instance 2 is a separate tree. sw2 has the lowest priority there, so sw3's port to sw2 is the Root Port, and the port to sw1 discards, for instance 2 only.
    ports: {sw3:sw1: {text: "1 root · 2 alt", tone: info}, sw3:sw2: {text: "1 alt · 2 root", tone: info}}
    tables: {"sw3: uplinks": {set: [[to sw1, root · fwd, alt · discard], [to sw2, alt · discard, root · fwd]]}}
  - caption: Each VLAN follows its own instance. pc10's frames in VLAN 10 go up to sw1, pc20's frames in VLAN 20 go up to sw2, so both uplinks carry traffic and neither sits idle.
    send:
      - {path: [pc10, sw3, sw1], label: VLAN 10, color: "#e8590c"}
      - {path: [pc20, sw3, sw2], label: VLAN 20, color: "#e8590c", at: 0.3}
  - caption: Someone adds VLAN 30 to instance 1 on sw3 only. Its digest no longer matches sw1's and sw2's, so sw3 is now a region of its own, and both uplinks become region boundaries.
    send: [{from: sw1, to: sw3, label: "BPDU · digest differs", color: "#c92a2a"}]
    tables: {"VLAN map (every switch)": {set: [["30", "1 on sw3 only"]]}}
    ports: {sw3:sw1: {text: boundary, tone: warn}, sw3:sw2: {text: boundary, tone: warn}}
  - caption: Across a boundary only instance 0 runs, and sw1 and sw2 look like one bridge to sw3. sw3 keeps one path to it, the port to sw1, the root of instance 0, and blocks the port to sw2 for every VLAN. VLAN 20 now crowds onto the sw1 uplink.
    links: {sw3:sw2: blocked}
    ports: {sw3:sw1: {text: "root · all", tone: ok}, sw3:sw2: {text: "alt · all", tone: bad}}
    tables: {"sw3: uplinks": {set: [[to sw1, root · fwd, root · fwd], [to sw2, alt · discard, alt · discard]]}}
    send: [{path: [pc20, sw3, sw1], label: VLAN 20, color: "#e8590c", at: 0.4}]
```

```quiz
question: "sw3 has the same region name and revision as its neighbours, but one more VLAN in its VLAN map. What happens?"
choices:
  - text: "Its digest differs, so it forms a region of its own and its uplinks become region boundaries"
    correct: true
    why: "The BPDU carries only a digest of the VLAN map. Any difference in the map changes the digest, and switches that disagree on name, revision or map are in different regions."
  - text: "Nothing: only the region name has to match"
    why: "All three have to match: the name, the revision number and the VLAN-to-instance map."
  - text: "sw3 sends one BPDU per instance to repair the mismatch"
    why: "MSTP never sends a BPDU per instance. Each switch sends one BPDU per port with a record per instance, and none of those records cross a region boundary."
```

## Seen in a running lab

In `switching-spanning-tree-root`, three Linux bridges run classic 802.1D spanning tree in a
triangle, like the worked example. Before any priority is changed, the root is whichever bridge has
the lowest MAC address. `brctl showstp` on each switch shows the election's result: the designated
root, this bridge's own ID, the root path cost and each port's state.

The links are sw1 `eth1` to sw2 `eth1`, sw1 `eth2` to sw3 `eth1`, and sw2 `eth2` to sw3 `eth2`; each
switch's `eth3` (where it has one) goes to a PC. Captured 30 seconds after the start, trimmed to the
election's lines:

```text
sw3# brctl showstp br0
br0
 bridge id		8000.020000000b01
 designated root	8000.020000000b01
 root port		   0			path cost		   0
...
eth1 (1)
 port id		8001			state		     forwarding
 designated bridge	8000.020000000b01	...
eth2 (2)
 port id		8002			state		     forwarding
 designated bridge	8000.020000000b01	...

sw2# brctl showstp br0
br0
 bridge id		8000.020000000b02
 designated root	8000.020000000b01
 root port		   2			path cost		   2
...
eth1 (1)
 port id		8001			state		     forwarding
 designated bridge	8000.020000000b02	...
eth2 (2)
 port id		8002			state		     forwarding
 designated bridge	8000.020000000b01	...

sw1# brctl showstp br0
br0
 bridge id		8000.020000000b03
 designated root	8000.020000000b01
 root port		   2			path cost		   2
...
eth1 (1)
 port id		8001			state		       blocking
 designated bridge	8000.020000000b02	...
eth2 (2)
 port id		8002			state		     forwarding
 designated bridge	8000.020000000b01	...
```

A bridge ID is the priority in hex (`8000` = 32768, the default) followed by the MAC address. All
three switches share the default priority, so the MAC decides. sw3's `02:00:00:00:0b:01` is the
lowest, and every switch names `8000.020000000b01` as the designated root. sw3 reports root port 0
and path cost 0 because it is the root.

sw1 and sw2 each reach it directly over their `eth2`: root port 2, root path cost 2. That is one
link, and every port in this lab has a path cost of 2, as the full per-port lines show. On the
sw1–sw2 link both offer the same cost 2 to the root, so the lower bridge ID wins. sw2 (`...0b02`)
is the designated bridge there. That is why sw1's `eth1` lists sw2 as its designated bridge and is
`blocking`.

Compare the three outputs with the four tie-break steps: every switch reports the same designated
root, the root reports a path cost of 0, and exactly one port in the triangle is blocking.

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

   Put **Root guard** on the lab switch port. It allows normal BPDUs, so the lab switch can
   participate in STP, but blocks the port if the lab switch ever claims to be the root. Put **Edge
   port + BPDU guard** on the receptionist's PC port. A PC should never send BPDUs, so any BPDU means
   an unauthorised switch was plugged in, and the port should shut immediately.

   </details>

## Where you'll see this

- `switching-spanning-tree-root`: watching a simulated broadcast storm, reading live BPDUs, and
  setting bridge priorities to elect a core root and backup root.
- `switching-spanning-tree-costs`: adjusting port path cost, pulling a cable to measure classic
  30-second STP failover, and stepping through an RSTP proposal/agreement failover simulation.
- `switching-spanning-tree-guards`: testing BPDU guard against a rogue bridge and root guard
  against a priority-0 lab switch.

## Reference

- [IEEE 802.1 working group, 802.1Q clause 14 BPDU encoding (aq-seaman-merged-bpdu-encoding-0509), §14.2.7, §14.3](https://www.ieee802.org/1/files/public/docs2009/aq-seaman-merged-bpdu-encoding-0509.pdf): Port Identifier 4 + 12 bits; BPDU types `0x00`, `0x80`, `0x02` (BPDU fields)
- [IEEE 802.1 working group, 802.1Q clause 13 text (aq-seaman-merged-spanning-tree-protocols-1108), Table 13-5](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): Migrate Time 3 s; shared-media and edge-port behaviour; edge ports cause no topology change (Going deeper: RSTP falls back)
- [Linux kernel `net/bridge/br_stp.c` and `br_stp_bpdu.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp.c): the 4-byte TCN sent every hello time, topology change held for max age + forward delay (Going deeper: topology change)
- [Cisco, Understand the Multiple Spanning Tree Protocol (802.1s)](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24248-147.html): region = name, revision and VLAN-to-instance map, only a digest of the map in the BPDU; one BPDU per port with one M-record per MSTI; IST is instance 0; only IST BPDUs at a region boundary, where the region looks like one bridge and a boundary port blocks or forwards all VLANs (Per-VLAN vs Multiple Spanning Tree)
- [Linux kernel: Ethernet bridging, user space STP helper](https://docs.kernel.org/networking/bridge.html): the kernel runs classic STP; RSTP and MSTP come from a user-space daemon (Going deeper: RSTP falls back)
