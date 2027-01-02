# Port roles, path cost and convergence

## Introduction

**The problem.** Once the switches have elected a root bridge, every other port still has to pick
a role: the best way toward the root, the port that serves a cable, or a blocked spare. Spanning
tree chooses by **path cost**, which comes from link speed, so a switch that can't see a cable's
real speed may send traffic the slow way. And when a cable breaks, classic spanning tree makes a
spare port wait 30 seconds, or 50 when the failure is indirect, before it forwards
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/12014-18.pdf)).

**Where it came from.** `switching-spanning-tree-root` told spanning tree's story, from Radia
Perlman's 1985 algorithm to the 802.1D standard. The waits were cut by an amendment: the Rapid
Spanning Tree Protocol (RSTP), 802.1w, later incorporated into 802.1D-2004
([Institute of Electrical and Electronics Engineers (IEEE) 802.1w project page](https://www.ieee802.org/1/pages/802.1w.html)),
which replaces the timers with a handshake between neighbors.

**Where this lab fits.** This is the second of three spanning tree labs. After
`switching-spanning-tree-root` elected the root, you work out how each port got its role, tell
spanning tree about a slow cable, and break a cable on purpose. `switching-spanning-tree-guards`
then protects the edges of the tree.

## Before you start

- `switching-spanning-tree-root`: the bridge ID (a priority, then a Media Access Control (MAC) address, lower wins), the root
  election, and why a loop needs a blocked port.

## Scenario

`sw1` is now the root and `sw2` the backup. The cable between the floors, sw2–sw3, is blocked. Then
facilities tell you the sw1–sw3 cable is old and runs at only 100 Mbit/s, while the other two are
10 Gbit/s. The Linux bridges can't see that (all three links look like 10 Gbit/s to them), so the
slow cable carries floor 3's traffic. In this lab you work out how each port got its role, tell
spanning tree about the slow cable, and then break a cable on purpose.

| Link | Speed | Cost now |
|---|---|---|
| sw1–sw2 | 10 Gbit/s | 2 |
| sw2–sw3 | 10 Gbit/s | 2 |
| sw1–sw3 | really 100 Mbit/s | 2 |

## Concepts for this lab

In `switching-spanning-tree-root` the switches elected a root by comparing Bridge IDs carried in
Bridge Protocol Data Units (BPDUs). This lab is about what happens next: how every port chooses its
role, how path costs steer traffic, and how long a failure takes to recover from. For the full
algorithm and the BPDU layout, see `switching-reading-spanning-tree`.

**Breaking ties: four questions in order.** A switch often hears two paths to the root and must
pick one. It asks four questions in strict order and stops at the first difference. Lower wins each
time (Institute of Electrical and Electronics Engineers (IEEE) 802.1Q, clause 13, priority vector comparison, [§13.10](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf)):

1. **Lowest Root Bridge ID.** This is what elects the Root Bridge.
2. **Lowest cumulative Root Path Cost.** The cost of each port on the way to the root, added up.
3. **Lowest Sender Bridge ID.** This breaks equal-cost ties on a link, like `sw2` against `sw3`
   here.
4. **Lowest Sender Port ID.** This breaks ties when two parallel cables join the same pair of
   switches.

**Path cost comes from link speed.** A faster link costs less. There are two cost tables:

| Speed | *Short* cost (802.1D-1998 Table 8-5, 16-bit) | *Long* cost (802.1t, 802.1Q Table 13-4, 32-bit) |
|---|---|---|
| 10 Mbit/s | `100` | (not used here) |
| 100 Mbit/s | `19` | `200,000` |
| 1 Gbit/s | `4` | `20,000` |
| 10 Gbit/s | `2` | `2,000` |
| 100 Gbit/s | not defined (the table ends at 10 Gbit/s, which is `2`) | `200` |

The Linux bridge sets its own defaults from the link speed, close to the short table but not the same:
1 Gbit/s gets 5 rather than 4, and speeds above 10 Gbit/s get 1
([net/bridge/br_if.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_if.c)). The long table exists because the short one ran
out of room: it ends at 10 Gbit/s, where the cost is already `2`.

Cisco's short method is its default, with long costs as the alternative ([Cisco](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/lan-wan/b-lan-wan/m_lsw-span-tree-prot.html)). In this lab you set the costs by hand.

**Why classic STP is slow.** Spanning Tree Protocol (STP) avoids a temporary loop while news of a
change spreads, so classic 802.1D makes a newly unblocked port wait in two states, with the default
timers, before it enters **Forwarding**
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html)):

