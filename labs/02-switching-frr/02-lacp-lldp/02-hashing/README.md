# Sharing traffic across a LAG

## Scenario

`sw1` and `sw2` now share one link aggregation group (LAG) of two cables. The plan was "twice the
capacity", but the graphs show nearly everything from `pc2` leaving `sw2` on one cable. In this lab
you find out why, fix it on `sw2`, and check the other promise: a cable can fail without an outage.

| Node | LAG side | Members |
|---|---|---|
| `sw1` | `bond0`, Link Aggregation Control Protocol (LACP), mode 802.3ad | eth1, eth2 |
| `sw2` | `bond0`, mode 802.3ad | eth1, eth2 |
| `pc1`, `pc2` | PCs | `192.168.1.11`, `192.168.1.12` |

## Concepts for this lab

In `switching-lacp-lldp-lag-frr`, you used Link Aggregation Control Protocol (LACP) to bundle two
cables between `sw1` and `sw2` into one logical link (see `switching-reading-lacp-lldp` for the
full background). This lab explains how a switch chooses *which* cable carries each outgoing frame
and why failover is far faster than classic spanning tree.

**Why round-robin breaks TCP.** Sending frame 1 on `eth1` and frame 2 on `eth2` looks fair, but
tiny queueing differences cause frame 2 to overtake frame 1. Transmission Control Protocol (TCP)
interprets out-of-order segments as packet loss and throttles throughput. Institute of Electrical
and Electronics Engineers (IEEE) 802.1AX therefore mandates **per-flow distribution**: every frame
belonging to the same conversation must take the same member link.

**How per-flow hashing works.** Before transmitting on a LAG, the switch runs a deterministic hash
over selected immutable header fields and maps the result modulo the number of active members:

- **`layer2` (Linux default):** hashes source and destination Media Access Control (MAC) addresses.
  Between one pair of hosts (`pc2` → `pc1`), every packet has the exact same MAC pair, so *every*
  flow hashes to the same cable.
- **`layer2+3`:** adds source and destination Internet Protocol (IP) addresses — useful when many
  subnets cross between two routers (whose MACs never change), but still pins all flows between
  `pc2` and `pc1` to one cable.
- **`layer3+4`:** hashes IP addresses plus TCP or User Datagram Protocol (UDP) source and
  destination port numbers. Now eight UDP streams from different source ports produce different
  hashes and spread across both cables.

**Independent per-direction hashing and the single-flow ceiling.** Each end of the LAG hashes only
its *own* transmitted traffic; `sw2`'s `xmit_hash_policy` does not affect `sw1`. And no matter
which policy you choose, a single flow (one IP+port 5-tuple) can never exceed the bandwidth of one
physical member cable.

**Fast failover on member loss.** When a cable loses physical carrier, both switches take the member
out of their hash and re-hash its flows onto the survivor. On Linux the bond rebuilds its list of
usable members as soon as the kernel reports the member down (`bond_slave_netdev_event()` in
`drivers/net/bonding/bond_main.c`); the `miimon 100` link check, every 100 ms, is the fallback for
drivers that don't report carrier changes. Only frames already sent onto the failed member, or hashed to it before the
check, are lost; in this lab's failover test, with one ping a second, none is. If a link fails silently while carrier stays up, LACP fast mode
removes the dead member after **3 missed Link Aggregation Control Protocol Data Units (LACPDUs, 3 seconds)** — ten times faster than classic
802.1D spanning tree's 30-second wait.

## Before you start

- `switching-lacp-lldp-lag-frr`: the LAG and its LACP partners.

## One flow, one cable

A switch could send frames out of the members in turn, but then two frames of one conversation
could take different cables and arrive out of order. Applications cope badly with that. So each
side **hashes** a few header fields of every frame into a number and uses it to pick a member. The
same fields always give the same member, so a *flow* stays on one cable, and different flows land on
different ones, if the fields differ.

| Hash policy on Linux | Fields used | pc2 → pc1 frames differ by |
|---|---|---|
| `layer2` (default) | source and destination Media Access Control (MAC) address | nothing: one pair of MACs |
| `layer3+4` | Internet Protocol (IP) addresses and port numbers | the port numbers |

Each side chooses for its own sending direction only. Here you change `sw2`, so watch what `sw2`
*transmits*.

**Predict.** With `layer2`, `pc2` sends 40 tiny User Datagram Protocol (UDP) packets on eight
different source ports. How many leave `sw2` on each cable?

Run **sw2: packets sent on each cable**, then **pc2 sends 8 small UDP flows to pc1**, then the
counter test again.

