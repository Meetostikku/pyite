# Multi-chassis LAG without a peer link

## Scenario

A single leaf switch is a single point of failure for every server plugged into it. Here server `h1` (`192.168.10.10/24`) is dual-homed across `leaf1` and `leaf2` using an Institute of Electrical and Electronics Engineers (IEEE) 802.3ad Link Aggregation Control Protocol (LACP) bond (`bond0`), while `h2` (`192.168.10.20/24`) sits single-homed on `leaf3`. The underlay, Ethernet Virtual Private Network (EVPN) Virtual Extensible LAN (VXLAN) overlay, and `mac-vrf tenant-a` are already running; in this lab you bring up a multi-chassis Link Aggregation Group (LAG) across `leaf1` and `leaf2` without any peer link between them.

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Access interface |
|------|------|--------------|------------------|
| `leaf1` | Multihomed Leaf 1 | `10.255.0.11/32` | `e1-3` → `h1 eth1` (`lag1`) |
| `leaf2` | Multihomed Leaf 2 | `10.255.0.12/32` | `e1-3` → `h1 eth2` (`lag1`) |
| `leaf3` | Remote Leaf | `10.255.0.13/32` | `e1-3` → `h2 eth1` (`tenant-a`) |
| `h1` | Dual-homed Server | — | `bond0` (`eth1` + `eth2`) `192.168.10.10/24` |

## Concepts for this lab

For the full background on EVPN multihoming, Ethernet Segments, Designated Forwarder (DF) election, Aliasing, and Mass Withdraw, read `dc-reading-evpn-multihoming`. Everything you need to build and understand this lab is taught here.

### Why EVPN multihoming replaced proprietary MC-LAG

Classic **Multi-Chassis Link Aggregation (MC-LAG)** required a dedicated physical peer link between every pair of top-of-rack leaves, proprietary protocols to synchronize Media Access Control (MAC) and Address Resolution Protocol (ARP) tables, and identical switch models and software versions on both sides. That peer link consumed expensive high-speed ports, created dangerous split-brain failure modes if the peer link broke while both leaves stayed alive, and capped server redundancy at exactly two switches.

**EVPN multihoming** (Request for Comments (RFC) 7432 §8) eliminates the dedicated peer link completely. Leaves coordinate purely through standard Border Gateway Protocol (BGP) EVPN messages routed over the existing spines. Because there is no proprietary state-sync channel, EVPN multihoming works across different switch vendors, scales naturally to three or four leaves per Ethernet Segment, and has no peer link whose loss could split the pair. (A leaf can still be cut off from the spines; the Security lens below covers that failure.)

### How LACP bundles links across two independent leaves

From `h1`'s point of view, it runs standard IEEE 802.3ad / 802.1AX LACP (`bond0`) and expects to talk to a single logical switch. Every Link Aggregation Control Protocol Data Unit (LACPDU) carries the sender's **Actor System Priority** (2 bytes, here `100`), **Actor System ID** (6-byte MAC address, here `00:00:00:00:01:01`), and **Actor Admin Key** (2 bytes, here `1`), along with the echoed values of its peer.

`h1` records the Actor values each leaf sends as its own **Partner System Priority**, **Partner System MAC** and **Partner Key** for that port, then compares them across `eth1` and `eth2`. An LACP host places two physical links into the **same active aggregator** only when all three values match identically. By configuring the exact same `system-id-mac` (`00:00:00:00:01:01`), `system-priority` (`100`), and `admin-key` (`1`) on `lag1` on both `leaf1` and `leaf2`, both leaves impersonate one switch to `h1`, so `h1` bundles `eth1` and `eth2` into a single active-active LAG and hashes outbound flows across both leaves.

Setting `interval FAST` sends LACPDUs every `1` second (3-second timeout) instead of the default `SLOW` interval of `30` seconds (90-second timeout), so a silent link failure is noticed in about three seconds rather than 90. Each end's timeout follows its own setting, so `h1` reacts that fast only if its bond also runs the fast rate. Once both `eth1` and `eth2` join the active aggregator, Linux `bond0` hashes each outbound packet using its transmit hash policy (typically Layer 2 MACs or Layer 3+4 Internet Protocol (IP) addresses and ports) so every packet of a single Transmission Control Protocol (TCP) flow stays in order on one uplink while parallel flows spread across both `leaf1` and `leaf2`—doubling effective server uplink bandwidth while surviving either leaf failing.