| State | Default wait | What the port does |
|---|---|---|
| **Listening** | 15 seconds | BPDUs only: no Media Access Control (MAC) learning, no forwarding |
| **Learning** | 15 seconds | fills the MAC table; still no forwarding |

A direct link failure therefore costs **30 seconds**. An indirect failure, where BPDUs stop arriving
without the carrier dropping, first waits **20 seconds of Max Age**: **50 seconds** in all
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/12014-18.pdf)).

**How Rapid STP removes the waits.** Rapid Spanning Tree Protocol (RSTP) is 802.1w, later
incorporated into 802.1D-2004 and then 802.1Q ([IEEE](https://www.ieee802.org/1/pages/802.1w.html)). Cisco's description shows three changes
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)):

- **Fewer states.** Disabled, Blocking and Listening collapse into one **Discarding** state. That
  leaves Discarding, Learning and Forwarding.
- **A ready backup.** A new **Alternate** role marks a known backup path to the root. When a Root
  Port fails, the Alternate port moves straight to Root Port and **forwards immediately**.
- **A handshake instead of a timer.** When a new link comes up, the switches exchange **Proposal**
  and **Agreement** BPDUs. First each
  switch syncs: it blocks its downstream non-edge ports, so no loop can form. (An edge port leads to a
  single PC; the next lab covers them.) The port then forwards as soon as the handshake completes, with no timer. How long
  that takes in practice depends on how fast each switch detects the failure and processes BPDUs,
  which varies by platform.

RSTP also detects a silent neighbor in **3× Hello Time (6 seconds)**, and flushes stale MAC
addresses at once with the **Topology Change** flag.

```mermaid
stateDiagram-v2
  [*] --> Discarding: link up (Alternate, Backup, or Disabled)
  Discarding --> Forwarding: Root or Designated + Proposal/Agreement (or Alternate → Root)
  Discarding --> Learning: timer fallback (non-RSTP neighbor)
  Learning --> Forwarding: Forward Delay (15 s)
  Forwarding --> Discarding: role lost (becomes Alternate/Backup) or link down
  Learning --> Discarding: role lost or link down
```

## Three roles

Once the root is chosen, every port gets one of three roles in STP:

| Role | Where | Rule | State |
|---|---|---|---|
| **Root port** | one per switch, except the root | the port with the cheapest path to the root | forwarding |
| **Designated port** | one per link | the end of the link closer to the root; it sends the BPDUs | forwarding |
| **Blocked** (alternate) | the rest | neither of the above | blocking |

"Cheapest" adds up the **path cost** of every port on the way to the root. Each port's cost comes
from its speed (802.1D-1998 recommends 10 Gbit/s = 2, 1 Gbit/s = 4, 100 Mbit/s = 19). Ties go to the lower
bridge ID, then the lower port number.

On the sw2–sw3 link both ends are 2 away from the root. `sw2` has the lower bridge ID (`2000…`
beats `8000…`), so `sw2` eth2 is designated and `sw3` eth2 is blocked. Check it:

```bash on:sw3
brctl showstp br0
```

```vendors
junos:
  cmd: show spanning-tree interface
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/stp-l2/topics/topic-map/spanning-tree-monitoring-troubleshooting.html
```

Each port block lists the `designated bridge`: on `sw3` eth2 it's `sw2` (`2000.020000000b02`), not
`sw3` itself. That's how you read "this end isn't designated". In `brctl showstp br0`, read four
per-port fields together:

- `state`: `forwarding`, `blocking`, `listening` or `learning`.
- `path cost`: that port's own cost.
- `designated bridge`: which switch won the designated role on this link.
- `designated cost`: the designated bridge's cost to the root.

<details class="deeper"><summary>Going deeper: how a switch really compares BPDUs (priority vectors)</summary>

The 802.1Q clause 13 text describes the election as a comparison of **priority vectors**: five numbers compared
left to right, lower wins at the first difference.

