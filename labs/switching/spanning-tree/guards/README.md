# Edge ports, BPDU guard and root guard

## Introduction

**The problem.** Spanning tree trusts every Bridge Protocol Data Unit (BPDU), the message switches
use to agree on the tree. That trust is a risk at the edge of the network, where anyone can plug
something into a wall jack. A desk switch or a looped hub can start a loop, and a switch that
claims a better priority can take over as root and redraw the tree around itself. Meanwhile a port
that leads to a single PC can't form a loop at all, yet classic spanning tree makes it wait
30 seconds before it forwards.

**Where it came from.** `switching-spanning-tree-root` told spanning tree's story. The guards are
the switches' answer at the edge: edge ports (PortFast on Cisco) skip the wait, BPDU guard shuts a
host port the moment a BPDU arrives, and root guard lets a downstream switch take part without
ever becoming root. A fold in the last Part tells a real meltdown, at a Boston hospital in 2002.

**Where this lab fits.** This is the last of three spanning tree labs, after
`switching-spanning-tree-root` and `switching-spanning-tree-costs`. You protect a PC's port and a
lab switch's port on the running tree. The next topic, `switching-reading-lacp-lldp`, bundles cables
instead of blocking them.

## Before you start

- The root election lab, first in this series: the bridge ID, and how the lowest one becomes the root.
- `switching-spanning-tree-costs`: port roles, and the 30 seconds a port waits before forwarding.

## Scenario

The tree is where you want it: `sw1` is the root, `sw2` the backup, and the slow cable is blocked.
Two things are left at the edge of the local area network (LAN). `pc1` is a PC on `sw3`, and
nothing but a PC should ever be plugged into that port. `pc2` is Engineering's lab switch on `sw2`.
It runs Spanning Tree Protocol (STP) and is allowed to, but it must never become the root. In this lab you protect both
ports.

| Port | What's plugged in | Should it send Bridge Protocol Data Units (BPDUs)? | Should it ever be the way to the root? |
|---|---|---|---|
| `sw3` eth3 | `pc1`, a PC | never | no |
| `sw2` eth3 | `pc2`, a lab switch | yes | no |

## Concepts for this lab

The first two labs built a predictable tree. In `switching-spanning-tree-root` you put the root on
the core. In `switching-spanning-tree-costs` you measured classic 802.1D's 30-second failover
(default timers) and stepped through the timer-free Rapid Spanning Tree Protocol (RSTP) handshake.
This lab hardens the *edges* of the tree against three problems: slow host startup, accidental desk
switches, and rogue root elections. For the full background, see `switching-reading-spanning-tree`.

**Edge ports: let a PC in at once.** A port plugged into a single PC cannot form a loop. Yet classic
STP puts it through 30 seconds of Listening and Learning every time the link comes up. That is a long
wait for a host, for example one running Dynamic Host Configuration Protocol (DHCP) at boot
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10586-65.html)).

So you mark host-facing ports as **edge ports**
(`adminEdgePort` in Institute of Electrical and Electronics Engineers (IEEE) 802.1Q clause 13, as the AdminEdgePort parameter,
[§13.27.1](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf); PortFast on Cisco).

An edge port goes straight to **Forwarding** on link-up and
generates no Topology Change notifications when the link toggles. If a BPDU ever arrives on it, it
loses edge status at once and becomes a normal spanning tree port
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)).

**BPDU guard (`guard on`): shut the port.** Falling back to normal STP is not enough. Say someone
plugs an unauthorized switch, or a looped desk hub, into a wall jack. By the time STP settles, a
brief loop or a rogue bridge can already disrupt the floor.

**BPDU guard** shuts the port down
(`disabled` / err-disabled) the instant *any* BPDU arrives on an access port. On Linux the port stays down
until its link is bounced ([bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html)); on Cisco it stays down until an administrator
re-enables it or an automatic recovery timer fires ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10586-65.html)).

**Root guard (`root_block on`): allowed to talk, not to lead.** Some downstream ports *must* carry
BPDUs. A lab switch or a customer switch may legitimately run STP, and BPDU guard would break it.
**Root guard** lets normal, inferior BPDUs through.