```show
title: The same LACP partner on both of h1's links
text: Simulated. LACPDUs every 1 s (interval FAST) between h1 and both leaves.
start:
  ports: {h1:eth1: {text: waiting, tone: muted}, h1:eth2: {text: waiting, tone: muted}}
simulate:
  - caption: h1 sends an LACPDU out each bond member, eth1 toward leaf1 and eth2 toward leaf2.
    send:
      - {from: h1, to: leaf1, label: "LACPDU · actor h1", color: "#1c7ed6"}
      - {from: h1, to: leaf2, label: "LACPDU · actor h1", color: "#1c7ed6"}
  - caption: Each leaf answers as actor with system priority 100, system ID 00:00:00:00:01:01 and key 1, the same values on both, because lag1 is configured identically.
    send:
      - {from: leaf1, to: h1, label: "sys 00:00:00:00:01:01 · key 1", color: "#1c7ed6"}
      - {from: leaf2, to: h1, label: "sys 00:00:00:00:01:01 · key 1", color: "#1c7ed6"}
  - caption: h1 sees one partner on both ports and puts eth1 and eth2 into the same aggregator. Its flows now hash across both leaves.
    ports: {h1:eth1: {text: "aggregator 1", tone: ok}, h1:eth2: {text: "aggregator 1", tone: ok}}
    send:
      - {from: h1, to: leaf1, label: "flow A", color: "#e8590c"}
      - {from: h1, to: leaf2, label: "flow B", color: "#c2255c"}
```

Notice, however, that LACP alone is only the access-layer half of multihoming. Until we bind `lag1` to a shared EVPN Ethernet Segment in the next lab, `leaf1` and `leaf2` have no control-plane awareness that they share `h1`. If `h1` hashes Flow A up `leaf1` and Flow B up `leaf2`, both leaves advertise `h1`'s MAC in EVPN Route Type 2 with an all-zero Ethernet Segment Identifier (ESI), causing remote `leaf3` to flap `h1`'s MAC back and forth between `10.255.0.11` and `10.255.0.12`, triggering duplicate-MAC protection, and causing `leaf1` and `leaf2` to deliver duplicate copies of every broadcast from `h2` down to `h1`.

```show
title: LACP without an Ethernet Segment, MAC flaps and duplicates
text: Simulated. What would happen if the fabric ran like this; the next lab adds the Ethernet Segment.
tables:
  "leaf3: h1's MAC":
    columns: [VTEP, ESI]
    rows: []
simulate:
  - caption: Flow A goes up eth1, so leaf1 learns h1's MAC and advertises a Type 2 with ESI all zeros, a single-homed host.
    send:
      - {from: h1, to: leaf1, label: "flow A", color: "#e8590c"}
      - {path: [leaf1, spine1, leaf3], label: "type 2 · h1 · ESI 0", color: "#1c7ed6", at: 0.6}
    tables: {"leaf3: h1's MAC": {set: [[10.255.0.11, all zeros]]}}
  - caption: Flow B goes up eth2. leaf2 learns the same MAC and advertises it too, as a move. leaf3 flips h1 to leaf2, and back again with the next flow A frame, a MAC flap.
    send:
      - {from: h1, to: leaf2, label: "flow B", color: "#c2255c"}
      - {path: [leaf2, spine2, leaf3], label: "type 2 · h1 · moved", color: "#c92a2a", at: 0.6}
    tables: {"leaf3: h1's MAC": {del: [10.255.0.11], set: [[10.255.0.12, all zeros]]}}
  - caption: h2 sends a broadcast. Both leaves receive a copy and both send it down to h1, which gets every broadcast twice.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "bcast copy 1", color: "#e8590c"}
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "bcast copy 2", color: "#e8590c"}
```

Production dual-homed leaves also pair LACP with **uplink tracking** (called operational groups on SR Linux). If `leaf1` loses *all* of its spine uplinks while `ethernet-1/3` to `h1` stays physically up, LACP would otherwise keep advertising an active partner and `h1` would blackhole half of its outbound traffic into an isolated leaf. Uplink tracking monitors spine BGP or interface state and automatically brings down `lag1` when zero spine uplinks remain, forcing `h1` to shift 100% of its flows onto `leaf2` within seconds.

```show
title: Uplink tracking, an isolated leaf steps aside
text: Simulated. leaf1 loses both spine uplinks while its link to h1 stays up.
simulate:
  - caption: Both of leaf1's spine links fail. leaf1 can no longer reach anything, yet its LACP link to h1 is healthy.
    links: {leaf1:e1-1: down, leaf1:e1-2: down}
  - caption: Without tracking, h1 keeps hashing flows onto eth1 and leaf1 drops them.
    send: [{from: h1, to: leaf1, label: "flow A", color: "#e8590c", drop: "no uplinks"}]
  - caption: With an operational group tracking the uplinks, leaf1 brings lag1 down. h1 removes eth1 from the bond and sends everything via leaf2.
    links: {h1:eth1: down}
    send: [{path: [h1, leaf2, spine1, leaf3, h2], label: "flow A · via leaf2", color: "#e8590c"}]
```

