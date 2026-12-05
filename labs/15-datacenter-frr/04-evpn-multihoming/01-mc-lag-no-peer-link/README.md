# Multi-chassis LAG without a peer link

## Scenario

A single leaf switch is a single point of failure for every server plugged into it. Here server `h1` (`192.168.10.10/24`) is dual-homed across `leaf1` and `leaf2` using an Institute of Electrical and Electronics Engineers (IEEE) 802.3ad Link Aggregation Control Protocol (LACP) bond (`bond0`), while `h2` (`192.168.10.20/24`) sits single-homed on `leaf3`. The underlay, Ethernet Virtual Private Network (EVPN) Virtual Extensible LAN (VXLAN) overlay, and Media Access Control Virtual Routing and Forwarding (MAC-VRF) instance `tenant-a` are already running; in this lab you bring up a multi-chassis Link Aggregation Group (LAG) across `leaf1` and `leaf2` without any peer link between them.

The leaves run FRRouting (FRR) 10.4 on Linux. MAC-VRF `tenant-a` is the Linux bridge `br10` on each leaf, with L2 VXLAN Network Identifier (VNI) `10010` as the VXLAN device `vxlan10010` inside it. The server-facing LAG is a Linux **bond**, the same driver `h1` uses.

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Access interface |
|------|------|--------------|------------------|
| `leaf1` | Multihomed Leaf 1 | `10.255.0.11/32` | `eth3` → `h1 eth1` (in `bond1`) |
| `leaf2` | Multihomed Leaf 2 | `10.255.0.12/32` | `eth3` → `h1 eth2` (in `bond1`) |
| `leaf3` | Remote Leaf | `10.255.0.13/32` | `eth3` → `h2 eth1` (in `br10`) |
| `h1` | Dual-homed Server | — | `bond0` (`eth1` + `eth2`) `192.168.10.10/24` |

## Concepts for this lab

For the full background on EVPN multihoming, Ethernet Segments, Designated Forwarder (DF) election, Aliasing, and Mass Withdraw, read `dc-reading-evpn-multihoming`. Everything you need to build and understand this lab is taught here.

### Why EVPN multihoming replaced proprietary MC-LAG

Classic **Multi-Chassis Link Aggregation (MC-LAG)** required a dedicated physical peer link between every pair of top-of-rack leaves, proprietary protocols to synchronize Media Access Control (MAC) and Address Resolution Protocol (ARP) tables, and identical switch models and software versions on both sides. That peer link consumed expensive high-speed ports, created dangerous split-brain failure modes if the peer link broke while both leaves stayed alive, and capped server redundancy at exactly two switches.

**EVPN multihoming** (Request for Comments (RFC) 7432 §8) eliminates the dedicated peer link completely. Leaves coordinate purely through standard Border Gateway Protocol (BGP) EVPN messages routed over the existing spines. Because there is no proprietary state-sync channel, EVPN multihoming works across different switch vendors, scales naturally to three or four leaves per Ethernet Segment, and avoids split-brain peer-link failures altogether.

### How LACP bundles links across two independent leaves

From `h1`'s point of view, it runs standard IEEE 802.3ad / 802.1AX LACP (`bond0`) and expects to talk to a single logical switch. Every Link Aggregation Control Protocol Data Unit (LACPDU) carries the sender's **Actor System Priority** (2 bytes), **Actor System ID** (a 6-byte MAC address), and **Actor Key** (2 bytes), along with the echoed values of its peer.

When `h1` sends LACPDUs out both `eth1` and `eth2`, it compares the **Partner System Priority**, **Partner System MAC**, and **Partner Key** returned on each port. An LACP host places two physical links into the **same active aggregator** only when all three values match. If `leaf1` and `leaf2` both announce the same system MAC (`00:00:00:00:01:01`), the same priority (`100`) and the same key, both leaves impersonate one switch to `h1`, so `h1` bundles `eth1` and `eth2` into one active-active LAG and hashes outbound flows across both leaves.

On a Linux bond those values are bond options:

| LACP field | Linux bond option | Value here |
|---|---|---|
| Actor System ID | `ad_actor_system` | `00:00:00:00:01:01` on both leaves |
| Actor System Priority | `ad_actor_sys_prio` | `100` on both leaves |
| Actor Key | derived by the driver from the port speed and duplex (plus `ad_user_port_key`, default `0`) | `15` on both leaves, since both ports are alike |
| LACPDU interval | `lacp_rate fast` | every 1 second, 3-second timeout |