Now say the downstream switch sends a
**superior** BPDU, such as priority `0`, to hijack the Root Bridge. The guarded port refuses to
become a Root Port, stops forwarding, and ignores the root claim, so the rest of the LAN never sees
it.

Unlike BPDU guard, root guard **recovers automatically** once the superior BPDUs stop
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10588-74.html)).

**Loop guard: for a fiber that fails in one direction.** On a switch-to-switch uplink, a blocked
(Alternate) port stays blocked only because it keeps hearing BPDUs from the designated end. If a
fiber strand breaks in one direction, those BPDUs stop and Max Age expires. The blocked port then
wrongly moves to Forwarding, and a broadcast storm follows.

**Loop guard** keeps the port blocked
(`loop-inconsistent`) whenever BPDUs vanish unexpectedly. It restores the port automatically when
BPDUs resume ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10596-84.html)).

| Guard | Where to put it | Trigger | Recovery |
|---|---|---|---|
| **Edge port** | Host access ports | Link up (bypasses 30 s wait) | Reverts to normal STP if BPDU arrives |
| **BPDU guard** | Host access ports | Any BPDU received | Manual bounce (or err-disable recovery timer) |
| **Root guard** | Downstream switch ports | Superior BPDU received | Automatic once superior BPDUs stop |
| **Loop guard** | Non-designated uplinks | BPDUs stop arriving on blocked/root port | Automatic once BPDUs return |

## Edge ports: a PC can't make a loop

A port facing a single PC can't be part of a loop, yet classic STP makes it wait through
listening and learning like any other. Try it:

**Predict.** Pull `pc1`'s cable and plug it back in. How long before `pc1` answers pings again?

Run **pc2 pings pc1 for 50 seconds**, then pull and restore the sw3–pc1 link (right-click it), or:

```console
labctl link switching-spanning-tree-guards pc1:eth1 down
labctl link switching-spanning-tree-guards pc1:eth1 up
```

Around 30 pings are lost after the cable comes back: `bridge link show` on `sw3` shows eth3 going
`listening`, then `learning`, then `forwarding`. A host that asks for an address with DHCP in those 30
seconds gets no reply, because the port isn't forwarding yet.

Switches fix this with an **edge port** (Cisco calls it PortFast): a port marked as facing a host
forwards as soon as the link comes up. bridge(8) lists no edge-port setting for the Linux bridge, so you can only see the
wait here, not the fix.

The risk: an edge port goes straight to forwarding because no other bridge is
expected on it ([802.1Q clause 13, §13.4](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf)), so if someone plugs a switch into it, a loop can form.

Here is the difference an edge port makes when pc1's cable comes back.

```show
title: The same cable, plugged in to a normal port and to an edge port
text: Simulated. The Linux bridge has no edge ports, so the last two steps show what a hardware switch would do.
tables:
  "sw3: eth3 after link-up":
    columns: [time, normal port, edge port]
    rows: []
simulate:
  - caption: pc1's cable is plugged back in. On a normal port sw3 treats eth3 like any other designated port, so it starts listening.
    ports: {sw3:eth3: {text: "desig · listening", tone: warn}}
    tables: {"sw3: eth3 after link-up": {set: [["0 s", listening, forwarding]]}}
  - caption: pc1 asks for an address at once with a DHCP Discover. The port isn't forwarding, so sw3 drops it. After 30 seconds of listening and learning a laptop may already have given up.
    send: [{from: pc1, to: sw3, label: DHCP Discover, color: "#c92a2a", drop: "eth3 listening"}]
    tables: {"sw3: eth3 after link-up": {set: [["15 s", learning, forwarding], ["30 s", forwarding, forwarding]]}}
  - caption: With eth3 marked as an edge port, sw3 forwards the moment the link comes up, because a single host can't make a loop. The Discover goes straight through.
    ports: {sw3:eth3: {text: "edge · fwd", tone: ok}}
    send: [{path: [pc1, sw3, sw2], label: DHCP Discover, color: "#2b8a3e"}]
  - caption: The catch is that sw3 trusts the label. If someone plugs a switch into an edge port, it forwards before spanning tree has a say, and a loop can form. That's what the next Part guards against.
    ports: {sw3:eth3: {text: "edge · trusting", tone: warn}}
```