```mermaid
sequenceDiagram
  participant H as h1 (eth1, eth2)
  participant L1 as leaf1
  participant L2 as leaf2
  H->>L1: LACPDU from eth1
  H->>L2: LACPDU from eth2
  L1->>H: LACPDU (system 00:00:00:00:01:01, key 1)
  L2->>H: LACPDU (system 00:00:00:00:01:01, key 1)
  Note over H: Same partner on both ports
  Note over H: Both join Aggregator ID 1
```

### Reading the `show` output in this lab

When you inspect `/proc/net/bonding/bond0` on `h1`:

| Field | Meaning |
|---|---|
| `MII Status: up` | Physical link carrier is up on that member (`eth1`, `eth2`) |
| `Aggregator ID` | Must be **identical** on both `eth1` and `eth2` (proving both links are bundled active-active) |
| `Partner Mac Address` | Must show `00:00:00:00:01:01` on both links (matching `system-id-mac` on `leaf1` and `leaf2`) |

<details class="deeper"><summary>Going deeper: LACP state flags and how a Linux bond picks its aggregator</summary>

A link carries traffic only when both ends have agreed, and each LACPDU says how far that agreement has got in one byte of state flags. The flags, from bit 0 upward, as the Linux kernel defines them in `if_bonding.h`:

| Bit | Flag | Set when |
|---|---|---|
| 0 | Activity | The port sends LACPDUs on its own (active mode), not only in reply |
| 1 | Timeout | The port uses the short timeout (fast rate) |
| 2 | Aggregation | The port may be bundled with others |
| 3 | Synchronization | The port is attached to the right aggregator |
| 4 | Collecting | The port accepts incoming frames |
| 5 | Distributing | The port sends outgoing frames |
| 6 | Defaulted | No LACPDU received; the port is using default partner values |
| 7 | Expired | The partner timed out |

So a healthy, active, slow-rate port reports `61` (bits 0, 2, 3, 4, 5) and the same port at the fast rate reports `63`. If your bond's `/proc/net/bonding/bond0` shows a numeric port state for the actor or partner, decode it with this table. A port stuck with Defaulted set has heard nothing; a port without Synchronization has heard a partner it cannot aggregate with.

The partner identity a host compares is what the other end sends as its *Actor* values: `h1` stores each leaf's Actor System Priority, System ID and Key as its own Partner fields, and only ports with identical Partner fields can share an aggregator. When they differ, the Linux bond builds one aggregator per partner but can use only one at a time. Its `ad_select` option chooses which: the default, `stable`, picks the aggregator with the most bandwidth and switches only when every port in the active one goes down (Linux kernel bonding documentation). That is why a mismatch shows up as one link working and the other sitting idle, with a different `Aggregator ID`.

</details>

## Before you start

- `dc-evpn-vxlan-l2-route-type-2-forwarding`: Virtual Extensible LAN (VXLAN), Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and BGP EVPN Route Types 2 and 3.
- `switching-lacp-lldp`: LACP and IEEE 802.3ad link aggregation.

## Why EVPN multihoming replaced proprietary MC-LAG

Without a peer link between `leaf1` and `leaf2`, LACP alone brings both of `h1`'s uplinks up—preparing the access layer for the EVPN Ethernet Segment in the next lab:

```mermaid
flowchart TD
  L1["leaf1 · VTEP 10.255.0.11<br/>lag1 (LACP sys-mac ...01:01)"]
  L2["leaf2 · VTEP 10.255.0.12<br/>lag1 (LACP sys-mac ...01:01)"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1"| H1
  L2 ---|"eth2"| H1
```

**Predict.** If you gave `leaf1` and `leaf2` different `system-id-mac` values on `lag1`, how many links would `h1` place into the active aggregator of `bond0`?

**Task 1.** On both `leaf1` and `leaf2`, configure LACP `lag1` with `ethernet-1/3` as its member, shared `system-id-mac 00:00:00:00:01:01`, `admin-key 1`, `interval FAST`, and bind bridged subinterface `lag1.0` into `mac-vrf tenant-a`.

```on:leaf1
enter candidate
set / interface ethernet-1/3 ethernet aggregate-id lag1
set / interface lag1 admin-state enable
set / interface lag1 vlan-tagging false
set / interface lag1 subinterface 0 type bridged
set / interface lag1 subinterface 0 admin-state enable
set / interface lag1 lag lag-type lacp
set / interface lag1 lag min-links 1
set / interface lag1 lag lacp interval FAST
set / interface lag1 lag lacp lacp-mode ACTIVE
set / interface lag1 lag lacp admin-key 1
set / interface lag1 lag lacp system-id-mac 00:00:00:00:01:01
set / interface lag1 lag lacp system-priority 100
set / network-instance tenant-a interface lag1.0
commit now
```