```text
eth1 tx packets: 49        eth1 tx packets: 50
eth2 tx packets: 136       eth2 tx packets: 177
```

All 40 (plus an LACP message or two) went out of the same member: every one of them had the same
pair of MAC addresses. Your member may be eth1 instead of eth2.

Step through why layer2 hashing lumped all eight flows together.

```show
title: Eight flows, one pair of MACs, one cable
text: Simulated. sw2 hashes with the layer2 policy. The table shows the fields sw2 feeds to the hash.
tables:
  "sw2: hashing pc2's UDP flows (layer2)":
    columns: [flow, source MAC · destination MAC, member]
    rows: []
simulate:
  - caption: pc2 sends its first UDP flow, source port 6001. sw2 hashes only the source and destination MAC, pc2's and pc1's, and the result picks eth2.
    send: [{path: [pc2, sw2], label: "UDP :6001", color: "#e8590c"}, {from: sw2, to: sw1, label: ":6001 on eth2", color: "#e8590c", at: 0.7}]
    tables: {"sw2: hashing pc2's UDP flows (layer2)": {set: [[":6001", "pc2 · pc1", eth2]]}}
  - caption: The next flows use source ports 6002, 6003 and so on, but layer2 never looks at ports. Every flow has the same two MACs, so every one hashes to the same number and the same member.
    send: [{path: [pc2, sw2], label: "UDP :6002", color: "#c2255c"}, {from: sw2, to: sw1, label: ":6002 on eth2", color: "#c2255c", at: 0.7}]
    tables: {"sw2: hashing pc2's UDP flows (layer2)": {set: [[":6002", "pc2 · pc1", eth2], [":6003 to :6008", "pc2 · pc1", eth2]]}}
  - caption: eth1 carries nothing from sw2 but its own LACP messages. To spread these flows, sw2 has to hash on something that differs between them, which is Task 1.
    ports: {sw2:eth1: {text: "idle", tone: warn}, sw2:eth2: {text: "all 8 flows", tone: info}}
```

<details class="deeper"><summary>Going deeper: the Linux bond's hash, worked through</summary>

The Linux bonding documentation gives both formulas, and they are simple enough to do by hand.

**`layer2`.** Combine the last byte of the destination MAC, the last byte of the source MAC and the
EtherType with exclusive OR (written `^`), then take the result modulo the number of members:

| Step | Value |
|---|---|
| `pc2` → `pc1`: last MAC bytes | `0x11` (destination) and `0x12` (source) |
| exclusive-OR them | `0x11 ^ 0x12 = 0x03` |
| `^` the EtherType (IPv4) | `0x03 ^ 0x0800 = 0x0803` |
| modulo 2 members | `0x0803 % 2 = 1`: the second member in the bond's list |

Nothing in that calculation changes between the eight UDP flows, so all forty packets get the same
answer. With two members only the last bit of the result matters, so for IPv4 between two hosts
the cable is decided by whether their last MAC bytes have the same parity (both even or both odd)
or not.

**`layer3+4`.** Start from the 32-bit word holding the TCP or UDP source and destination ports,
mix in the source and destination IP addresses with `^`, fold the high bits down (`hash ^= hash >> 16`,
then `hash ^= hash >> 8`), drop the lowest bit (`hash >> 1`, because port numbers are often all even
or all odd) and take the result modulo the number of members.

Worked through for the flow from port 6001, as the kernel on this lab's little-endian virtual
machine does it. The kernel copies the 4 bytes of source and destination port (`17 71 13 88`:
6001 and 5000) into a 32-bit number, which reads them backwards as `0x88137117`. The two IP
addresses differ only in their last byte, `0x0c ^ 0x0b = 0x07`, which lands in the top byte:

| Step | Value |
|---|---|
| ports | `0x88137117` |
| `^` the two addresses | `0x88137117 ^ 0x07000000 = 0x8f137117` |
| `^= hash >> 16` | `0x8f13fe04` |
| `^= hash >> 8` | `0x8f9cedfa` |
| `>> 1` | `0x47ce76fd`, odd |
| modulo 2 | 1: the second member, eth2 |

Port 6002 (`0x1772`) changes one byte and gives `0x47ce777c`, even, so member 0, eth1. Both match
the capture. The eight flows differ
in their source port, so the low bits of the hash differ and the flows split roughly evenly. For a
fragmented packet the ports aren't in every fragment, so Linux hashes the IP addresses alone. (The
bonding documentation warns that one conversation mixing fragmented and whole packets can then be
split across two members.)