```quiz
question: "Why can an edge port skip listening and learning and forward the moment its link comes up?"
choices:
  - text: "It faces a single host, and one host on one cable can't form a loop"
    correct: true
    why: "Listening and learning exist to stop a new port from closing a loop. A port that leads only to a PC has no second path, so there's nothing to wait for."
  - text: "Hosts send BPDUs that tell the switch it's safe"
    why: "Hosts never send BPDUs. An edge port is safe because of what's on the other end, which the administrator declares."
  - text: "Edge ports use RSTP, which has no waiting at all"
    why: "RSTP still keeps non-edge ports discarding until a proposal and agreement. The edge label is what removes the wait."
```

## BPDU guard: shut the port when a switch appears

**BPDU guard** closes that risk. A PC never sends a BPDU, so a BPDU on a PC port
means a switch is there. The port is shut down at once, before any loop can form, and stays
down until someone looks.

**Task 1.** Turn on BPDU guard on `sw3`'s port to `pc1`:

```bash on:sw3
bridge link set dev eth3 guard on
bridge -d link show dev eth3
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     spanning-tree portfast
     spanning-tree bpduguard enable
  doc: https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10586-65.html
```

In `bridge -d link show dev eth3`, look for `state forwarding`, `guard on` (BPDU guard enabled),
and `root_block off` (root guard not set on this port).

### What if someone plugs in a switch?

Turn `pc1` into a switch that wants to be root:

```bash on:pc1
ip link add br9 type bridge stp_state 1 priority 0
ip link set eth1 master br9
ip link set br9 up
```

Within a couple of seconds `bridge link show dev eth3` on `sw3` says `state disabled`, and the root
hasn't moved. Undo it on `pc1`, then bring the port back on `sw3` by bouncing it:

```bash on:pc1
ip link del br9
```

```bash on:sw3
ip link set eth3 down
ip link set eth3 up
```

After 30 seconds (listening, learning) eth3 is `forwarding` again.

### What happened

`pc1`'s bridge sent a BPDU into `sw3`'s eth3. A host port should never hear one, so BPDU guard
disabled the port on the first BPDU, before its root claim reached the election, and `sw1` stayed
root. The port stays disabled until a person brings it back, which is why you bounced it by hand.

Step through what BPDU guard just did, and what would have happened without it.

```show
title: A switch appears on a BPDU-guarded port
text: Simulated. pc1 is now a bridge with priority 0, and sw3's eth3 has guard on.
start:
  ports:
    sw3:eth3: {text: "BPDU guard", tone: ok}
simulate:
  - caption: pc1's new bridge, br9, starts spanning tree with priority 0 and sends a BPDU claiming to be root, with a Bridge ID better than sw1's.
    send: [{from: pc1, to: sw3, label: "BPDU root 0000…", color: "#c92a2a"}]
  - caption: A PC port should never hear a BPDU, so BPDU guard doesn't even read it. sw3 disables eth3 at once, and the BPDU never reaches the election.
    links: {sw3:eth3: down}
    ports: {sw3:eth3: {text: disabled, tone: bad}}
  - caption: "Without the guard, sw3 would have accepted the better root: every switch would re-elect, the core's traffic would bend toward pc1's desk, and the changed ports would stop forwarding for 30 seconds."
  - caption: With the guard, the root never moves. The port stays disabled until a person removes the cause and brings it back up, which is why you bounced eth3 by hand.
```

```quiz
question: "pc1 becomes a switch and sends a priority-0 BPDU into sw3's eth3, where BPDU guard is on. What happens to the root?"
choices:
  - text: "Nothing: sw3 disables eth3 on the first BPDU, so the claim never reaches the election and sw1 stays root"
    correct: true
    why: "BPDU guard acts on the mere arrival of a BPDU. The port shuts before the BPDU's contents are used, so the tree is untouched."
  - text: "pc1 becomes root for a moment, then BPDU guard shuts the port"
    why: "The guard acts before the BPDU is processed, so there's no moment when pc1 is root."
  - text: "sw3 blocks the port and reopens it when the BPDUs stop"
    why: "That's root guard's behavior. BPDU guard disables the port and waits for a person to bring it back."
```