`lacp_rate fast` sends LACPDUs every second (3-second timeout) instead of every 30 seconds (90-second timeout), letting `h1` detect a silent uplink failure in three seconds. Once both links join the active aggregator, `bond0` hashes each outbound packet with its transmit hash policy (`layer3+4`: Internet Protocol (IP) addresses and ports), so every packet of one Transmission Control Protocol (TCP) flow stays in order on one uplink while parallel flows spread across both `leaf1` and `leaf2`.

Notice, however, that LACP alone is only the access-layer half of multihoming. Until we bind `bond1` to a shared EVPN Ethernet Segment in the next lab, `leaf1` and `leaf2` have no control-plane awareness that they share `h1`. If `h1` hashes Flow A up `leaf1` and Flow B up `leaf2`, both leaves advertise `h1`'s MAC in EVPN Route Type 2 with an all-zero Ethernet Segment Identifier (ESI), so remote `leaf3` sees `h1`'s MAC move back and forth between `10.255.0.11` and `10.255.0.12` (the MAC mobility sequence number climbs), and both leaves deliver a copy of every broadcast from `h2` down to `h1`.

Production dual-homed leaves also pair LACP with **uplink tracking**. If `leaf1` loses *all* of its spine uplinks while `eth3` to `h1` stays physically up, LACP would otherwise keep advertising an active partner and `h1` would blackhole half of its outbound traffic into an isolated leaf. FRR does this with `evpn mh uplink` on the spine-facing interfaces (next lab): when every uplink is down, zebra puts the Ethernet Segment's bond into **protodown**, so `h1`'s link goes down and `h1` shifts all its flows onto `leaf2`.

```mermaid
sequenceDiagram
  participant H as h1 (eth1, eth2)
  participant L1 as leaf1
  participant L2 as leaf2
  H->>L1: LACPDU from eth1
  H->>L2: LACPDU from eth2
  L1->>H: LACPDU (system 00:00:00:00:01:01, prio 100, key 15)
  L2->>H: LACPDU (system 00:00:00:00:01:01, prio 100, key 15)
  Note over H: Same partner on both ports
  Note over H: Both join Aggregator ID 1
```

### Reading the output in this lab

When you inspect `/proc/net/bonding/bond0` on `h1`:

| Field | Meaning |
|---|---|
| `MII Status: up` | Physical link carrier is up on that member (`eth1`, `eth2`) |
| `Aggregator ID` | Must be **identical** on both `eth1` and `eth2` (both links bundled active-active) |
| `Partner Mac Address` (and `system mac address` under `details partner lacp pdu`) | `00:00:00:00:01:01`: the shared system MAC of `leaf1` and `leaf2` |
| `Number of ports` under `Active Aggregator Info` | `2` once both links are bundled |

The same file exists on the leaves for their own bond: `/proc/net/bonding/bond1`.

## Before you start

- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: Virtual Extensible LAN (VXLAN), Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and BGP EVPN Route Types 2 and 3.
- `switching-lacp-lldp-frr`: LACP and IEEE 802.3ad link aggregation on Linux bonds.

Look at `h1`'s bond before you start. `h1` is sending LACPDUs, but nobody answers: `eth3` on the leaves is a plain interface, not in a bond.

```bash on:h1
grep -E "Number of ports|Partner Mac" /proc/net/bonding/bond0
```

```text
	Number of ports: 1
	Partner Mac Address: 00:00:00:00:00:00
```

## Why EVPN multihoming replaced proprietary MC-LAG

Without a peer link between `leaf1` and `leaf2`, LACP alone brings both of `h1`'s uplinks up, preparing the access layer for the EVPN Ethernet Segment in the next lab:

```mermaid
flowchart TD
  L1["leaf1 · VTEP 10.255.0.11<br/>bond1 (LACP sys-mac ...01:01)"]
  L2["leaf2 · VTEP 10.255.0.12<br/>bond1 (LACP sys-mac ...01:01)"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1"| H1
  L2 ---|"eth2"| H1
```

**Predict.** If you gave `leaf1` and `leaf2` different `ad_actor_system` values, how many links would `h1` place into the active aggregator of `bond0`?

**Task 1.** On both `leaf1` and `leaf2`, create LACP bond `bond1` with `eth3` as its member, the shared system MAC `00:00:00:00:01:01`, system priority `100`, fast LACP, and put `bond1` into MAC-VRF `tenant-a` (bridge `br10`).

A member must be down while it joins a bond, and the bond options must be set before the bond has members. In `leaf1`'s Linux shell:

```bash on:leaf1
ip link add bond1 type bond mode 802.3ad lacp_rate fast miimon 100 min_links 1 ad_actor_system 00:00:00:00:01:01 ad_actor_sys_prio 100
ip link set eth3 down
ip link set eth3 master bond1
ip link set bond1 master br10
ip link set eth3 up
ip link set bond1 up
```

```vendors
eos:
  cmd: |
    interface Port-Channel1
     lacp system-id 0000.0000.0101
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

The same on `leaf2`:

```bash on:leaf2
ip link add bond1 type bond mode 802.3ad lacp_rate fast miimon 100 min_links 1 ad_actor_system 00:00:00:00:01:01 ad_actor_sys_prio 100
ip link set eth3 down
ip link set eth3 master bond1
ip link set bond1 master br10
ip link set eth3 up
ip link set bond1 up
```

Inspect `h1`'s bond status (or run **Inspect h1 LACP bond0 status** in **Tests**):

```bash on:h1
cat /proc/net/bonding/bond0 | grep -E "Interface|MII Status|Number of ports|Partner Mac|Aggregator ID|system mac"
```

```text
MII Status: up
	Aggregator ID: 1
	Number of ports: 2
	Partner Mac Address: 00:00:00:00:01:01
Slave Interface: eth1
MII Status: up
Aggregator ID: 1
    system mac address: aa:c1:ab:eb:d4:8b
    system mac address: 00:00:00:00:01:01
Slave Interface: eth2
MII Status: up
Aggregator ID: 1
    system mac address: aa:c1:ab:eb:d4:8b
    system mac address: 00:00:00:00:01:01
```

Under each slave, the first `system mac address` is `h1`'s own (the actor), the second is what the leaf on that link announced (the partner): the same `00:00:00:00:01:01` on both. From a leaf's side:

```bash on:leaf1
grep -E "System priority|System MAC|Number of ports|Partner Mac" /proc/net/bonding/bond1
```

```text
System priority: 100
System MAC address: 00:00:00:00:01:01
	Number of ports: 1
	Partner Mac Address: aa:c1:ab:eb:d4:8b
```

### What happened

Both leaves sent identical LACP system MACs (`00:00:00:00:01:01`), priorities and keys, so `h1` placed both `eth1` and `eth2` into the same active aggregator. Each leaf's own `bond1` has just one port: neither leaf knows about the other. Right now `leaf1` and `leaf2` do not know they share a dual-homed host; without an EVPN Ethernet Segment, `h1`'s frames cause MAC moves and duplicate broadcasts. We wire up the Ethernet Segment next.

<details class="deeper"><summary>Going deeper: two "switches" with the same port number</summary>

Look at `details partner lacp pdu` under each slave on `h1`: both leaves report `port number: 1`, because each Linux bond numbers its own first member 1. Real switches pairing up for a multi-chassis LAG usually offset their port numbers so the host sees distinct ports on one partner. LACP on `h1` does not require it, and the Linux bond is content, but it is one of the small differences between two independent Linux bonds and a vendor's built-in multi-chassis LAG.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-mc-lag-no-peer-link-frr
```

## Security lens

- Without an EVPN Ethernet Segment coordinating the two leaves, a dual-homed host sending traffic on both uplinks triggers rapid MAC-move churn across the EVPN control plane.
- If a leaf loses all spine uplinks while `bond1` stays up, LACP keeps advertising an active partner and `h1` blackholes half of its outbound traffic into the isolated leaf.
- Notice it: on an isolated leaf, `cat /proc/net/bonding/bond1` still shows an active partner while `show bgp summary` shows no established neighbors.
- Stop it: pair the multi-chassis LAG with an EVPN Ethernet Segment and uplink tracking (`evpn mh uplink` on the spine-facing interfaces, next lab), which puts the bond into protodown if all spine uplinks fail.

## Further consideration

1. Why does removing the proprietary peer link let EVPN multihoming scale beyond two leaves (for example, quad-homing a server across four leaves)?
2. Suppose `leaf1` loses *both* spine uplinks while `leaf1–h1` stays physically up. How does uplink tracking prevent `leaf1` from blackholing half of `h1`'s traffic?

## Reference

- [RFC 7432 §8](https://www.rfc-editor.org/rfc/rfc7432#section-8): EVPN All-Active multihoming overview
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_actor_system`, `ad_actor_sys_prio`, `lacp_rate`
- [FRR 10.4 user guide: EVPN multihoming](https://docs.frrouting.org/en/latest/evpn.html#evpn-multihoming): how FRR uses Linux bonds as Ethernet Segments