| # | Component | From |
|---|---|---|
| 1 | Root Bridge ID | the BPDU |
| 2 | Root Path Cost | the BPDU's cost **plus this port's own cost** |
| 3 | Designated (sender) Bridge ID | the BPDU |
| 4 | Designated (sender) Port ID | the BPDU |
| 5 | Receiving Port ID | this switch's own port |

The fifth component only matters when one switch hears identical BPDUs on two ports, for example
two cables to the same neighbor, or a hub.

Worked through on `sw3` after Task 1. Its eth1 hears `sw1`'s BPDU: root `1000.…0b03`, cost 0, sender
`1000.…0b03`. Adding eth1's new cost gives `{1000.…0b03, 19, 1000.…0b03, 80xx, eth1}`.

Its eth2 hears
`sw2`'s BPDU: same root, cost 2, sender `2000.…0b02`; adding eth2's cost of 2 gives
`{1000.…0b03, 4, 2000.…0b02, 80xx, eth2}`.

Component 1 ties; component 2, 4 against 19, decides, so
eth2 wins. The sender bridge ID never gets a look in.

Note where the cost is added: on the **receiving** port, as the BPDU comes in. A switch advertises
its own root path cost, and each neighbor adds the cost of the port it heard it on. That's why
Task 1 changes a port on `sw3`, not on `sw1`: costs only matter on the side that receives.