```quiz
question: "Why does BPDU guard belong on edge ports in particular?"
choices:
  - text: "Edge ports forward at once without checking for loops, so a switch plugged into one must be caught the moment it speaks"
    correct: true
    why: "The edge label trusts that only a host is there. BPDU guard checks that trust: the first BPDU proves it wrong and shuts the port before a loop can form."
  - text: "BPDU guard speeds up edge ports"
    why: "It doesn't change how fast the port comes up. It only reacts if a BPDU arrives."
  - text: "Edge ports can't receive BPDUs at all, so the guard is just a log message"
    why: "An edge port receives whatever is plugged into it. Without the guard, a hardware switch would simply drop the edge status and run spanning tree on it."
```

## Root guard: allowed to talk, not to lead

BPDU guard would be wrong for `pc2`: the lab switch is *supposed* to send BPDUs. What it must not
do is win the election.

**Predict.** Engineering sets their lab switch's priority to 0. What happens to the tree?

```bash on:pc2
ip link set br0 type bridge priority 0
```

Wait a few seconds, then run **sw1: spanning tree**. The `designated root` is now
`0000.020000000b22`, `pc2`. `sw1`'s root port points towards `sw2`, and the core now sends traffic
towards a lab bench. Put the priority back:

```bash on:pc2
ip link set br0 type bridge priority 32768
```

Here is the tree you just saw form, before root guard, step by step.

```show
title: pc2 takes the root without root guard
text: Simulated. pc2, the Engineering lab switch on sw2's eth3, sets priority 0.
start:
  ports:
    sw2:eth1: {text: "root · fwd", tone: ok}
    sw3:eth2: {text: "root · fwd", tone: ok}
    sw3:eth1: {text: blocking, tone: warn}
  links: {sw3:eth1: blocked}
simulate:
  - caption: pc2 sends BPDUs with Root Bridge ID 0000.…0b22, better than sw1's 1000.…0b03. Nothing on sw2's eth3 stops it, so sw2 accepts pc2 as root and passes the news on.
    send:
      - {from: pc2, to: sw2, label: "BPDU root 0000…", color: "#c92a2a"}
      - {from: sw2, to: sw1, label: "root 0000…, cost 2", color: "#c92a2a", at: 0.8}
      - {from: sw2, to: sw3, label: "root 0000…, cost 2", color: "#c92a2a", at: 0.8}
  - caption: Every switch now measures from pc2. sw2's root port is eth3 (cost 2). sw1 and sw3 each reach pc2 through sw2 at cost 4. sw1's root port moves to eth1, the link facing sw2; sw3's root port was already eth2, toward sw2, so it stays.
    ports:
      sw2:eth3: {text: "root · fwd", tone: bad}
      sw2:eth1: {text: "desig · fwd", tone: ok}
      sw1:eth1: {text: "root · fwd", tone: warn}
  - caption: On the sw1–sw3 link both ends are now 4 from the root; sw1's lower Bridge ID wins it, so sw3's eth1 stays blocked. The core's only active path runs through floor 2 toward a lab bench.
```

**Root guard** fixes it: if a better BPDU arrives on a guarded port, the port is blocked instead of
becoming a root port, and the rest of the tree ignores the claim. When the better BPDUs stop, the
port recovers on its own.

**Task 2.** Turn on root guard on `sw2`'s port to `pc2`:

```bash on:sw2
bridge link set dev eth3 root_block on
bridge -d link show dev eth3
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     spanning-tree guard root
  doc: https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10588-74.html
```

Now set `pc2`'s priority to 0 again and watch `sw2`:

```bash on:sw2
bridge link show dev eth3
brctl showstp br0
```

Step through what root guard does with those BPDUs:

```show
title: pc2 claims the root
text: Simulated. pc2's priority-0 BPDU stops at sw2's guarded port; sw1 stays the root.
simulate:
  - caption: "pc2 sets priority 0 again and sends BPDUs with Root Bridge ID 0000.…0b22, better than sw1's 1000.…0b03. They arrive on sw2's eth3, where root guard is on, so sw2 holds the port in listening instead of making it a root port."
    send:
      - from: pc2
        to: sw2
        label: "BPDU root 0000…"
        color: "#c92a2a"
        drop: "root guard"
        pdu: {proto: STP Config BPDU, Root ID: 0000.0200000b22, Root path cost: 0, Bridge ID: 0000.0200000b22}
        tag: [Root ID]
    ports: {sw2:eth3: {text: "listening", tone: bad}}
  - caption: "sw2 doesn't pass pc2's claim on. sw1 keeps sending its own BPDUs, and sw2's BPDUs out of its other ports still name sw1, 1000.…0b03, as root."
    send:
      - from: sw1
        to: sw2
        label: "BPDU root 1000…"
        color: "#1c7ed6"
        pdu: {proto: STP Config BPDU, Root ID: 1000.0200000b03, Root path cost: 0, Bridge ID: 1000.0200000b03}
        tag: [Root ID]
      - from: sw2
        to: sw3
        label: "BPDU root 1000…"
        color: "#1c7ed6"
        at: 0.7
        pdu: {proto: STP Config BPDU, Root ID: 1000.0200000b03, Root path cost: 2, Bridge ID: sw2 (…0b02)}
        tag: [Root ID, Root path cost]
  - caption: "Every 2 seconds the same: pc2's better BPDUs stop at eth3 and sw1 stays the root. When pc2's priority goes back to 32768 and the better BPDUs stop, eth3 recovers on its own."
    send:
      - {from: pc2, to: sw2, label: "BPDU root 0000…", color: "#c92a2a", drop: "root guard"}
      - {from: sw1, to: sw2, label: "BPDU root 1000…", color: "#1c7ed6", at: 0.6}
      - {from: sw2, to: sw3, label: "BPDU root 1000…", color: "#1c7ed6", at: 1.2}
```

### What happened

`sw2` eth3 sits in `listening` and goes no further, while `designated root` everywhere stays
`1000.020000000b03`. The Linux bridge calls root guard `root_block`. Put `pc2`'s priority back to
32768: within about 30 seconds (listening, then learning) the port
forwards again with nobody touching it. That's the difference from BPDU guard, which waits for a
person.

What made `pc2`'s BPDU "superior" is two bytes. At priority 0, `pc2` claims to be the root itself,
so its Configuration BPDU carries its own Bridge ID in both identifier fields and a root path cost
of 0:

```figure
type: header
title: Configuration BPDU from pc2 at priority 0, as sw2 receives it on eth3
note: "Layout from the IEEE 802.1Q clause 14 draft, §14.4; values from this lab's designated root output."
fields:
  - {name: Protocol Identifier, short: Proto ID, bits: 16, value: "0x0000"}
  - {name: Protocol Version Identifier, short: Ver, bits: 8, value: "0x00", about: "classic STP"}
  - {name: BPDU Type, short: Type, bits: 8, value: "0x00", about: "Configuration BPDU"}
  - {name: Flags, bits: 8, about: "Topology Change and Topology Change Acknowledgment"}
  - {name: Root Identifier, short: Root ID, bits: 64, value: "0000.020000000b22", highlight: true, about: "priority 0, then pc2's MAC: pc2 names itself root"}
  - {name: Root Path Cost, bits: 32, value: 0, about: "the root is 0 away from itself"}
  - {name: Bridge Identifier, short: Bridge ID, bits: 64, value: "0000.020000000b22", about: "the sender, pc2"}
  - {name: Port Identifier, short: Port ID, bits: 16}
  - {name: Message Age, bits: 16}
  - {name: Max Age, bits: 16}
  - {name: Hello Time, bits: 16}
  - {name: Forward Delay, bits: 16}
```

The Linux bridge on `sw2` decides "superior" in `br_supersedes_port_info()` (`net/bridge/br_stp.c`).
It compares the received Root Identifier with the one it holds for the port as 8 raw bytes, and the
lowest wins. Only on a tie does it go on to root path cost, Bridge ID and Port ID. `pc2`'s root
starts `0x0000` and `sw1`'s starts `0x1000` (priority 4096), so the very first comparison decides.

