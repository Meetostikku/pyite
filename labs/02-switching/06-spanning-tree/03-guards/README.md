# Edge ports, BPDU guard and root guard

## Scenario

The tree is where you want it: `sw1` is the root, `sw2` the backup, and the slow cable is blocked.
Two things are left at the edge of the local area network (LAN). `pc1` is a PC on `sw3`, and nothing but a PC should
ever be plugged into that port. `pc2` is Engineering's lab switch on `sw2`: it runs Spanning Tree
Protocol (STP) and is allowed to, but it must never become the root. In this lab you protect both
ports.

| Port | What's plugged in | Should it send BPDUs (Bridge Protocol Data Units)? | Should it ever be the way to the root? |
|---|---|---|---|
| `sw3` eth3 | `pc1`, a PC | never | no |
| `sw2` eth3 | `pc2`, a lab switch | yes | no |

## Concepts for this lab

In `switching-spanning-tree-root` and `switching-spanning-tree-costs`, you built a predictable
spanning tree and compared 30-second 802.1D failover with sub-second Rapid Spanning Tree Protocol
(RSTP) convergence (see `switching-reading-spanning-tree` for the full background). This lab
hardens the *edges* of the tree against slow host startup, accidental desk switches, and rogue
root elections.

**Edge ports (PortFast, Institute of Electrical and Electronics Engineers (IEEE) 802.1D-2004 §17.13.1).** A port plugged into a single PC cannot form
a loop, yet classic STP forces it through 30 seconds of Listening and Learning on every link-up —
long enough for Dynamic Host Configuration Protocol (DHCP) to time out — and generates Topology
Change notifications whenever a laptop sleeps or wakes. Marking a host-facing port as an
**edge port** (`adminEdgePort`, called PortFast on Cisco) transitions it straight to **Forwarding**
on link-up and suppresses Topology Change notifications. If a BPDU ever arrives on an edge port, it immediately loses edge
status and falls back to normal STP.

**BPDU guard (`guard on`).** Falling back to normal STP is not enough if someone plugs an
unauthorised switch or a looped desk hub into a wall jack: by the time STP settles, a brief loop or
rogue bridge can disrupt the floor. **BPDU guard** shuts the port down (`disabled` / err-disabled)
the instant *any* Bridge Protocol Data Unit (BPDU) arrives on an access port, keeping it down until
an administrator investigates and bounces the port (or an automatic recovery timer fires).

**Root guard (`root_block on`).** Some downstream ports *must* carry BPDUs — for example, a lab
switch or a customer switch that legitimately runs STP — so BPDU guard would break them. **Root
guard** allows normal inferior BPDUs through, but if the downstream switch sends a **superior**
BPDU (such as priority `0`, trying to hijack the Root Bridge), the guarded port refuses to become a
Root Port, stops forwarding, and ignores the root claim so the rest of the LAN never sees it.
Unlike BPDU guard, Root guard **recovers automatically** once the superior BPDUs stop.

**Loop guard (for unidirectional fibre failures).** On a switch-to-switch uplink, a blocked
(Alternate) port stays blocked only because it keeps receiving BPDUs from the designated end. If a
fibre strand breaks in one direction, BPDUs stop arriving, Max Age expires, and the blocked port
erroneously transitions to Forwarding — creating a broadcast storm. **Loop guard** keeps the port
blocked (`loop-inconsistent`) whenever BPDUs vanish unexpectedly, and restores it automatically
when BPDUs resume.

| Guard | Where to put it | Trigger | Recovery |
|---|---|---|---|
| **Edge port** | Host access ports | Link up (bypasses 30 s wait) | Reverts to normal STP if BPDU arrives |
| **BPDU guard** | Host access ports | Any BPDU received | Manual bounce (or err-disable recovery timer) |
| **Root guard** | Downstream switch ports | Superior BPDU received | Automatic once superior BPDUs stop |
| **Loop guard** | Non-designated uplinks | BPDUs stop arriving on blocked/root port | Automatic once BPDUs return |

## Before you start

- `switching-spanning-tree-costs`: port roles, and the 30 seconds a port waits before forwarding.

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
`listening`, then `learning`, then `forwarding`. A laptop that asks for an address with Dynamic Host
Configuration Protocol (DHCP) in those 30 seconds may give up.

Switches fix this with an **edge port** (Cisco calls it PortFast): a port marked as facing a host
forwards as soon as the link comes up. The Linux bridge has no edge ports, so you can only see the
wait here, not the fix. The risk is obvious: if someone plugs a switch into an edge port, it
forwards before STP has had a say, and a loop can form.

## BPDU guard: shut the port when a switch appears

**BPDU guard** closes that risk. A PC never sends a bridge protocol data unit (BPDU), so a BPDU on a
PC port means a switch is there. The port is shut down at once, before any loop can form, and stays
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

```show
title: pc2 claims the root
text: Simulated. pc2's priority-0 BPDU stops at sw2's guarded port; sw1 stays the root.
simulate:
  - {from: pc2, to: sw2, label: "BPDU root 0000…", color: "#c92a2a", at: 0, every: 2, count: 3}
  - {from: sw1, to: sw2, label: "BPDU root 1000…", color: "#1c7ed6", at: 0.6, every: 2, count: 3}
  - {from: sw2, to: sw3, label: "BPDU root 1000…", color: "#1c7ed6", at: 1.2, every: 2, count: 3}
```

```bash on:sw2
bridge link show dev eth3
brctl showstp br0
```

### What happened

`sw2` eth3 sits in `listening` and goes no further, while `designated root` everywhere stays
`1000.020000000b03`. The Linux bridge calls root guard `root_block`. Put `pc2`'s priority back to
32768: within about 30 seconds (listening, then learning) the port
forwards again with nobody touching it. That's the difference from BPDU guard, which waits for a
person.

<details class="deeper"><summary>Going deeper: loop guard</summary>

A blocked port stays blocked only because it keeps hearing BPDUs from the designated side. If a
fibre fails in one direction, the BPDUs stop, the old information expires after max age, and the
blocked port starts forwarding into a loop. **Loop guard** keeps such a port blocked
("loop-inconsistent") until BPDUs come back. The Linux bridge has no loop guard; on Cisco it is
`spanning-tree guard loop`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-spanning-tree-guards
```

## Security lens

- Without these guards, anyone with a cable can move the root (traffic flows past their machine) or
  make a loop (the LAN goes down). Both are attacks you just ran.
- Notice it: a port in `disabled` state on an access switch, a `designated root` you don't
  recognise, a port stuck in `listening` with `root_block on`.
- Stop it: BPDU guard on every access port, root guard where other people's switches connect, edge
  ports only where hosts are.

## Further consideration

1. BPDU guard turns a mistake into an outage for one desk. Some switches bring the port back by
   themselves after a few minutes. When would you want that, and when not?
2. Where in a campus would you put root guard: on the core's ports, or on the access switches'
   uplinks? Draw the tree and explain.

## Reference

- [IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/): edge ports (§17.13.1), and the
  root election the guards protect
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `guard` (BPDU guard) and
  `root_block` (root guard)
- [Cisco: Spanning Tree PortFast BPDU Guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10586-65.html)
- [Cisco: Spanning Tree Protocol Root Guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10588-74.html)