Here is the BPDU `sw3`'s eth2 hears from `sw2`, as the Linux bridge builds it: 35 bytes, carried in
an 802.2 Logical Link Control (LLC) frame to the spanning-tree multicast address
(`br_send_config_bpdu()` in the kernel's `net/bridge/br_stp_bpdu.c`):

```figure
type: header
title: The Configuration BPDU sw2 sends to sw3 on their shared link
note: "Byte layout from the Linux bridge's br_send_config_bpdu(), which follows IEEE 802.1D-1998."
fields:
  - {name: Protocol Identifier, short: Protocol ID, bits: 16, value: 0}
  - {name: Protocol Version, short: Version, bits: 8, value: 0, about: "classic 802.1D"}
  - {name: BPDU Type, short: Type, bits: 8, value: "0x00 (Configuration)", about: "0x80 would be a Topology Change Notification"}
  - {name: Flags, bits: 8, about: "0x01 topology change, 0x80 topology change acknowledgment"}
  - {name: Root Bridge ID, short: Root ID, bytes: 8, value: "1000.…0b03", about: "2-byte priority, then the root's MAC address"}
  - {name: Root Path Cost, bits: 32, value: 2, highlight: true, about: "sw2's own cost to the root; sw3 adds eth2's cost on arrival"}
  - {name: Bridge ID, bytes: 8, value: "2000.…0b02", about: "the sender, sw2"}
  - {name: Port ID, bits: 16, value: "80xx", about: "1-byte port priority, then the port number"}
  - {name: Message Age, bits: 16, about: "how old the root's information is"}
  - {name: Max Age, bits: 16, value: "5120 (20 s)", about: "timers count 1/256 of a second"}
  - {name: Hello Time, bits: 16, value: "512 (2 s)"}
  - {name: Forward Delay, bits: 16, value: "3840 (15 s)"}
```

The Root Path Cost field is 4 bytes, but the classic Linux bridge only accepts port costs from 1 to
65,535 (`BR_MIN_PATH_COST` and `BR_MAX_PATH_COST` in `net/bridge/br_private_stp.h`). The timers are
counted in 1/256 s on the wire (`STP_HZ` 256), and the values shown are the kernel's defaults of
20, 2 and 15 seconds (`br_dev_setup()` in `net/bridge/br_device.c`).

</details>

**Predict.** Give `sw3` eth1 the cost of a 100 Mbit/s link, 19. Which port becomes `sw3`'s root
port, and which cable gets blocked?

**Task 1.** Set the cost of `sw3`'s port to `sw1`:

```bash on:sw3
bridge link set dev eth1 cost 19
bridge link show
```

### What happened

`sw3` now compares two paths to the root: straight up eth1 for 19, or through `sw2` for 2 + 2 = 4.
The cheaper one wins, so eth2 becomes the root port and eth1 is blocked at once.

eth2 didn't
forward at once: it went *listening*, then *learning*, 15 seconds each, before *forwarding*. Check
the cost: `brctl showstp br0` on `sw3` shows `root port 2`, `path cost 4`.

Step through sw3's decision with both paths' costs in a table.

```show
title: A slow cable moves sw3's root port
text: Simulated. sw1 is root; sw3's eth1 now costs 19, the cost of a 100 Mbit/s link.
start:
  ports:
    sw3:eth1: {text: "root · fwd", tone: ok}
    sw3:eth2: {text: blocking, tone: warn}
    sw2:eth2: {text: "desig · fwd", tone: ok}
  links: {sw3:eth2: blocked}
tables:
  "sw3: paths to the root":
    columns: [port, path, cost]
    rows:
      - [eth1, "direct to sw1", "2"]
      - [eth2, "through sw2", "2 + 2 = 4"]
simulate:
  - caption: sw1 sends BPDUs with Root Path Cost 0 to sw3, and sw2 sends BPDUs with cost 2. sw3 adds its own port cost to each.
    send:
      - {from: sw1, to: sw3, label: "BPDU cost 0", color: "#1c7ed6"}
      - {from: sw2, to: sw3, label: "BPDU cost 2", color: "#1c7ed6"}
  - caption: Task 1 raises eth1's cost to 19. Now the direct path costs 19 and the path through sw2 costs 4, so eth2 becomes sw3's root port and eth1 is blocked at once.
    tables: {"sw3: paths to the root": {set: [[eth1, "direct to sw1", "19"]]}}
    ports:
      sw3:eth1: {text: blocking, tone: warn}
      sw3:eth2: {text: "root · listening", tone: warn}
    links: {sw3:eth1: blocked}
  - caption: eth2 may not forward yet. It listens for 15 seconds, then learns for 15, and only then forwards. On the sw1–sw3 link sw1 stays designated, since it is the root.
    ports: {sw3:eth2: {text: "root · learning", tone: warn}}
  - caption: Thirty seconds after the change, eth2 forwards. pc1's traffic toward the core now goes through sw2.
    links: {sw3:eth2: up}
    ports: {sw3:eth2: {text: "root · fwd", tone: ok}}
    send: [{path: [pc1, sw3, sw2, sw1], label: "pc1's traffic", color: "#e8590c"}]
```

```quiz
question: "On the sw2–sw3 link both ends are 2 from the root. Why is sw2's end designated?"
choices:
  - text: "Costs tie, so the lower Bridge ID wins, and sw2's 2000.…0b02 beats sw3's 8000.…0b01"
    correct: true
    why: "After cost, spanning tree compares the sender's Bridge ID. Priority comes first in that ID, so sw2's 8192 wins even though sw3's MAC is lower."
  - text: "sw3 has the lower MAC address, so its end should be designated; this is a bug"
    why: "The MAC is only the second half of the Bridge ID. Priority is compared first, and sw2's priority is lower."
  - text: "The designated port is always on the switch with more ports"
    why: "Port count plays no part. The rules are cost to the root, then Bridge ID, then port ID."
```

```quiz
question: "After Task 1, what is sw3's root path cost, and through which port?"
choices:
  - text: "4, through eth2 (2 to sw2, plus 2 from sw2 to sw1)"
    correct: true
    why: "sw3 adds its own eth2 cost, 2, to the cost of 2 that sw2 advertises. 4 beats the 19 of its direct link."
  - text: "19, through eth1, because the direct link is always preferred"
    why: "Spanning tree doesn't prefer direct links; it adds up costs. 19 is worse than 4."
  - text: "2, through eth1, because the cost change only affects sw1"
    why: "The cost is set on sw3's own eth1 port, and sw3 is the one that adds it up. That's why its choice changed."
```

## Waiting to be sure

Classic STP doesn't let a blocked port start forwarding the moment it's needed: other switches may
still hold old information, and forwarding too early could make a temporary loop. So it waits:

```mermaid
stateDiagram-v2
  [*] --> Blocking
  Blocking --> Listening: becomes root or designated
  Listening --> Learning: 15 s (forward delay)
  Learning --> Forwarding: 15 s, MAC table filled
  Forwarding --> Blocking: role lost
```

In *listening* the port takes part in STP but drops user frames. In *learning* it fills the MAC
table, so it won't flood everything when it starts.

If a switch stops hearing
BPDUs without a link going down, it first waits for the old information to expire: up to 20 seconds
(*max age*).

**Predict.** `pc2` (on `sw2`) talks to `pc1` (on `sw3`) over the sw2–sw3 link. Pull that cable.
How many pings out of 50 are lost?

Run **pc2 pings pc1 for 50 seconds** in **Tests**. A few seconds in, right-click the sw2–sw3 link and
choose **Take link down (pull the cable)**, or:

```console
labctl link switching-spanning-tree-costs sw2:eth2 down
```

```text
--- 192.168.1.11 ping statistics ---
50 packets transmitted, 20 received, +6 errors, 60% packet loss, time 50178ms
```

About 30 pings are lost: `sw3` saw its root port go down, picked eth1 straight away, and then
waited 15 + 15 seconds. Bring the link back up before you go on:

```console
labctl link switching-spanning-tree-costs sw2:eth2 up
```

Here is what you just measured, step by step: the 30 seconds in which pc2's pings were dropped.

```show
title: Classic STP's 30 seconds when the sw2–sw3 cable is pulled
text: "One real run after Task 1: sw3 reaches the root through eth2 (path cost 4); its eth1 (cost 19) is blocked."
simplifies: "From a run of this lab: bridge link show on sw3 once a second, pc2 pinging pc1 50 times. Times count from the pull."
start:
  ports:
    sw3:eth1: {text: blocking, tone: warn}
    sw3:eth2: {text: "root · fwd", tone: ok}
  links: {sw3:eth1: blocked}
tables:
  "sw3: eth1":
    columns: [time, state, pings]
    rows: [["before", blocking, "via sw2"]]
simulate:
  - caption: pc2's pings to pc1 cross the sw2–sw3 link.
    send: [{path: [pc2, sw2, sw3, pc1], label: ping, color: "#e8590c"}]
  - caption: You pull the cable. sw3 sees carrier drop on its root port, so it doesn't wait for max age. Its only other path is eth1, which becomes the root port, but classic STP sends it to listening first.
    links: {sw3:eth2: down}
    ports:
      sw3:eth2: {text: down, tone: muted}
      sw3:eth1: {text: "root · listening", tone: warn}
    tables: {"sw3: eth1": {set: [["0 s", listening, lost]]}}
  - caption: "sw3's once-a-second look showed listening for 15 seconds, then learning for 15 more. eth1 drops user frames the whole time, so the pings in those 30 seconds are lost."
    send: [{path: [pc2, sw2, sw1, sw3], label: ping, color: "#c92a2a", drop: "eth1 not forwarding"}]
    ports: {sw3:eth1: {text: "root · learning", tone: warn}}
    tables: {"sw3: eth1": {set: [["15 s", learning, lost]]}}
  - caption: "At 30 seconds eth1 forwards, and the pings go the long way round, through sw1. In this run 22 of the 50 pings came back: 28 lost."
    links: {sw3:eth1: up}
    ports: {sw3:eth1: {text: "root · fwd", tone: ok}}
    tables: {"sw3: eth1": {set: [["30 s", forwarding, "via sw1"]]}}
    send: [{path: [pc2, sw2, sw1, sw3, pc1], label: ping, color: "#2b8a3e"}]
```

### How Rapid STP skips the timers

**RSTP**, 802.1w (incorporated into 802.1D-2004), keeps the same roles but replaces the timers with a
handshake. A blocked port that is a known backup path, an *alternate port*, becomes the root port
and forwards as soon as the root port fails, with no waiting.

The switch then sends a **topology
change** in its BPDUs, so every switch flushes the MAC addresses it learned on the old path. (For a
port that has to become *designated*, RSTP uses a **proposal**, answered by an **agreement** once
the neighbor has made its own side safe.) The Linux bridge only runs classic STP, so this card is
simulated:

```show
title: RSTP when the sw2–sw3 cable fails, and when it comes back
text: Simulated. Linux bridges don't run RSTP. Step through it; the chips show each port's role and state.
start:
  ports:
    sw1:eth1: {text: "desg · fwd", tone: ok}
    sw1:eth2: {text: "desg · fwd", tone: ok}
    sw2:eth1: {text: "root · fwd", tone: ok}
    sw2:eth2: {text: "desg · fwd", tone: ok}
    sw3:eth1: {text: "alt · discard", tone: warn}
    sw3:eth2: {text: "root · fwd", tone: ok}
  links: {sw3:eth1: blocked}
tables:
  "sw3: ports":
    columns: [port, role, state, cost to root]
    rows:
      - [eth1, alternate, discarding, 19]
      - [eth2, root, forwarding, 4]
simulate:
  - caption: The sw2–sw3 cable fails. sw3 loses its root port.
    links: {sw3:eth2: down}
    ports:
      sw2:eth2: {text: down, tone: muted}
      sw3:eth2: {text: down, tone: muted}
    tables: {"sw3: ports": {set: [[eth2, disabled, discarding, "—"]]}}
  - caption: sw3 already has a backup path, its alternate port eth1. It becomes the root port and forwards at once, with no 30-second wait.
    links: {sw3:eth1: up}
    ports: {sw3:eth1: {text: "root · fwd", tone: ok}}
    tables: {"sw3: ports": {set: [[eth1, root, forwarding, 19]]}}
  - caption: sw3 sends a topology change (TC) towards the root, and sw1 passes it on. Each switch flushes the MAC addresses it learned on the old path.
    send:
      - {from: sw3, to: sw1, label: "BPDU: TC", color: "#2b8a3e"}
      - {from: sw1, to: sw2, label: "BPDU: TC", color: "#2b8a3e", at: 0.8}
  - caption: pc2's pings to pc1 now go the long way, through sw1.
    send:
      - {path: [pc2, sw2, sw1, sw3, pc1], label: ping, color: "#e8590c"}
      - {path: [pc1, sw3, sw1, sw2, pc2], label: reply, color: "#c2255c", at: 2.9}
  - caption: The cable is plugged back in. Both new ports start as designated and discarding, so no loop can form while they talk.
    links: {sw3:eth2: blocked}
    ports:
      sw2:eth2: {text: "desg · discard", tone: warn}
      sw3:eth2: {text: "desg · discard", tone: warn}
    tables: {"sw3: ports": {set: [[eth2, designated, discarding, "—"]]}}
  - caption: "sw2 sends a proposal: \"I'm designated here, 2 from the root.\" Through sw2, sw3 is 4 from the root instead of 19, so eth2 becomes sw3's root port."
    send:
      - {from: sw2, to: sw3, label: "BPDU: proposal", color: "#1c7ed6"}
    ports: {sw3:eth2: {text: "root · discard", tone: warn}}
    tables: {"sw3: ports": {set: [[eth2, root, discarding, 4]]}}
  - caption: Before it agrees, sw3 syncs. It puts eth1 back to alternate and discarding, so the new path can't close a loop.
    links: {sw3:eth1: blocked}
    ports: {sw3:eth1: {text: "alt · discard", tone: warn}}
    tables: {"sw3: ports": {set: [[eth1, alternate, discarding, 19]]}}
  - caption: sw3 answers with an agreement. Both ends of the sw2–sw3 link forward straight away, with no timer to wait out. How long the whole recovery takes depends on how fast each switch processes BPDUs.
    send:
      - {from: sw3, to: sw2, label: "BPDU: agreement", color: "#1c7ed6"}
    links: {sw3:eth2: up}
    ports:
      sw2:eth2: {text: "desg · fwd", tone: ok}
      sw3:eth2: {text: "root · fwd", tone: ok}
    tables: {"sw3: ports": {set: [[eth2, root, forwarding, 4]]}}
```

```quiz
question: "In your test about 30 of 50 pings were lost. Where did those 30 seconds go?"
choices:
  - text: "15 seconds listening and 15 learning on sw3's eth1 before it forwarded"
    correct: true
    why: "sw3 noticed the failure at once because the carrier dropped, but classic STP still makes a newly chosen port wait two forward-delay periods."
  - text: "20 seconds of max age, then 10 to forward"
    why: "Max age only applies when BPDUs stop without the link going down. Here sw3 saw its port go down and skipped that wait."
  - text: "The ARP caches had to expire first"
    why: "pc1 and pc2 kept their ARP entries; the MAC addresses didn't change. The frames were dropped by the port that wasn't forwarding yet."
```

```quiz
question: "With RSTP, sw3's alternate port eth1 forwards the moment eth2 fails. Why doesn't it need classic STP's listening and learning?"
choices:
  - text: "An alternate port is already a known, loop-free backup path to the root, so making it the root port can't create a loop"
    correct: true
    why: "RSTP worked out the backup role in advance. Swapping one path to the root for another keeps the tree a tree, so no waiting is needed."
  - text: "RSTP waits too, but only 1 second per state"
    why: "RSTP's alternate-port failover uses no timers at all. Its speed comes from roles and handshakes."
  - text: "Because the Linux bridge forwards faster"
    why: "The Linux bridge only runs classic STP; the RSTP card is simulated. The speed-up is in the protocol, not the hardware."
```

```quiz
question: "When the cable is plugged back in, why does sw3 put eth1 back to discarding before it sends its agreement?"
choices:
  - text: "That's the sync: eth2 is about to forward toward the root, and eth1 must not also forward or the triangle would be a loop again"
    correct: true
    why: "sw3 makes its side safe first, then agrees. Only then do both ends of the sw2–sw3 link forward, so no loop exists even for a moment."
  - text: "Because eth1 is the slower link and RSTP always blocks slow links"
    why: "Speed only matters through cost. eth1 blocks because eth2 is now the cheaper root port, and a switch has only one root port."
  - text: "To flush its MAC table"
    why: "MAC flushing is done by the topology change. The sync is about port states, to keep the tree loop-free."
```

<details class="deeper"><summary>Going deeper: why not just make the timers shorter?</summary>

Classic STP's 30 seconds are not padding. Cisco explains that the default timers are sized for a
network diameter of seven bridges, and that the Forward Delay must be long enough for the news of a
change to travel the tree before a port forwards
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html)).