`sw2` then reruns root selection, and `eth3` comes out as the best path to the "new" root. That is
where `root_block` steps in. Instead of making `eth3` the root port, `br_root_port_block()` logs
that the port "tried to become root port (blocked)". It puts the port in `listening` and starts its
forward-delay timer. `sw2` keeps `sw1` as root, so the claim goes no further.

```quiz
question: "With root guard on sw2's eth3, pc2 sends priority-0 BPDUs. Why does sw1 stay the root?"
choices:
  - text: "sw2 blocks eth3 instead of making it a root port, and doesn't pass pc2's claim on to the rest of the tree"
    correct: true
    why: "Root guard treats a better BPDU on a guarded port as a reason to block it. The claim stops at sw2, so sw1 and sw3 never hear it."
  - text: "sw2 disables eth3, like BPDU guard"
    why: "Root guard doesn't disable the port; it holds it in a blocked state (here listening) and recovers by itself."
  - text: "pc2's BPDUs are dropped because pc2 is a host"
    why: "pc2 runs a bridge and its ordinary BPDUs are accepted, which is the point: the lab switch may take part, it just may not lead."
```

```quiz
question: "pc2's priority goes back to 32768. What happens to sw2's eth3?"
choices:
  - text: "It recovers by itself: once the superior BPDUs stop, it goes through listening and learning and forwards again"
    correct: true
    why: "Root guard only blocks while a better root is being claimed. Nobody has to touch the port, unlike BPDU guard."
  - text: "It stays blocked until an administrator bounces it"
    why: "That's how BPDU guard behaves. Root guard was designed for ports where BPDUs are normal, so it recovers on its own."
  - text: "pc2 becomes root again"
    why: "At priority 32768 pc2's Bridge ID is worse than sw1's 4096, so it can't win even without the guard."
```

<details class="deeper"><summary>Going deeper: loop guard</summary>

A blocked port stays blocked only because it keeps hearing BPDUs from the designated side. If a
fiber fails in one direction, the BPDUs stop, the old information expires after max age, and the
blocked port starts forwarding into a loop. **Loop guard** keeps such a port blocked
("loop-inconsistent") until BPDUs come back. bridge(8) lists no loop guard setting; on Cisco it is
`spanning-tree guard loop` ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10596-84.html)).

</details>

<details class="deeper"><summary>Going deeper: guards in production, and the one feature to avoid</summary>

**Recovery.** Cisco puts a port shut by BPDU guard into an **err-disabled** state; it stays down
until someone bounces it, or until the recovery timer brings it back (off by default; when you turn
it on, the default interval is 300 s).

Auto recovery is a trade: a desk that plugged in a switch by
mistake comes back on its own, but a switch that is still there gets disabled again each time the
recovery timer expires.

