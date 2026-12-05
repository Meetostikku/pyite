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

**Fast failover on member loss.** When a cable loses physical carrier, both switches detect link
down immediately (`miimon 100` checks every 100 ms on Linux) and re-hash flows onto the surviving
member with near-zero packet loss. If a link fails silently while carrier stays up, LACP fast mode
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
Each flow still stuck to one cable. The catch: a single big flow, one backup copy between two
servers, can never use more than one member. A LAG of two 10 Gbit/s cables is 20 Gbit/s for many
flows, and 10 for one.

```show
title: Flows hashed onto members
text: Simulated. Each colour is one flow; it always takes the same cable.
simulate:
  - {from: sw2, to: sw1, label: "flow port 6001", color: "#e8590c", at: 0, every: 1.2, count: 3}
  - {from: sw2, to: sw1, label: "flow port 6002", color: "#c2255c", at: 0.4, every: 1.2, count: 3}
  - {from: sw2, to: sw1, label: "flow port 6003", color: "#2b8a3e", at: 0.8, every: 1.2, count: 3}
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