You can lower them: Linux accepts a forward delay down to 2 s, and 802.1D-1998 gives a range of
4 to 30 s (Table 8-3). Shorter timers leave less time for news of a change to travel the tree,
and Cisco warns that an overloaded switch Central Processing Unit (CPU) can fail to process BPDUs at all
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html)).
RSTP replaces "wait long enough" with "ask the neighbor": the agreement arrives only when the far
side has made itself safe.

**The failure STP can't see.** Spanning tree assumes that if BPDUs stop arriving, the neighbor is
gone. A fiber that fails in one direction breaks that assumption: the blocked end stops hearing
BPDUs, waits Max Age, and starts forwarding into a link whose other end still forwards too. That's
a loop ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10596-84.html)). Loop guard (next lab) exists for this case.

</details>

## Summary

- Once the root is chosen, each other switch picks one root port, each link gets one designated port, and every port left over is blocked.
- Switches compare four things in strict order, lower first: root bridge ID, root path cost, sender bridge ID, sender port ID.
- A faster link costs less, and the cost is added on the receiving port. You set it by hand here because the virtual links all look like 10 Gbit/s.
- You raised one port's cost to 19, and that switch moved its root port to the path that adds up to 4.
- Classic STP makes a newly chosen port wait 15 seconds in Listening and 15 in Learning. You measured that as about 30 lost pings.
- If BPDUs stop without the link going down, up to 20 seconds of Max Age come first.
- RSTP keeps the same roles but uses a known alternate port at once, and a handshake instead of timers on a new link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Root port | a switch's port with the cheapest path to the root | Three roles |
| Designated port | the end of a link closer to the root; it sends the BPDUs | Three roles |
| Blocked port | a port that is neither root nor designated | Three roles |
| Root path cost | the port costs added up on the way to the root | Three roles |
| Priority vector | the five numbers a switch compares, left to right, to choose between BPDUs | Three roles |
| Listening | the first 15-second wait: BPDUs only, no learning or forwarding | Concepts for this lab |
| Learning | the second 15-second wait: the MAC table fills, still no forwarding | Concepts for this lab |
| Max Age | the 20 seconds a switch waits before old BPDU information expires | Waiting to be sure |
| Alternate port | in RSTP, a blocked port that is a known backup path to the root | How Rapid STP skips the timers |
| Topology change | the signal that makes switches flush MAC addresses learned on the old path | How Rapid STP skips the timers |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-spanning-tree-costs
```

## Security lens

- A blocked port is your only protection against a loop. Anything that stops it hearing BPDUs (a
  cable that fails in one direction, a filter that drops them) makes it forward, and the storm from
  `switching-spanning-tree-root` follows.
- Notice it: a port that should be blocked shows `forwarding`, and `bridge fdb show` entries move
  between ports.
- Stop it: loop guard on blocked ports (next lab) and a unidirectional-link check on fiber.

## Further consideration

1. Every link here looks like 10 Gbit/s to the bridge, so you had to set the cost by hand. What goes
   wrong if two switches use different cost tables (short 802.1D-1998 costs vs the long 802.1t ones)?
2. Lowering forward delay to 4 seconds would make classic STP converge in 8. Why is that risky in a
   large network, and what does RSTP do instead?

## Reference

- [Linux `net/bridge/br_stp_bpdu.c`, `br_send_config_bpdu()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp_bpdu.c): the 35-byte Configuration BPDU, flags, timers in 1/256 s (`STP_HZ`) (Going deeper: priority vectors)
- [Linux `net/bridge/br_private_stp.h`](https://github.com/torvalds/linux/blob/master/net/bridge/br_private_stp.h): BPDU types 0 and 0x80, port cost range 1–65,535 (Going deeper: priority vectors); `BR_MIN_FORWARD_DELAY` of 2 s (Going deeper: shorter timers)
- [Linux `net/bridge/br_device.c`, `br_dev_setup()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_device.c): default max age 20 s, hello 2 s, forward delay 15 s (Going deeper: priority vectors)
- [IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/): IEEE catalog page: approved February 2004, published June 2004 (RSTP incorporated)
- [IEEE Std 802.1D-1998, §8.10.2 Tables 8-3 and 8-5](https://profesores.elo.utfsm.cl/~agv/elo309/doc/802.1D-1998.pdf): short path costs 100, 19, 4 and 2 for 10 Mbit/s to 10 Gbit/s, range 1 to 65,535; forward delay range 4 to 30 s (Path cost comes from link speed; Going deeper: shorter timers)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge link set dev … cost`
- [Linux kernel: Ethernet bridging](https://docs.kernel.org/networking/bridge.html): the user-space bridge-stp helper that selects user-mode or kernel STP
- [IEEE 802.1 working group, 802.1Q clause 13 text (aq-seaman-merged-spanning-tree-protocols-1108), §13.10](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): port and root path priority vectors; the port path cost is added on the receiving port (Going deeper: priority vectors)
- [Cisco: Understand and Tune Spanning Tree Protocol Timers](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html): default timers sized for a diameter of seven bridges (Going deeper: shorter timers)
- [Linux net/bridge/br_if.c, port_cost()](https://github.com/torvalds/linux/blob/master/net/bridge/br_if.c): default port costs from link speed: 10 Mbit/s 100, 100 Mbit/s 19, 1 Gbit/s 5, 2.5 Gbit/s 4, 5 Gbit/s 3, 10 Gbit/s 2, above 10 Gbit/s 1 (Path cost comes from link speed)
- [IEEE 802.1Q clause 13 text, Table 13-4](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): the long (32-bit) costs, 200,000 for 100 Mbit/s down to 200 for 100 Gbit/s (Path cost comes from link speed)
- [Cisco: Configure Spanning Tree Protocol](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/lan-wan/b-lan-wan/m_lsw-span-tree-prot.html): the short method is the default; long costs for 10 and 100 Mbit/s (Path cost comes from link speed)
- [Cisco: Understanding Rapid Spanning Tree Protocol](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html): RSTP states, roles, proposal, agreement and sync (How Rapid STP removes the waits)
- [Cisco: Understand and Configure Backbone Fast on Catalyst Switches](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/12014-18.pdf): an indirect failure takes max age plus two forward delays, 50 s by default (Introduction; Why classic STP is slow)
- [Cisco: Spanning Tree Protocol problems and related design considerations](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html): CPU overload and BPDU processing (Going deeper: shorter timers)
- [Cisco: Loop guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10596-84.html): a non-designated port that stops receiving BPDUs can start forwarding and create a loop (Going deeper: shorter timers)
- [IEEE 802.1w project page](https://www.ieee802.org/1/pages/802.1w.html): RSTP incorporated into 802.1D-2004 (Introduction; How Rapid STP removes the waits)