**BPDU filter: the dangerous cousin.** Cisco also has *BPDU filtering*, which on an interface
sends no BPDUs and drops all it receives. Cisco warns that configuring it on a port that is not
connected to a host "can result in bridging loops" ([Cisco](https://www.cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/stp_enha.html)).
On a port where someone plugs in a cable that loops back to the same switch, the port ignores the
BPDUs that would have blocked the loop. Use BPDU guard, not filter, on access ports.

**Where root guard goes.** On the ports of your distribution and core switches that face
switches you don't control (access switches, lab benches, customer switches): the ports pointing
*away* from the root. Never on a port that is, or should become, a root port, or you'll block your
own path to the root after a failure.

**A real meltdown.** On 13 November 2002 a researcher's data upload at Beth Israel Deaconess
Medical Center in Boston looped on the network, and over four days the network crashed
repeatedly while the hospital fell back to paper records. The affected network sat 10 hops
from the closest core switch, beyond the seven intersections spanning tree looks across.

The team put a
router between the core and that network, removing spanning tree from the path, and later
planned a redundant core with routing (reported in "All Systems Down", Scott Berinato, CIO magazine, February 2003).
That failure came from spanning tree's reach, which the guards above do not extend.

</details>

## Summary

- A port that faces a single PC can't form a loop, so an edge port skips the 30-second wait. You measured the wait on a Linux bridge, which has no edge-port setting.
- BPDU guard disables a port on the first BPDU it hears. You turned it on for the PC port, and it shut the port when a switch appeared there.
- A port shut by BPDU guard stays down until a person, or a recovery timer on some switches, brings it back.
- Root guard accepts ordinary BPDUs but blocks the port when a better root claim arrives, and it recovers by itself when the claim stops.
- You turned on root guard for the lab switch's port, and the root stayed on the core even when the lab switch claimed priority 0.
- Loop guard keeps a blocked port blocked when BPDUs vanish, which protects against a fiber that fails in one direction.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Edge port (PortFast) | a port marked as facing a host, which forwards as soon as the link comes up | Edge ports: a PC can't make a loop |
| BPDU guard | shuts a port down when any BPDU arrives on it | BPDU guard: shut the port when a switch appears |
| Superior BPDU | a BPDU with a better root claim than the one the switch holds | Root guard: allowed to talk, not to lead |
| Root guard | blocks a port instead of letting it become the root port | Root guard: allowed to talk, not to lead |
| Loop guard | keeps a blocked port blocked when BPDUs stop arriving | Concepts for this lab |
| Err-disabled | Cisco's state for a port shut by BPDU guard | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-spanning-tree-guards
```

## Security lens

- Without these guards, anyone with a cable can move the root (traffic flows past their machine) or
  make a loop (the LAN goes down). Both are attacks you just ran.
- Notice it: a port in `disabled` state on an access switch, a `designated root` you don't
  recognize, a port stuck in `listening` with `root_block on`.
- Stop it: BPDU guard on every access port, root guard where other people's switches connect, edge
  ports only where hosts are.

## Further consideration

1. BPDU guard turns a mistake into an outage for one desk. Some switches bring the port back by
   themselves after a few minutes. When would you want that, and when not?
2. Where in a campus would you put root guard: on the core's ports, or on the access switches'
   uplinks? Draw the tree and explain.

## Reference

- [Linux `net/bridge/br_stp.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp.c): `br_supersedes_port_info()` compares root, cost, bridge and port IDs in that order; `br_root_port_block()` holds a root-guarded port in listening (Root guard, What happened)
- [IEEE 802.1Q clause 13 text, §13.4 and §13.27.1](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): an edge port goes directly to Forwarding; the AdminEdgePort parameter (Edge ports)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `guard` (BPDU guard: the port is disabled when a BPDU arrives, and comes back after its link is bounced) and
  `root_block` (root guard); no edge-port or loop guard setting is listed
- [Cisco: Spanning Tree Protocol Root Guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10588-74.html): root guard configuration (Task 2)
- [Cisco: Spanning Tree PortFast BPDU Guard Enhancement](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10586-65.html): BPDU guard configuration (Task 1); err-disable, recovery timer off by default, 300 s default interval (Going deeper: guards in production)
- [Cisco: Configuring Optional STP Features](https://www.cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/stp_enha.html): BPDU filtering sends no BPDUs and drops those received; on a non-host port it can result in bridging loops (Going deeper: guards in production)
- [Cisco: Understanding Rapid Spanning Tree Protocol](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html): an edge port that receives a BPDU becomes a normal port; edge ports generate no topology changes (Concepts)
- [Cisco: Loop guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10596-84.html): the loop-inconsistent state and automatic recovery (Concepts; Going deeper: loop guard)
- [Scott Berinato, "All Systems Down", CIO magazine (2003)](https://www.computerworld.com/article/2581420/all-systems-down.html): the Beth Israel Deaconess outage (Going deeper: guards in production)
- [IEEE 802.1 working group, 802.1Q clause 14 BPDU encoding (aq-seaman-merged-bpdu-encoding-0509), §14.4](https://www.ieee802.org/1/files/public/docs2009/aq-seaman-merged-bpdu-encoding-0509.pdf): which octets of a BPDU hold which field (BPDU figure)