**Why the member order matters.** "Second member in the list" is an index into the bond's current
list of active members, not a port name. Pull a member and the list shrinks, so the same hash can
now point at a different port: that's the rehash you'll see when a cable fails below.

</details>

**Task 1.** Make `sw2` hash on IP addresses and ports:

```bash on:sw2
echo layer3+4 > /sys/class/net/bond0/bonding/xmit_hash_policy
grep 'Hash Policy' /proc/net/bonding/bond0
```

```vendors
ios-xe:
  cmd: show etherchannel 1 summary
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html
```

Run the counter test, the UDP flows, and the counter test again.

```text
eth1 tx packets: 50        eth1 tx packets: 71
eth2 tx packets: 177       eth2 tx packets: 198
```

### What happened

The eight flows split, about half on each cable: their source ports differ, so their hashes do.
Each flow still stuck to one cable. A capture of what `sw2` *sends* on each member
(`tcpdump -Q out -ni eth1 udp port 5000`, and the same on eth2) while `pc2` sent one packet from
each port showed exactly which flow went where:

```text
eth1: 6002  6003  6006  6007
eth2: 6001  6004  6005  6008
```

Four and four. Eight flows on two members won't always split evenly; it happens to here. The
hash is deterministic, so you get the same split every time you run it. The catch: a single big flow, one backup copy between two
servers, can never use more than one member. A LAG of two 10 Gbit/s cables is 20 Gbit/s for many
flows, and 10 for one.

Here is the same traffic after Task 1, with the port numbers now part of the hash.

```show
title: layer3+4 spreads the flows, but not a single big one
text: Simulated. sw2 now hashes source and destination IP addresses and ports.
tables:
  "sw2: hashing pc2's UDP flows (layer3+4)":
    columns: [flow, IPs and ports, member]
    rows: []
simulate:
  - caption: The flow from source port 6001 hashes on 192.168.1.12 → 192.168.1.11, ports 6001 → 5000, and lands on eth2.
    send: [{path: [pc2, sw2, sw1], label: "UDP :6001", color: "#e8590c"}]
    tables: {"sw2: hashing pc2's UDP flows (layer3+4)": {set: [[":6001", "ports differ", eth2]]}}
  - caption: Port 6002 gives a different hash and lands on eth1. Over eight flows the split came out four and four, which is what your counters showed.
    send: [{path: [pc2, sw2, sw1], label: "UDP :6002", color: "#c2255c"}]
    tables: {"sw2: hashing pc2's UDP flows (layer3+4)": {set: [[":6002", "ports differ", eth1]]}}
  - caption: Every later packet of the 6001 flow has the same addresses and ports, so it always takes eth2. The packets of one flow stay in order.
    send: [{path: [pc2, sw2, sw1], label: "UDP :6001 again", color: "#e8590c"}]
  - caption: A single backup copy is one flow, one set of addresses and ports, so it lands on one member and can never go faster than that one cable.
    send: [{path: [pc2, sw2, sw1, pc1], label: "one big flow", color: "#2b8a3e"}]
    tables: {"sw2: hashing pc2's UDP flows (layer3+4)": {set: [["backup", "one flow", "one member"]]}}
```

```show
title: Flows hashed onto members
text: Simulated. Each colour is one flow; it always takes the same cable.
simulate:
  - caption: "pc2 sends three UDP flows to pc1, source ports 6001, 6002 and 6003. sw2 hashes each flow's addresses and ports and puts each flow on one of the two members."
    send:
      - {from: sw2, to: sw1, label: "flow port 6001", color: "#e8590c", pdu: {proto: UDP, Source IP: 192.168.1.12, Destination IP: 192.168.1.11, Source port: 6001}, tag: [Source port]}
      - {from: sw2, to: sw1, label: "flow port 6002", color: "#c2255c", at: 0.4, pdu: {proto: UDP, Source IP: 192.168.1.12, Destination IP: 192.168.1.11, Source port: 6002}, tag: [Source port]}
      - {from: sw2, to: sw1, label: "flow port 6003", color: "#2b8a3e", at: 0.8, pdu: {proto: UDP, Source IP: 192.168.1.12, Destination IP: 192.168.1.11, Source port: 6003}, tag: [Source port]}
  - caption: "The next packet of each flow has the same addresses and ports, so it hashes the same and takes the same cable as before. Each colour keeps to its own member."
    send:
      - {from: sw2, to: sw1, label: "flow port 6001", color: "#e8590c"}
      - {from: sw2, to: sw1, label: "flow port 6002", color: "#c2255c", at: 0.4}
      - {from: sw2, to: sw1, label: "flow port 6003", color: "#2b8a3e", at: 0.8}
  - caption: "And again. A flow never changes cable while both members are up, so its packets can't overtake each other. Only a failed member moves a flow, which is the next experiment."
    send:
      - {from: sw2, to: sw1, label: "flow port 6001", color: "#e8590c"}
      - {from: sw2, to: sw1, label: "flow port 6002", color: "#c2255c", at: 0.4}
      - {from: sw2, to: sw1, label: "flow port 6003", color: "#2b8a3e", at: 0.8}
```