```vendors
eos:
  cmd: |
    interface Port-Channel1
     lacp system-id 0000.0000.0101
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```on:leaf2
enter candidate
set / interface ethernet-1/3 ethernet aggregate-id lag1
set / interface lag1 admin-state enable
set / interface lag1 vlan-tagging false
set / interface lag1 subinterface 0 type bridged
set / interface lag1 subinterface 0 admin-state enable
set / interface lag1 lag lag-type lacp
set / interface lag1 lag min-links 1
set / interface lag1 lag lacp interval FAST
set / interface lag1 lag lacp lacp-mode ACTIVE
set / interface lag1 lag lacp admin-key 1
set / interface lag1 lag lacp system-id-mac 00:00:00:00:01:01
set / interface lag1 lag lacp system-priority 100
set / network-instance tenant-a interface lag1.0
commit now
```

Inspect `h1`'s bond status (or run **Inspect h1 LACP bond0 status** in **Tests**):

```bash on:h1
cat /proc/net/bonding/bond0 | grep -E "Interface|MII Status|Partner Mac|Aggregator ID"
```

### What happened

Because both leaves sent identical LACP System MACs (`00:00:00:00:01:01`) and keys, `h1` placed both `eth1` and `eth2` into the same active aggregator. Right now, however, `leaf1` and `leaf2` do not know they share a dual-homed host—without an EVPN Ethernet Segment, `h1`'s frames would cause MAC flapping and duplicate broadcasts. We wire up the Ethernet Segment next.

```quiz
question: "leaf1 sends system-id-mac 00:00:00:00:01:01 and leaf2 sends 00:00:00:00:02:02 on lag1. How many links does h1 put in its active aggregator?"
choices:
  - text: "One; the other link sees a different partner and can't join"
    correct: true
    why: "LACP aggregates only links that report the same partner system and key."
  - text: "Two, because both are LACP-enabled"
    why: "Both must also report the same partner; different system IDs look like two switches."
  - text: "None, LACP refuses to start"
    why: "Each link negotiates fine on its own; they just end up in different aggregators."
```

```quiz
question: "After Task 1, both links are in bond0. What is still missing before dual-homing works cleanly across the fabric?"
choices:
  - text: "An EVPN Ethernet Segment, so leaf1 and leaf2 know they share h1"
    correct: true
    why: "LACP is only the access side; without a shared ESI, h1's MAC flaps between leaves and broadcasts reach h1 twice."
  - text: "A peer link between leaf1 and leaf2"
    why: "EVPN multihoming replaces the peer link with BGP signalling over the spines."
  - text: "Nothing; LACP handles everything"
    why: "LACP can't tell the leaves about each other or elect a Designated Forwarder."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-mc-lag-no-peer-link
```

## Security lens

- Without an EVPN Ethernet Segment coordinating the two leaves, a dual-homed host sending traffic on both uplinks triggers rapid MAC-move churn across the EVPN control plane.
- If a leaf loses all spine uplinks while `lag1` stays up, LACP keeps advertising an active partner and `h1` blackholes half of its outbound traffic into the isolated leaf.
- Notice it: `show lag lag1` shows `oper-state up` on an isolated leaf with zero established BGP neighbors.
- Stop it: pair the multi-chassis LAG with an EVPN Ethernet Segment (next lab) and uplink tracking (operational groups) that brings down `lag1` if all spine uplinks fail.

## Further consideration

1. Why does removing the proprietary peer link let EVPN multihoming scale beyond two leaves (for example, quad-homing a server across four leaves)?
2. Suppose `leaf1` loses *both* spine uplinks while `leaf1–h1` stays physically up. How does uplink tracking prevent `leaf1` from blackholing half of `h1`'s traffic?

## Reference

- [RFC 7432 §8](https://www.rfc-editor.org/rfc/rfc7432#section-8): EVPN All-Active multihoming overview
- [Nokia SR Linux 25.10 EVPN Multihoming Guide](https://documentation.nokia.com/srlinux/): `lag1` LACP `system-id-mac` and `admin-key` configuration
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_select`, `lacp_rate`
- [Linux `include/uapi/linux/if_bonding.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): `LACP_STATE_*` flag bits; [`include/net/bond_3ad.h`](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h): the 110-byte `lacpdu` structure
- [Extreme Networks SLX-OS 20.5.1 Layer 2 Configuration Guide, "Configuring the LACP timeout period"](https://documentation.extremenetworks.com/slxos/sw/20xx/20.5.1/l2config/GUID-67DF739B-2115-4055-92BE-D1DB02F72B70.shtml): short timeout 3 s (1 s PDUs), long timeout 90 s (30 s PDUs), as in IEEE 802.1AX
- [Linux kernel bonding documentation](https://docs.kernel.org/networking/bonding.html): `lacp_rate` asks the link partner to send LACPDUs every 30 s (slow, the default) or every 1 s (fast)
