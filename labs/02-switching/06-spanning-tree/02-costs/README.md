# Port roles, path cost and convergence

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

In `switching-spanning-tree-root`, you saw how switches elect a single Root Bridge using 8-byte
Bridge IDs carried in Bridge Protocol Data Units (BPDUs) (see `switching-reading-spanning-tree` for
the full algorithm and BPDU layout). This lab covers what happens *after* the root is elected: how
every port chooses its role, how path costs steer traffic, why classic 802.1D takes 30–50 seconds
to converge, and how Rapid Spanning Tree Protocol (RSTP) shrinks that to under a second.

**The 4-step BPDU tie-break.** Whenever a switch compares two candidate paths to the root, it
applies four rules in strict order (Institute of Electrical and Electronics Engineers (IEEE)
802.1D-2004 §17.6):

1. **Lowest Root Bridge ID** (elects the Root Bridge).
2. **Lowest cumulative Root Path Cost** (adds each port's cost along the way to the root).
3. **Lowest Sender Bridge ID** (breaks equal-cost ties on a link, like `sw2` vs `sw3` here).
4. **Lowest Sender Port ID** (breaks ties when two parallel cables join the same pair of switches).

**Short vs long path cost tables.** Classic 802.1D-1998 (which the Linux kernel bridge uses) defines
16-bit *short* costs: 10 Mbit/s = `100`, 100 Mbit/s = `19`, 1 Gbit/s = `4`, 10 Gbit/s = `2`.
Because 10 Gbit/s and 100 Gbit/s both hit the floor of `2`, IEEE 802.1D-2004 Table 17-3 introduced
32-bit *long* costs (100 Mbit/s = `200,000`, 1 Gbit/s = `20,000`, 10 Gbit/s = `2,000`, 100 Gbit/s
= `200`). All switches in a domain must use the same cost table or traffic will detour over slow
links.

**Classic 802.1D states and the 30–50 s convergence penalty.** To guarantee no temporary loop forms
while topology changes propagate, classic STP forces a newly unblocked port to wait **15 seconds in
Listening** (BPDUs only, no MAC learning, no forwarding) plus **15 seconds in Learning** (populates
the Media Access Control (MAC) table, still no forwarding) before entering **Forwarding**. A direct
link failure costs **30 seconds**; an indirect failure (BPDUs stop arriving without carrier drop)
waits **20 seconds of Max Age** first, totalling **50 seconds**.

**RSTP (802.1w / 802.1D-2004 §17).** RSTP collapses Disabled, Blocking and Listening into one
**Discarding** state (leaving Discarding, Learning, Forwarding) and adds an explicit **Alternate**
role for a known backup path to the root. When a Root Port fails, an Alternate port moves straight
to Root Port and **Forwarding immediately**. When a new link comes up, switches exchange
**Proposal** and **Agreement** BPDUs — syncing (blocking) downstream non-edge ports first so no
loop can form — and transition to Forwarding in milliseconds. Finally, RSTP detects a silent
neighbour in **3× Hello Time (6 seconds)** and flushes stale MACs immediately via the **Topology
Change** flag.

```mermaid
stateDiagram-v2
  [*] --> Discarding: link up (Alternate, Backup, or Disabled)
  Discarding --> Forwarding: Root or Designated + Proposal/Agreement (or Alternate → Root)
  Discarding --> Learning: timer fallback (non-RSTP neighbour)
  Learning --> Forwarding: Forward Delay (15 s)
  Forwarding --> Discarding: role lost (becomes Alternate/Backup) or link down
  Learning --> Discarding: role lost or link down
```

## Before you start

- `switching-spanning-tree-root`: the bridge ID and the root election.

## Three roles

Once the root is chosen, every port gets one of three roles in Spanning Tree Protocol (STP):

| Role | Where | Rule | State |
|---|---|---|---|
| **Root port** | one per switch, except the root | the port with the cheapest path to the root | forwarding |
| **Designated port** | one per link | the end of the link closer to the root; it sends the bridge protocol data units (BPDUs) | forwarding |
| **Blocked** (alternate) | the rest | neither of the above | blocking |

"Cheapest" adds up the **path cost** of every port on the way to the root. Each port's cost comes
from its speed (802.1D-1998: 10 Gbit/s = 2, 1 Gbit/s = 4, 100 Mbit/s = 19). Ties go to the lower
bridge ID, then the lower port number.

On the sw2–sw3 link both ends are 2 away from the root. `sw2` has the lower bridge ID (`2000…`
beats `8000…`), so `sw2` eth2 is designated and `sw3` eth2 is blocked. Check it:

```bash on:sw3
brctl showstp br0
```

```vendors
junos:
  cmd: show spanning-tree interface
  doc: https://www.juniper.net/documentation/us/en/software/junos/stp-l2/topics/topic-map/spanning-tree-monitoring-troubleshooting.html
```

Each port block lists the `designated bridge`: on `sw3` eth2 it's `sw2` (`2000.020000000b02`), not
`sw3` itself. That's how you read "this end isn't designated". In `brctl showstp br0`, check four
per-port fields together: `state` (`forwarding`, `blocking`, `listening`, `learning`), `path cost`
(that port's own cost), `designated bridge` (which switch won the designated role on this link),
and `designated cost` (the designated bridge's cost to the root).

**Predict.** Give `sw3` eth1 the cost of a 100 Mbit/s link, 19. Which port becomes `sw3`'s root
port, and which cable gets blocked?

**Task 1.** Set the cost of `sw3`'s port to `sw1`:

```bash on:sw3
bridge link set dev eth1 cost 19
bridge link show
```

### What happened

`sw3` now compares two paths to the root: straight up eth1 for 19, or through `sw2` for 2 + 2 = 4.
The cheaper one wins, so eth2 becomes the root port and eth1 is blocked at once. eth2 didn't
forward at once: it went *listening*, then *learning*, 15 seconds each, before *forwarding*. Check
the cost: `brctl showstp br0` on `sw3` shows `root port 2`, `path cost 4`.

## Waiting to be sure

A blocked port can't start forwarding the moment it's needed. Other switches may still hold old
information, and forwarding too early could make a loop for a few seconds. So classic STP waits:

```mermaid
stateDiagram-v2
  [*] --> Blocking
  Blocking --> Listening: becomes root or designated
  Listening --> Learning: 15 s (forward delay)
  Learning --> Forwarding: 15 s, MAC table filled
  Forwarding --> Blocking: role lost
```

In *listening* the port takes part in STP but drops user frames. In *learning* it fills the Media
Access Control (MAC) table, so it won't flood everything when it starts. If a switch stops hearing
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

### How Rapid STP gets this under a second

Thirty seconds was acceptable in 1990; it isn't for a voice call.

**Rapid Spanning Tree Protocol
(RSTP)**, 802.1w (now part of 802.1D-2004), keeps the same roles but replaces the timers with a
handshake. A blocked port that is a known backup path, an *alternate port*, becomes the root port
and forwards as soon as the root port fails, with no waiting.

The switch then sends a **topology
change** in its BPDUs, so every switch flushes the MAC addresses it learned on the old path. (For a
port that has to become *designated*, RSTP uses a **proposal**, answered by an **agreement** once
the neighbour has made its own side safe.) The Linux bridge only runs classic STP, so this card is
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
  - caption: sw3 answers with an agreement. Both ends of the sw2–sw3 link forward straight away. The tree is back in well under a second.
    send:
      - {from: sw3, to: sw2, label: "BPDU: agreement", color: "#1c7ed6"}
    links: {sw3:eth2: up}
    ports:
      sw2:eth2: {text: "desg · fwd", tone: ok}
      sw3:eth2: {text: "root · fwd", tone: ok}
    tables: {"sw3: ports": {set: [[eth2, root, forwarding, 4]]}}
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-spanning-tree-costs
```

## Security lens

- A blocked port is your only protection against a loop. Anything that stops it hearing BPDUs (a
  cable that fails in one direction, a filter that drops them) makes it forward, and the storm from
  `switching-spanning-tree-root` follows.
- Notice it: a port that should be blocked shows `forwarding`, and MAC addresses flap between ports
  in `bridge fdb show`.
- Stop it: loop guard on blocked ports (next lab) and a unidirectional-link check on fibre.

## Further consideration

1. Every link here looks like 10 Gbit/s to the bridge, so you had to set the cost by hand. What goes
   wrong if two switches use different cost tables (short 802.1D-1998 costs vs the long 2004 ones)?
2. Lowering forward delay to 4 seconds would make classic STP converge in 8. Why is that risky in a
   large network, and what does RSTP do instead?

## Reference

- [IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/): port roles, path cost, and
  RSTP (§17)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge link set dev … cost`
- [Linux kernel: Ethernet bridging](https://docs.kernel.org/networking/bridge.html): the kernel runs
  802.1D STP; RSTP needs a user-space daemon