### What if a cable fails?

Run **pc2 pings pc1** while you pull one member (right-click the sw1–sw2 link that carries eth2,
or):

```console
labctl link switching-lacp-lldp-hashing-frr sw2:eth2 down
```

No ping is lost. Both ends saw the link go down at once and stopped hashing onto that member.
`cat /proc/net/bonding/bond0` on `sw1` shows eth1 (the cable to sw2's eth2) `MII Status: down` and
eth2 still `up`, with `Number of ports: 1`. Had
the cable failed without the link going down, LACP's fast timer would have noticed after three
missed messages, three seconds. Compare the 30 seconds classic spanning tree took. Bring it back:

```console
labctl link switching-lacp-lldp-hashing-frr sw2:eth2 up
```

How fast is "at once"? We tested the worst case: with `layer2` hashing, every frame from `pc2` to
`pc1` leaves `sw2` on eth2, the member being pulled. With `pc2` pinging every 10 ms
(`ping -i 0.01 -c 500`), pulling eth2 lost none of the 500 pings. The bond doesn't wait
for its 100 ms `miimon` check: the kernel reports the member down and the bond rebuilds its member
list straight away. Real hardware adds the time the network card takes to notice lost light or
signal, which depends on the card and the medium.

The silent-failure case rests on the Link Aggregation Control Protocol Data Units (LACPDUs). Both
ends here run the fast rate: `/proc/net/bonding/bond0` on `sw2` shows `LACP rate: fast`, and a
capture of `ether proto 0x8809` on one member shows one LACPDU each way about every second. Linux
calls those constants `AD_FAST_PERIODIC_TIME` (1 s) and `AD_SHORT_TIMEOUT_TIME` (3 × 1 s). Each
LACPDU carries the sender's state as one byte of flags; in `/proc/net/bonding/bond0` it reads
`port state: 63` for every healthy member on both sides:

```figure
type: header
title: "LACP actor state byte, port state 63"
note: "Layout from IEEE 802.1AX and Linux if_bonding.h."
width: 8
fields:
  - {name: Expired, short: Exp, bits: 1, value: 0}
  - {name: Defaulted, short: Def, bits: 1, value: 0, about: "1 = no LACPDU from the partner, using defaults"}
  - {name: Distributing, short: Dist, bits: 1, value: 1, highlight: true, about: "Sending frames on this member"}
  - {name: Collecting, short: Col, bits: 1, value: 1, highlight: true, about: "Accepting frames from this member"}
  - {name: Synchronization, short: Sync, bits: 1, value: 1, about: "Member is in the right aggregator"}
  - {name: Aggregation, short: Agg, bits: 1, value: 1, about: "Member may be aggregated"}
  - {name: LACP Timeout, short: T, bits: 1, value: 1, about: "1 = short timeout: expect a LACPDU every second"}
  - {name: LACP Activity, short: A, bits: 1, value: 1, about: "1 = active: sends LACPDUs without waiting to hear one"}
```

`0b00111111` is 63. A member that stops collecting and distributing has stopped carrying traffic
even if its link is up.

Here is what both switches did when you pulled the cable.

```show
title: A member fails and its flows move
text: Simulated. The sw1–sw2 cable on sw2's eth2 is pulled while pc2 pings pc1.
tables:
  "sw2: members in use":
    columns: [member, state, carries]
    rows:
      - [eth1, up, "half the flows"]
      - [eth2, up, "half the flows, incl. the ping"]
simulate:
  - caption: The cable on sw2's eth2 is pulled. Both ends see the link go down at the same moment.
    links: {sw2:eth2: down}
    tables: {"sw2: members in use": {set: [[eth2, down, nothing]]}}
  - caption: Each side drops the failed member from its hash at once. Flows that hashed to eth2, including the ping, now hash onto eth1, the only member left. No ping is lost.
    send: [{path: [pc2, sw2, sw1, pc1], label: "ping on eth1", color: "#e8590c"}]
    tables: {"sw2: members in use": {set: [[eth1, up, "every flow"]]}}
  - caption: The LAG stayed up throughout, so spanning tree saw no change. Had the cable failed silently, LACP's fast timer would have removed it after three missed messages, three seconds.
    ports: {sw2:eth1: {text: "bond0 · 1 of 2", tone: warn}}
```

```quiz
question: "With the layer2 policy, why did all eight of pc2's UDP flows leave sw2 on the same cable?"
choices:
  - text: "layer2 hashes only the MAC addresses, and all eight flows had the same source and destination MAC"
    correct: true
    why: "The same inputs give the same hash and the same member. The flows differed only in their ports, which layer2 ignores."
  - text: "UDP can't be spread across a LAG"
    why: "After Task 1 the same UDP flows split about half and half. Protocol doesn't matter; the hashed fields do."
  - text: "sw1 told sw2 to use one cable"
    why: "Each side hashes its own sending direction. sw1's settings have no say in which member sw2 transmits on."
```

```quiz
question: "After Task 1, could sw1's traffic toward sw2 still all use one cable?"
choices:
  - text: "Yes: you only changed sw2's hash policy, and each side chooses its own sending direction"
    correct: true
    why: "Hashing is per direction. sw1 still uses its own policy for what it transmits, so its frames may still lump onto one member."
  - text: "No: the LAG uses one policy for both ends, set by LACP"
    why: "LACP doesn't carry the hash policy. The two ends needn't match and often don't."
  - text: "No: replies always use the same cable as the request"
    why: "The reply is hashed by the other switch, independently. It can take either member."
```

```quiz
question: "A LAG of two 10 Gbit/s cables carries one big backup copy between two servers. About how fast can it go?"
choices:
  - text: "About 10 Gbit/s, because one flow is hashed onto one member"
    correct: true
    why: "Every packet of the copy has the same addresses and ports, so they all take the same cable. The LAG adds capacity for many flows, not for one."
  - text: "About 20 Gbit/s with layer3+4 hashing"
    why: "layer3+4 spreads different flows; a single flow still has one set of ports and one hash."
  - text: "About 5 Gbit/s, because the flow alternates between the two cables"
    why: "A flow never alternates; that would reorder its packets. It uses one member at that member's full speed."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-lacp-lldp-hashing-frr
```

## Security lens

- Hashing is predictable. Someone who knows the policy can aim many flows at one member, fill it,
  and slow every other flow that hashes there, while the other cable sits idle.
- Notice it: one member's counters climbing much faster than the other's (the counter test, or
  `ip -s link show eth1` on `sw1`).
- Stop it: hash on more fields, rate-limit at the edge, and alarm on member imbalance.

## Further consideration

1. Why must the hash fields be things that don't change inside a flow? What goes wrong if you hash
   on the IP identification field or a packet counter?
2. A LAG has three members. One fails. Which flows move, and why do some hash schemes move more
   flows than strictly needed?

## Reference

- [IEEE 802.1AX-2020](https://standards.ieee.org/ieee/802.1AX/6768/): frame distribution and
  ordering within a conversation
- [Linux kernel: bonding driver](https://docs.kernel.org/networking/bonding.html):
  `xmit_hash_policy` (`layer2`, `layer3+4`)
- [Linux bonding documentation, `xmit_hash_policy`](https://docs.kernel.org/networking/bonding.html): the `layer2` and `layer3+4` formulas (Going deeper: the bond's hash)
- [Linux `include/uapi/linux/if_bonding.h` and `drivers/net/bonding/bond_3ad.c` (v6.8)](https://github.com/torvalds/linux/blob/v6.8/include/uapi/linux/if_bonding.h): `LACP_STATE_*` bits, `AD_FAST_PERIODIC_TIME` 1 s, `AD_SHORT_TIMEOUT_TIME` 3 s
- [Linux `drivers/net/bonding/bond_main.c` (v6.8)](https://github.com/torvalds/linux/blob/v6.8/drivers/net/bonding/bond_main.c): `bond_slave_netdev_event()` refreshes the usable-member list on `NETDEV_DOWN`/`NETDEV_CHANGE`; `__bond_xmit_hash()` and `bond_ip_hash()` for the worked layer3+4 example; `hash % count` picks the member
- Live output from this lab (kernel 6.8): `/proc/net/bonding/bond0` on `sw2`, the tx counters, `tcpdump -Q out` on `sw2`'s eth1 and eth2, an LACPDU capture, and `ping -i 0.01` through a pull of eth2
- [Linux kernel `drivers/net/bonding/bond_main.c`, `bond_eth_hash()` and `bond_ip_hash()`](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_main.c): the hash as the kernel computes it (Going deeper: the bond's hash)
