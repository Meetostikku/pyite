# Multi-chassis LAG without a peer link

## Introduction

**What multihoming is.** A server plugged into one leaf is cut off when that leaf fails. So the
server gets two cables, one to each of two leaves, bundled into one logical link: a Link
Aggregation Group (LAG). The server must believe both cables end on one switch. The two leaves are
separate boxes, and they have to agree on how to act as one.

**The problem it solves.** Classic Multi-Chassis LAG (MC-LAG) products pay for that agreement with
a peer link between the two leaves, a vendor's own protocol over it, matching switch models, and
exactly two leaves per group; NVIDIA's guide for Cumulus Linux documents all of these
([NVIDIA MLAG guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/)).
Ethernet Virtual Private Network (EVPN) multihoming does without the peer link: the leaves
coordinate with Border Gateway Protocol (BGP) routes over the spines they already use
([Request for Comments (RFC) 7432 §8](https://www.rfc-editor.org/rfc/rfc7432.html#section-8)).

**Where it came from.** The first link aggregation standard, Institute of Electrical and Electronics Engineers (IEEE) 802.3ad, was approved in March 2000 ([IEEE 802.3ad task force](https://www.ieee802.org/3/ad/)). Links that end on more than one device came into the standard with its 2014 revision ([IEEE 802.1AX-2014](https://www.ieee802.org/1/pages/802.1AX-2014.html)).
For EVPN, working without a dedicated link between the leaves was a written requirement before the
protocol was finished ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)).
The reading `dc-reading-evpn-multihoming` tells how the two drafts of 2010 became EVPN.

**Where this lab fits.** This is the first of four labs in the EVPN multihoming series of the data
center module. You bring up the bundle across `leaf1` and `leaf2` and make both leaves look like one
switch to the server. The next labs make the leaves cooperate:
`dc-evpn-multihoming-esi-type-4-type-1` names the shared link, `dc-evpn-multihoming-df-election`
picks which leaf floods to the server, and `dc-evpn-multihoming-aliasing-mass-withdraw` spreads
traffic and recovers from a failure.

## Before you start

<!-- only: srl -->
- `dc-evpn-vxlan-l2-route-type-2-forwarding`: Ethernet Virtual Private Network (EVPN) over Virtual Extensible LAN (VXLAN), Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Border Gateway Protocol (BGP) EVPN Route Types 2 and 3. You should know how a leaf advertises a server's MAC address and how it floods a broadcast to the other leaves.
- `switching-lacp-lldp`: Link Aggregation Control Protocol (LACP) and Institute of Electrical and Electronics Engineers (IEEE) 802.3ad link aggregation. The parts this lab uses are explained again below.
<!-- /only -->
<!-- only: frr -->
- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: Ethernet Virtual Private Network (EVPN) over Virtual Extensible LAN (VXLAN), Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Border Gateway Protocol (BGP) EVPN Route Types 2 and 3. You should know how a leaf advertises a server's MAC address and how it floods a broadcast to the other leaves.
- `switching-lacp-lldp-frr`: Link Aggregation Control Protocol (LACP) and Institute of Electrical and Electronics Engineers (IEEE) 802.3ad link aggregation on Linux bonds. The parts this lab uses are explained again below.
<!-- /only -->

## Scenario

<!-- only: srl -->
A single leaf switch is a single point of failure for every server plugged into it. So here server `h1` (`192.168.10.10/24`) is dual-homed: it connects to both `leaf1` and `leaf2` with an IEEE 802.3ad LACP bond (`bond0`). Server `h2` (`192.168.10.20/24`) sits single-homed on `leaf3`. The underlay, the EVPN VXLAN overlay and `mac-vrf tenant-a` are already running.
<!-- /only -->
<!-- only: frr -->
A single leaf switch is a single point of failure for every server plugged into it. So here server `h1` (`192.168.10.10/24`) is dual-homed: it connects to both `leaf1` and `leaf2` with an IEEE 802.3ad LACP bond (`bond0`). Server `h2` (`192.168.10.20/24`) sits single-homed on `leaf3`. The underlay, the EVPN VXLAN overlay and MAC-VRF `tenant-a` are already running.
<!-- /only -->

<!-- only: srl -->
In this lab you bring up a multi-chassis Link Aggregation Group (LAG) across `leaf1` and `leaf2`, with no peer link between them. A LAG makes several links act as one logical link. A *bond* is what Linux calls it, so the server has a bond and the leaves have a LAG.
<!-- /only -->
<!-- only: frr -->
In this lab you bring up a multi-chassis Link Aggregation Group (LAG) across `leaf1` and `leaf2`, with no peer link between them. A LAG makes several links act as one logical link.

The leaves run FRRouting (FRR) 10.4 on Linux. MAC-VRF `tenant-a` is the Linux bridge `br10` on each leaf, with L2 VXLAN Network Identifier (VNI) `10010` as the VXLAN device `vxlan10010` inside it. The server-facing LAG is a Linux **bond**, which is what Linux calls a LAG. It is the same driver `h1` uses.
<!-- /only -->

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Access interface |
|------|------|--------------|------------------|
<!-- only: srl -->
| `leaf1` | Multihomed Leaf 1 | `10.255.0.11/32` | `e1-3` → `h1 eth1` (`lag1`) |
| `leaf2` | Multihomed Leaf 2 | `10.255.0.12/32` | `e1-3` → `h1 eth2` (`lag1`) |
| `leaf3` | Remote Leaf | `10.255.0.13/32` | `e1-3` → `h2 eth1` (`tenant-a`) |
<!-- /only -->
<!-- only: frr -->
| `leaf1` | Multihomed Leaf 1 | `10.255.0.11/32` | `eth3` → `h1 eth1` (in `bond1`) |
| `leaf2` | Multihomed Leaf 2 | `10.255.0.12/32` | `eth3` → `h1 eth2` (in `bond1`) |
| `leaf3` | Remote Leaf | `10.255.0.13/32` | `eth3` → `h2 eth1` (in `br10`) |
<!-- /only -->
| `h1` | Dual-homed Server | — | `bond0` (`eth1` + `eth2`) `192.168.10.10/24` |

## Concepts for this lab

The reading lesson `dc-reading-evpn-multihoming` covers EVPN multihoming in full: Ethernet Segments, Designated Forwarder (DF) election, aliasing and mass withdraw. Everything this lab needs is taught here.

### Why EVPN multihoming replaced proprietary MC-LAG

**The old way.** Classic **Multi-Chassis Link Aggregation (MC-LAG)** lets a server bundle links to two top-of-rack leaves. MC-LAG products work in their own ways, and so their costs differ. NVIDIA's guide for Cumulus Linux 5.9, for example, documents these ([NVIDIA MLAG guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/)):

- A peer link between the two leaves, which uses up ports on both.
- A service on both leaves that exchanges state over that link. It is the vendor's own. Both leaves must be the same switch model and run the same software release.
- A backup path between the leaves, for the time when the peer link is down but both leaves are still alive.
- Exactly two leaves per group.

**Not every design has all of these limits.** An open protocol for the same job can run without dedicated links (see the fold below). A peer link is a design choice, then, and EVPN chose to do without.

<details class="deeper"><summary>Going deeper: an open protocol for the peer link's job</summary>

An open protocol for the job of the peer link appeared in 2014. Request for Comments (RFC) 7275, from June 2014, lets a group of provider edge routers coordinate their redundancy. Its messages can use dedicated links or cross the shared core network ([RFC 7275 §3.2](https://www.rfc-editor.org/rfc/rfc7275.html#section-3.2)).

</details>

**The fix.** **EVPN multihoming** (Request for Comments (RFC) 7432 §8) removes the peer link completely. The leaves coordinate only through standard BGP EVPN messages, routed over the spines they already use. Working without a dedicated link was a written requirement for EVPN before the protocol was finished ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)).

With an open standard in place of a private sync channel, leaves from different vendors can share a server, provided each implements it. A group can have more than two leaves; how many depends on the product. And there is no peer link whose loss could split the pair. (A leaf can still be cut off from the spines; the Security lens below covers that failure.)

**What it costs.** The work moves to the rest of the fabric. Each leaf keeps its own VXLAN address, so a remote leaf must be able to point one server's MAC address at a list of leaves. The FRRouting project calls that a new dataplane construct, MAC-ECMP ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)). You will meet that list in the aliasing lab. The leaves also learn about each other only as fast as BGP tells them.

### How LACP bundles links across two independent leaves

**The plain idea.** `h1` runs a standard IEEE 802.3ad / 802.1AX LACP bond (`bond0`). It expects both its links to end on one logical switch. It checks that by comparing what the far end of each link says about itself. If two leaves say exactly the same thing, `h1` can't tell them apart, and it bundles both links.

<!-- only: srl -->
**What each end says.** Every Link Aggregation Control Protocol Data Unit (LACPDU) carries three values that identify its sender, the *Actor*. It also echoes the values it last heard from its peer.

| Field | Size | Value on both leaves here |
|---|---|---|
| Actor System Priority | 2 bytes | `100` |
| Actor System ID | 6 bytes, a MAC address | `00:00:00:00:01:01` |
| Actor Key | 2 bytes | `1` |
<!-- /only -->
<!-- only: frr -->
**What each end says.** Every Link Aggregation Control Protocol Data Unit (LACPDU) carries three values that identify its sender, the *Actor*: the **Actor System Priority** (2 bytes), the **Actor System ID** (a 6-byte MAC address) and the **Actor Key** (2 bytes). It also echoes the values it last heard from its peer.
<!-- /only -->

**How `h1` decides.** `h1` stores the Actor values each leaf sends as that port's **Partner System Priority**, **Partner System MAC** and **Partner Key**.

<!-- only: srl -->
Then it compares `eth1` with `eth2`. An *aggregator* is the bundle those links join, and a bond uses one aggregator at a time, the active one. An LACP host puts two links into the **same active aggregator** only when all three values match exactly. In Task 1 you configure the same `system-id-mac` (`00:00:00:00:01:01`), `system-priority` (`100`) and `admin-key` (`1`) on `lag1` on both leaves. Both leaves then impersonate one switch. `h1` bundles `eth1` and `eth2` into one active-active LAG and hashes its outbound flows across both leaves.
<!-- /only -->
<!-- only: frr -->
Then it compares `eth1` with `eth2`. An *aggregator* is the bundle those links join, and a bond uses one aggregator at a time, the active one. An LACP host puts two links into the **same active aggregator** only when all three values match. Say `leaf1` and `leaf2` both announce the same system MAC (`00:00:00:00:01:01`), the same priority (`100`) and the same key. Both leaves then impersonate one switch. `h1` bundles `eth1` and `eth2` into one active-active LAG and hashes its outbound flows across both leaves.
<!-- /only -->

<!-- only: srl -->
**Why set all three by hand?** Because left alone, two leaves would differ. Without a system MAC on the LAG, SR Linux uses the one set for the whole switch. Without a key, each leaf assigns its own number, starting from 32768 ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/interfaces/srl_nokia-lacp.yang)).
<!-- /only -->
<!-- only: frr -->
On a Linux bond those values are bond options:
<!-- /only -->

<!-- only: srl -->
Nokia therefore requires the same system ID, priority and key on every leaf that shares a server through LACP ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). Nothing compares the two configurations for you. The only sign of a mismatch is a link that stays out of the bond.
<!-- /only -->
<!-- only: frr -->
| LACP field | Linux bond option | Value here |
|---|---|---|
| Actor System ID | `ad_actor_system` | `00:00:00:00:01:01` on both leaves |
| Actor System Priority | `ad_actor_sys_prio` | `100` on both leaves |
| Actor Key | derived by the driver from the port speed and duplex (plus `ad_user_port_key`, default `0`) | `15` on both leaves, since both ports are alike |
| LACPDU interval | `lacp_rate fast` | every 1 second, 3-second timeout |
<!-- /only -->

<!-- only: srl -->
**How fast.** With `interval FAST`, LACPDUs go every `1` second with a 3-second timeout. The default, `SLOW` (SR Linux's default per the [Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/interfaces/srl_nokia-lacp.yang)), is every `30` seconds with a 90-second timeout; the timeout is three times the sending interval ([vendor description of the LACP timers](https://docs.ipinfusion.com/ron-6.3.2-configuration-guide/OcNOS-RON/Layer2-CR/LACPCLIcmds.034.11.html)).
<!-- /only -->
<!-- only: frr -->
**Why set the first two by hand?** Because left alone, two leaves would differ. Without a system MAC in the options, a Linux bond uses its own MAC address, which is different on every machine.
<!-- /only -->

<!-- only: srl -->
So a silent link failure is noticed in about three seconds rather than 90. Each end's timeout follows its own setting: `h1` reacts that fast only if its bond also runs the fast rate. The price is thirty times as many LACPDUs. A cable that is pulled doesn't need any of this, because the port itself goes down.
<!-- /only -->
<!-- only: frr -->
The key takes care of itself as long as both ports run at the same speed and duplex, because the driver builds it from those ([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)). That also means that a 10-gigabit port on one leaf and a 25-gigabit port on the other would never share a bond. Nothing compares the two leaves' settings for you. The only sign of a mismatch is a link that stays out of the bond.
<!-- /only -->

<!-- only: srl -->
**How traffic spreads.** Once both links are in the active aggregator, `bond0` picks a link for each outbound packet with its transmit hash policy. The policy typically hashes Layer 2 MAC addresses, or Layer 3+4 Internet Protocol (IP) addresses and ports. Every packet of one Transmission Control Protocol (TCP) flow gets the same hash, so the flow stays in order on one uplink. Parallel flows spread across `leaf1` and `leaf2`. The server doubles its total uplink bandwidth and survives either leaf failing.
<!-- /only -->
<!-- only: frr -->
**How fast.** `lacp_rate fast` on a leaf's bond asks `h1` to send its LACPDUs every second, with a 3-second timeout, instead of every 30 seconds with a 90-second timeout. So a leaf notices a silent link failure within three seconds. `h1` notices as fast only if its own bond also uses `lacp_rate fast`, which asks the leaves to send every second. The price is thirty times as many LACPDUs. A cable that is pulled doesn't need any of this, because the port itself goes down.

**How traffic spreads.** Once both links are in the active aggregator, `bond0` picks a link for each outbound packet with its transmit hash policy (`layer3+4`: Internet Protocol (IP) addresses and ports). Every packet of one Transmission Control Protocol (TCP) flow gets the same hash, so the flow stays in order on one uplink. Parallel flows spread across `leaf1` and `leaf2`.
<!-- /only -->

**What the standard leaves open.** Link aggregation doesn't prescribe a hash. Its one rule for spreading traffic is that the frames of a flow must arrive in order, so each end picks its own method ([RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1)).

Two things follow. A single flow never gets more than one link's bandwidth, however many links the bond has ([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)). And the two directions of one conversation may use different links, because h1 decides one and the fabric decides the other. You will see that in a capture below.

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: The same LACP partner on both of h1's links
text: Simulated. LACPDUs every 1 s (lacp_rate fast) between h1 and both leaves.
start:
  ports: {h1:eth1: {text: waiting, tone: muted}, h1:eth2: {text: waiting, tone: muted}}
simulate:
  - caption: h1 sends an LACPDU out each bond member, eth1 toward leaf1 and eth2 toward leaf2.
    send:
      - {from: h1, to: leaf1, label: "LACPDU · actor h1", color: "#1c7ed6"}
      - {from: h1, to: leaf2, label: "LACPDU · actor h1", color: "#1c7ed6"}
  - caption: Each leaf answers as actor with system priority 100, system ID 00:00:00:00:01:01 and key 15, the same values on both, because bond1 is configured alike on both.
    send:
      - {from: leaf1, to: h1, label: "sys 00:00:00:00:01:01 · key 15", color: "#1c7ed6"}
      - {from: leaf2, to: h1, label: "sys 00:00:00:00:01:01 · key 15", color: "#1c7ed6"}
  - caption: h1 sees one partner on both ports and puts eth1 and eth2 into the same aggregator. Its flows now hash across both leaves.
    ports: {h1:eth1: {text: "aggregator 1", tone: ok}, h1:eth2: {text: "aggregator 1", tone: ok}}
    send:
      - {from: h1, to: leaf1, label: "flow A", color: "#e8590c"}
      - {from: h1, to: leaf2, label: "flow B", color: "#c2255c"}
```
<!-- /only -->

<!-- only: srl -->
This is what `h1` itself reports, in `/proc/net/bonding/bond0`, before and after the leaves agree:
<!-- /only -->
<!-- only: frr -->
**What LACP can't do.** LACP is only the access half of multihoming. Until the next lab binds `bond1` to a shared EVPN Ethernet Segment, `leaf1` and `leaf2` don't know they share `h1`. Say `h1` hashes flow A up `leaf1` and flow B up `leaf2`. Both leaves then advertise `h1`'s MAC in an EVPN Route Type 2, each with an all-zero Ethernet Segment Identifier (ESI).
<!-- /only -->

<!-- only: srl -->
```show
title: h1's bond, before and after both leaves send the same partner
text: The two bond0 readings from this lab's run, printed further down.
simplifies: Both outputs filtered with grep to the lines that matter; h1's own MAC address differs per deploy.
scene: {type: terminal, host: "root@h1: /proc/net/bonding", prompt: "#", from: "dc-evpn-multihoming-mc-lag-no-peer-link, /proc/net/bonding/bond0 printed below"}
simulate:
  - caption: "Before Task 1 the leaves don't speak LACP. Each of h1's links sits in its own aggregator (1 and 2), and the partner is all zeros: h1 has heard nothing back."
    run:
      cmd: grep -E "Slave Interface|Aggregator ID|Number of ports|port state|system mac" bond0
      out: |
        	Aggregator ID: 2
        	Number of ports: 1
        Slave Interface: eth1
        Aggregator ID: 1
            system mac address: aa:c1:ab:a9:8a:7d
            port state: 71
            system mac address: 00:00:00:00:00:00
            port state: 0
      hl: {"Number of ports: 1": warn, "system mac address: 00:00:00:00:00:00": bad}
  - caption: "eth2 reads the same: its own aggregator, 2, which is the one the bond uses, with one port, and still no partner."
    run:
      out: |
        Slave Interface: eth2
        Aggregator ID: 2
            system mac address: aa:c1:ab:a9:8a:7d
            port state: 79
            system mac address: 00:00:00:00:00:00
            port state: 0
      hl: {"Aggregator ID: 2": warn}
  - caption: "After Task 1 both leaves send the same system ID, 00:00:00:00:01:01. h1 sees one partner on both links, so both join aggregator 1: one bond, two leaves."
    run:
      cmd: cat bond0 | grep -E "Interface|MII Status|Partner Mac|Aggregator ID"
      out: |
        MII Status: up
        	Aggregator ID: 1
        	Partner Mac Address: 00:00:00:00:01:01
        Slave Interface: eth1
        MII Status: up
        Aggregator ID: 1
        Slave Interface: eth2
        MII Status: up
        Aggregator ID: 1
      hl: {"Partner Mac Address: 00:00:00:00:01:01": ok}
```
<!-- /only -->
<!-- only: frr -->
So remote `leaf3` sees `h1`'s MAC move back and forth between `10.255.0.11` and `10.255.0.12`, and its MAC Mobility sequence number climbs. And both leaves deliver a copy of every broadcast from `h2` down to `h1`. You will see both for real after Task 1.
<!-- /only -->

<!-- only: srl -->
**What LACP can't do.** LACP is only the access half of multihoming. Until the next lab binds `lag1` to a shared EVPN Ethernet Segment, `leaf1` and `leaf2` don't know they share `h1`. Say `h1` hashes flow A up `leaf1` and flow B up `leaf2`. Both leaves then advertise `h1`'s MAC in an EVPN Route Type 2, each with an all-zero Ethernet Segment Identifier (ESI).

To the fabric, that looks like a host moving between two single-homed ports. RFC 7432 §15 handles a move with a **MAC Mobility** sequence number. The leaf that newly learns the MAC advertises it with a sequence one higher than the route it heard. Everyone, the old leaf included, follows the higher number. So remote `leaf3` flips `h1`'s MAC between `10.255.0.11` and `10.255.0.12`, and the sequence climbs with every flip.

RFC 7432 §15.1 adds a brake: a MAC that moves N times within M seconds (defaults 5 and 180) counts as a duplicate, and is no longer advertised until an operator steps in.
<!-- /only -->
<!-- only: frr -->
**Where the sequence number comes from.** To the fabric, this looks like a host that moves between two single-homed ports. The leaf that newly learns the MAC advertises it with a number one higher than in the route it heard, and everyone follows the higher number.
<!-- /only -->

**Why a number, and not just the newest route?** A MAC can move back and forth between the same two places, and each move means a withdrawal and a new route. These cross several BGP routers on the way. The number lets every leaf follow them correctly ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)).

<!-- only: srl -->
The brake was meant for something else than this lab's fault: two hosts set up by mistake with the same MAC address, which would push the number up without end ([RFC 7432 §15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.1)). Here one healthy server can trip the same alarm, because the leaves were never told that it has two links.

**SR Linux's version of the brake** is on by default, with the same 5 moves in 3 minutes. It doesn't wait for an operator: after 9 minutes it forgets the MAC and starts counting again. In the meantime the leaf keeps the MAC where it was, and drops frames that arrive from it on another port ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang)).

It counts moves that involve a leaf's own ports. A move from one remote leaf to another doesn't count, so leaf3 only follows along ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).

**And duplicates.** On top of the moves, both leaves can forward the same broadcast from `h2` down to `h1`. You will see the moves for real after Task 1.
<!-- /only -->
<!-- only: frr -->
RFC 7432 also has a brake, duplicate detection. It was meant for something else than this lab's fault: two hosts set up by mistake with the same MAC address, which would push the number up without end ([RFC 7432 §15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.1)). Here one healthy server can trip the same alarm, because the leaves were never told that it has two links.
<!-- /only -->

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

<!-- only: srl -->
**Uplink tracking.** A dual-homed leaf also needs **uplink tracking** next to LACP (called operational groups on SR Linux; this lab doesn't configure it). Picture `leaf1` losing *all* its spine uplinks while `ethernet-1/3` to `h1` stays physically up. LACP would keep advertising an active partner, and `h1` would blackhole half its outbound traffic into an isolated leaf. Uplink tracking watches spine BGP or interface state. When no spine uplink remains, it brings `lag1` down, and `h1` shifts all its flows onto `leaf2` within seconds.
<!-- /only -->
<!-- only: frr -->
**Uplink tracking.** A dual-homed leaf also needs **uplink tracking** next to LACP. Picture `leaf1` losing *all* its spine uplinks while `eth3` to `h1` stays physically up. LACP would keep advertising an active partner, and `h1` would blackhole half its outbound traffic into an isolated leaf. FRR tracks uplinks with `evpn mh uplink` on the spine-facing interfaces (next lab). When every uplink is down, zebra puts the Ethernet Segment's bond into **protodown**. `h1`'s link goes down, and `h1` shifts all its flows onto `leaf2`.
<!-- /only -->

<!-- only: srl -->
**Why isn't it automatic?** This is the lesson's own reasoning, not Nokia's. LACP speaks for one cable. Nothing in it says whether the switch behind that cable can still reach anything, so the leaf has to turn its own problem into a link failure, the one signal that the server understands.
<!-- /only -->
<!-- only: frr -->
**Why isn't it automatic?** This is the lesson's own reasoning, not FRR's. LACP speaks for one cable. Nothing in it says whether the switch behind that cable can still reach anything, so the leaf has to turn its own problem into a link failure, the one signal that the server understands. In FRR you mark the uplinks yourself, per interface ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).
<!-- /only -->

<!-- only: srl -->
On SR Linux an operational group is a script run by the event handler, which watches the uplinks and sets the server port down ([Nokia operational groups overview](https://documentation.nokia.com/srlinux/25-10/books/event-handler/operational-groups-overview.html)). Nokia ships sample scripts, but you have to configure one yourself ([Nokia event handler overview](https://documentation.nokia.com/srlinux/25-10/books/event-handler/event-handler-overview.html)).
<!-- /only -->
<!-- only: frr -->
```show
title: Uplink tracking, an isolated leaf steps aside
text: Simulated. leaf1 loses both spine uplinks while its link to h1 stays up.
simulate:
  - caption: Both of leaf1's spine links fail. leaf1 can no longer reach anything, yet its LACP link to h1 is healthy.
    links: {leaf1:eth1: down, leaf1:eth2: down}
  - caption: Without tracking, h1 keeps hashing flows onto eth1 and leaf1 drops them.
    send: [{from: h1, to: leaf1, label: "flow A", color: "#e8590c", drop: "no uplinks"}]
  - caption: With evpn mh uplink on the spine-facing interfaces, zebra puts bond1 into protodown. h1 removes eth1 from the bond and sends everything via leaf2.
    links: {h1:eth1: down}
    send: [{path: [h1, leaf2, spine1, leaf3, h2], label: "flow A · via leaf2", color: "#e8590c"}]
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
### Reading the output in this lab
<!-- /only -->

When you inspect `/proc/net/bonding/bond0` on `h1`:

| Field | Meaning |
|---|---|
| `MII Status: up` | Physical link carrier is up on that member (`eth1`, `eth2`) |
<!-- only: srl -->
| `Aggregator ID` | Must be **identical** on both `eth1` and `eth2` (proving both links are bundled active-active) |
| `Partner Mac Address` | The partner of the aggregator in use, printed once for the whole bond. Must show `00:00:00:00:01:01` (matching `system-id-mac` on `leaf1` and `leaf2`) |
| `details actor lacp pdu` | What `h1` itself sends on that port: its own system priority (`65535`), MAC, key (`15`), port number and `port state` |
| `details partner lacp pdu` | What `h1` last heard from the leaf on that port. All zeros means it has heard nothing yet. |
| `port state` | The LACP state flags as one decimal number; the table in the fold below decodes it (`63` = fully up at the fast rate) |
<!-- /only -->
<!-- only: frr -->
| `Aggregator ID` | Must be **identical** on both `eth1` and `eth2` (both links bundled active-active) |
| `Partner Mac Address` (and `system mac address` under `details partner lacp pdu`) | `00:00:00:00:01:01`: the shared system MAC of `leaf1` and `leaf2` |
| `Number of ports` under `Active Aggregator Info` | `2` once both links are bundled |
<!-- /only -->

<!-- only: srl -->
On the leaves, `show lag lag1 lacp-state` prints one row per member. It shows `Oper state` and the `Activity` and `Timeout` the leaf sends. The `State` column packs four flags as `synchronization/aggregatable/collecting/distributing`: `IN_SYNC/True/True/True` means the link carries traffic (the names come from `info from state interface lag1 lag member ethernet-1/3`). Then come the leaf's own `System Id` and `Oper key`, and what it heard from `h1` (`Partner Id`, `Partner Key`, port numbers).
<!-- /only -->
<!-- only: frr -->
The same file exists on the leaves for their own bond: `/proc/net/bonding/bond1`.
<!-- /only -->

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

The partner identity a host compares is what the other end sends as its *Actor* values: `h1` stores each leaf's Actor System Priority, System ID and Key as its own Partner fields, and only ports with identical Partner fields can share an aggregator.

When they differ, the Linux bond builds one aggregator per partner but can use only one at a time. Its `ad_select` option chooses which: the default, `stable`, picks the aggregator with the most bandwidth and switches only when every port in the active one goes down (Linux kernel bonding documentation). That is why a mismatch shows up as one link working and the other sitting idle, with a different `Aggregator ID`.

</details>

## Two leaves answer as one LACP partner

With no peer link between `leaf1` and `leaf2`, LACP alone can bring up both of `h1`'s uplinks. That prepares the access layer for the EVPN Ethernet Segment in the next lab:

<!-- only: srl -->
```mermaid
flowchart TD
  L1["leaf1 · VTEP 10.255.0.11<br/>lag1 (LACP sys-mac ...01:01)"]
  L2["leaf2 · VTEP 10.255.0.12<br/>lag1 (LACP sys-mac ...01:01)"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1"| H1
  L2 ---|"eth2"| H1
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  L1["leaf1 · VTEP 10.255.0.11<br/>bond1 (LACP sys-mac ...01:01)"]
  L2["leaf2 · VTEP 10.255.0.12<br/>bond1 (LACP sys-mac ...01:01)"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1"| H1
  L2 ---|"eth2"| H1
```
<!-- /only -->

<!-- only: srl -->
Look at `h1`'s bond before you start. `h1` sends LACPDUs on both links, but `ethernet-1/3` on each leaf is a plain port that doesn't speak LACP:
<!-- /only -->
<!-- only: frr -->
Look at `h1`'s bond before you start. `h1` is sending LACPDUs, but nobody answers: `eth3` on the leaves is a plain interface, not in a bond.
<!-- /only -->

<!-- only: srl -->
```bash on:h1
grep -E "Slave Interface|Aggregator ID|Number of ports|port state|system mac" /proc/net/bonding/bond0
```
<!-- /only -->
<!-- only: frr -->
```bash on:h1
grep -E "Number of ports|Partner Mac|Aggregator ID|port state" /proc/net/bonding/bond0
```
<!-- /only -->

<!-- only: srl -->
```text
	Aggregator ID: 2
	Number of ports: 1
Slave Interface: eth1
Aggregator ID: 1
    system mac address: aa:c1:ab:a9:8a:7d
    port state: 71
    system mac address: 00:00:00:00:00:00
    port state: 0
Slave Interface: eth2
Aggregator ID: 2
    system mac address: aa:c1:ab:a9:8a:7d
    port state: 79
    system mac address: 00:00:00:00:00:00
    port state: 0
```
<!-- /only -->
<!-- only: frr -->
```text
	Aggregator ID: 1
	Number of ports: 1
	Partner Mac Address: 00:00:00:00:00:00
Aggregator ID: 1
    port state: 79
    port state: 0
Aggregator ID: 2
    port state: 71
    port state: 0
```
<!-- /only -->

<!-- only: srl -->
Each slave has its own aggregator (`1` and `2`). The bond uses one of them, with one port. The partner is all zeros with state `0`: nothing heard. Decode `h1`'s own state with the flag table in the Concepts fold. `71` is 64 + 4 + 2 + 1: Defaulted, Aggregation, Timeout (fast) and Activity. `79` adds 8, Synchronization, on `eth2`, the port of the aggregator in use. Defaulted means no LACPDU has arrived. Your MAC addresses and which aggregator is active will differ.
<!-- /only -->
<!-- only: frr -->
The two slaves (`eth1` first, then `eth2`) sit in separate aggregators. The bond uses one of them, with one port. Under each slave the first `port state` is `h1`'s own, the second the partner's: `0`, nothing heard. Decode `h1`'s with the flag table in the Concepts fold. `71` is 64 + 4 + 2 + 1: Defaulted, Aggregation, Timeout (fast) and Activity. `79` adds 8, Synchronization, on the slave whose aggregator is in use. Which slave that is differs per deploy.
<!-- /only -->

<!-- only: srl -->
**Predict.** If you gave `leaf1` and `leaf2` different `system-id-mac` values on `lag1`, how many links would `h1` place into the active aggregator of `bond0`?
<!-- /only -->
<!-- only: frr -->
**Predict.** If you gave `leaf1` and `leaf2` different `ad_actor_system` values, how many links would `h1` place into the active aggregator of `bond0`?
<!-- /only -->

<!-- only: srl -->
**Task 1.** On both `leaf1` and `leaf2`, configure LACP `lag1` with `ethernet-1/3` as its member, shared `system-id-mac 00:00:00:00:01:01`, `admin-key 1`, `interval FAST`, and bind bridged subinterface `lag1.0` into `mac-vrf tenant-a`.
<!-- /only -->
<!-- only: frr -->
**Task 1.** On both `leaf1` and `leaf2`, create LACP bond `bond1` with `eth3` as its member, the shared system MAC `00:00:00:00:01:01`, system priority `100`, fast LACP, and put `bond1` into MAC-VRF `tenant-a` (bridge `br10`).
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
A member must be down while it joins a bond, and the bond options must be set before the bond has members. In `leaf1`'s Linux shell:

```bash on:leaf1
ip link add bond1 type bond mode 802.3ad lacp_rate fast miimon 100 min_links 1 ad_actor_system 00:00:00:00:01:01 ad_actor_sys_prio 100
ip link set eth3 down
ip link set eth3 master bond1
ip link set bond1 master br10
ip link set eth3 up
ip link set bond1 up
```
<!-- /only -->

```vendors
eos:
  cmd: |
    interface Port-Channel1
     lacp system-id 0000.0000.0101
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
The same on `leaf2`:
<!-- /only -->

<!-- only: srl -->
```show
title: "Task 1: two leaves answer as one switch"
text: Simulated, Task 1. Values from this lab's outputs; h1's MAC address is per deploy.
tables:
  "h1: bond0 slaves":
    columns: [slave, partner, aggregator, state]
    rows:
      - [eth1, "00:00:00:00:00:00", "1", "71 · defaulted"]
      - [eth2, "00:00:00:00:00:00", "2", "79 · defaulted"]
start:
  ports: {h1:eth1: {text: "agg 1 · no partner", tone: muted}, h1:eth2: {text: "agg 2 · no partner", tone: muted}}
simulate:
  - caption: "Before Task 1, h1 sends an LACPDU every second on both links. The leaves' ethernet-1/3 ports don't run LACP, so the partner stays all zeros and each slave sits in its own aggregator."
    send:
      - {from: h1, to: leaf1, label: "LACPDU · actor h1", color: "#1c7ed6", drop: "no LACP on e1-3", pdu: {proto: LACPDU, Actor system: "aa:c1:ab:a9:8a:7d", Actor priority: "65535", Actor key: "15"}, tag: [Actor system]}
      - {from: h1, to: leaf2, label: "LACPDU · actor h1", color: "#1c7ed6", drop: "no LACP on e1-3"}
  - caption: "Task 1 puts ethernet-1/3 into lag1 on leaf1. leaf1 answers as actor with system 00:00:00:00:01:01, priority 100, key 1, and echoes h1's values as partner."
    send:
      - {from: leaf1, to: h1, label: "LACPDU · sys ..01:01 key 1", color: "#1c7ed6", pdu: {proto: LACPDU, Actor system: "00:00:00:00:01:01", Actor priority: "100", Actor key: "1", Actor port: "1", Partner system: "aa:c1:ab:a9:8a:7d"}, tag: [Actor system, Actor key]}
    tables: {"h1: bond0 slaves": {set: [[eth1, "00:00:00:00:01:01", "1", "63 · up"]]}}
    ports: {h1:eth1: {text: "agg 1 · up", tone: ok}}
  - caption: "leaf2 sends exactly the same actor values, even the same port number 1. h1 sees one partner on both links, so eth2 moves into aggregator 1."
    send:
      - {from: leaf2, to: h1, label: "LACPDU · sys ..01:01 key 1", color: "#1c7ed6", pdu: {proto: LACPDU, Actor system: "00:00:00:00:01:01", Actor priority: "100", Actor key: "1", Actor port: "1"}, tag: [Actor system, Actor key]}
    tables: {"h1: bond0 slaves": {set: [[eth2, "00:00:00:00:01:01", "1", "63 · up"]]}}
    ports: {h1:eth2: {text: "agg 1 · up", tone: ok}}
  - caption: "bond0 now has one aggregator with 2 ports. Each leaf's own lag1 still has one member: neither leaf knows the other exists."
    ports: {leaf1:e1-3: {text: "lag1 · 1 member", tone: info}, leaf2:e1-3: {text: "lag1 · 1 member", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf2
ip link add bond1 type bond mode 802.3ad lacp_rate fast miimon 100 min_links 1 ad_actor_system 00:00:00:00:01:01 ad_actor_sys_prio 100
ip link set eth3 down
ip link set eth3 master bond1
ip link set bond1 master br10
ip link set eth3 up
ip link set bond1 up
```

```show
title: "Task 1: two leaves answer as one switch"
text: Simulated, Task 1. Values from this lab's outputs; h1's MAC address is per deploy.
tables:
  "h1: bond0 slaves":
    columns: [slave, partner, aggregator, state]
    rows:
      - [eth1, "00:00:00:00:00:00", "1", "79 · defaulted"]
      - [eth2, "00:00:00:00:00:00", "2", "71 · defaulted"]
start:
  ports: {h1:eth1: {text: "agg 1 · no partner", tone: muted}, h1:eth2: {text: "agg 2 · no partner", tone: muted}}
simulate:
  - caption: "Before Task 1, h1 sends an LACPDU every second on both links. eth3 on each leaf is a plain bridge port, so nothing answers and each slave has its own aggregator."
    send:
      - {from: h1, to: leaf1, label: "LACPDU · actor h1", color: "#1c7ed6", drop: "eth3 not in a bond", pdu: {proto: LACPDU, Actor system: "aa:c1:ab:4e:4f:ca", Actor priority: "65535", Actor key: "15"}, tag: [Actor system]}
      - {from: h1, to: leaf2, label: "LACPDU · actor h1", color: "#1c7ed6", drop: "eth3 not in a bond"}
  - caption: "leaf1's new bond1 (ad_actor_system 00:00:00:00:01:01, ad_actor_sys_prio 100) answers. Its key 15 comes from the port's speed and duplex."
    send:
      - {from: leaf1, to: h1, label: "LACPDU · sys ..01:01 key 15", color: "#1c7ed6", pdu: {proto: LACPDU, Actor system: "00:00:00:00:01:01", Actor priority: "100", Actor key: "15", Actor port: "1", Partner system: "aa:c1:ab:4e:4f:ca"}, tag: [Actor system, Actor key]}
    tables: {"h1: bond0 slaves": {set: [[eth1, "00:00:00:00:01:01", "1", "63 · up"]]}}
    ports: {h1:eth1: {text: "agg 1 · up", tone: ok}}
  - caption: "leaf2's bond1 sends the same system, priority and key, and also port 1. h1 sees one partner, so eth2 joins aggregator 1."
    send:
      - {from: leaf2, to: h1, label: "LACPDU · sys ..01:01 key 15", color: "#1c7ed6", pdu: {proto: LACPDU, Actor system: "00:00:00:00:01:01", Actor priority: "100", Actor key: "15", Actor port: "1"}, tag: [Actor system]}
    tables: {"h1: bond0 slaves": {set: [[eth2, "00:00:00:00:01:01", "1", "63 · up"]]}}
    ports: {h1:eth2: {text: "agg 1 · up", tone: ok}}
  - caption: "h1's bond0 has one aggregator with 2 ports. Each leaf's bond1 still has 1 port: the two leaves know nothing of each other."
    ports: {leaf1:eth3: {text: "bond1 · 1 port", tone: info}, leaf2:eth3: {text: "bond1 · 1 port", tone: info}}
```
<!-- /only -->

Inspect `h1`'s bond status (or run **Inspect h1 LACP bond0 status** in **Tests**):

<!-- only: srl -->
```bash on:h1
cat /proc/net/bonding/bond0 | grep -E "Interface|MII Status|Partner Mac|Aggregator ID"
```
<!-- /only -->
<!-- only: frr -->
```bash on:h1
cat /proc/net/bonding/bond0 | grep -E "Interface|MII Status|Number of ports|Partner Mac|Aggregator ID|system mac"
```
<!-- /only -->

<!-- only: srl -->
```text
MII Status: up
	Aggregator ID: 1
	Partner Mac Address: 00:00:00:00:01:01
Slave Interface: eth1
MII Status: up
Aggregator ID: 1
Slave Interface: eth2
MII Status: up
Aggregator ID: 1
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
Both slaves in aggregator `1`, one partner, `00:00:00:00:01:01`. Further down, `details partner lacp pdu` on each slave shows `system priority: 100`, `oper key: 1`, `port number: 1` and `port state: 63` from both leaves. Now the leaf's side:
<!-- /only -->
<!-- only: frr -->
Under each slave, the first `system mac address` is `h1`'s own (the actor), the second is what the leaf on that link announced (the partner): the same `00:00:00:00:01:01` on both. From a leaf's side:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show lag lag1 lacp-state
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
grep -E "System priority|System MAC|Number of ports|Partner Mac" /proc/net/bonding/bond1
```
<!-- /only -->

<!-- only: srl -->
```text
Lag Id         : lag1
Interval       : FAST
Mode           : ACTIVE
System Id      : 00:00:00:00:01:01
System Priority: 100
+---------------+-------------+----------+---------+-----------------+-----------------+----------+-----------------+-------------+---------+-----------------+
|    Members    | Oper state  | Activity | Timeout |      State      |    System Id    | Oper key |   Partner Id    | Partner Key | Port No | Partner Port No |
+===============+=============+==========+=========+=================+=================+==========+=================+=============+=========+=================+
| ethernet-1/3  | up          | ACTIVE   | SHORT   | IN_SYNC/True/Tr | 00:00:00:00:01: | 1        | AA:C1:AB:A9:8A: | 15          | 1       | 1               |
|               |             |          |         | ue/True         | 01              |          | 7D              |             |         |                 |
+---------------+-------------+----------+---------+-----------------+-----------------+----------+-----------------+-------------+---------+-----------------+
```
<!-- /only -->
<!-- only: frr -->
```text
System priority: 100
System MAC address: 00:00:00:00:01:01
	Number of ports: 1
	Partner Mac Address: aa:c1:ab:eb:d4:8b
```
<!-- /only -->

<!-- only: srl -->
(Columns narrowed.) `leaf1` sees `h1` as its partner (`AA:C1:AB:A9:8A:7D`, key `15`) and its member is in sync, collecting and distributing. On the wire, a capture on `leaf1`'s `e1-3` with filter `ether proto 0x8809` (the Slow Protocols EtherType) decodes `leaf1`'s LACPDU like this:
<!-- /only -->
<!-- only: frr -->
On the wire, a capture on `leaf1`'s `eth3` with filter `ether proto 0x8809` (the Slow Protocols EtherType) shows `leaf1`'s LACPDU:
<!-- /only -->

<!-- only: srl -->
```text
1a:6f:02:ff:00:03 > 01:80:c2:00:00:02, ethertype Slow Protocols (0x8809), length 124: LACPv1, length 110
	Actor Information TLV (0x01), length 20
	  System 00:00:00:00:01:01, System Priority 100, Key 1, Port 1, Port Priority 32768
	  State Flags [Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing]
	Partner Information TLV (0x02), length 20
	  System aa:c1:ab:a9:8a:7d, System Priority 65535, Key 15, Port 1, Port Priority 255
	  State Flags [Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing]
	Collector Information TLV (0x03), length 16
	  Max Delay 0
	Terminator TLV (0x00), length 0
```
<!-- /only -->
<!-- only: frr -->
```text
aa:c1:ab:f8:a9:a6 > 01:80:c2:00:00:02, ethertype Slow Protocols (0x8809), length 124: LACPv1, length 110
	Actor Information TLV (0x01), length 20
	  System 00:00:00:00:01:01, System Priority 100, Key 15, Port 1, Port Priority 255
	  State Flags [Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing]
	Partner Information TLV (0x02), length 20
	  System aa:c1:ab:4e:4f:ca, System Priority 65535, Key 15, Port 1, Port Priority 255
	  State Flags [Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing]
```
<!-- /only -->

<!-- only: srl -->
The source is `leaf1`'s own port MAC, but the Actor System inside is the shared `00:00:00:00:01:01`: the frame's source address plays no part in aggregation. The six state flags are the `63` from `h1`'s output, written out.
<!-- /only -->
<!-- only: frr -->
(Collector and Terminator Type-Length-Value (TLV) fields cut.) The frame's source is `eth3`'s own MAC, but the Actor System inside is the shared `00:00:00:00:01:01`; only the Actor fields count for aggregation. The six state flags are the `63` from `h1`'s output, written out.
<!-- /only -->

<!-- only: srl -->
```show
title: LACPDUs on the leaf1–h1 link
text: Live. One LACPDU each way every second (interval FAST); works before and after Task 1.
live:
  link: leaf1:e1-3
  filter: ether proto 0x8809
  label: LACPDU
  color: "#1c7ed6"
```
<!-- /only -->
<!-- only: frr -->
```show
title: LACPDUs on the leaf1–h1 link
text: Live. One LACPDU each way every second (lacp_rate fast); h1 sends even before Task 1.
live:
  link: leaf1:eth3
  filter: ether proto 0x8809
  label: LACPDU
  color: "#1c7ed6"
```
<!-- /only -->

<!-- only: srl -->
**What if the leaves disagree? (the Predict)** Give `leaf2` a different system MAC for a moment:
<!-- /only -->
<!-- only: frr -->
**One host, two leaves, one MAC.** Ping `h2` from `h1` and capture on `h1` (`tcpdump -nei any "arp or icmp"`):
<!-- /only -->

<!-- only: srl -->
```on:leaf2
enter candidate
set / interface lag1 lag lacp system-id-mac 00:00:00:00:02:02
commit now
```
<!-- /only -->
<!-- only: frr -->
```text
eth2  Out aa:c1:ab:4e:4f:ca ethertype ARP (0x0806), length 48: Request who-has 192.168.10.20 tell 192.168.10.10, length 28
eth1  B   aa:c1:ab:4e:4f:ca ethertype ARP (0x0806), length 48: Request who-has 192.168.10.20 tell 192.168.10.10, length 28
eth1  In  aa:c1:ab:cf:a6:34 ethertype ARP (0x0806), length 48: Reply 192.168.10.20 is-at aa:c1:ab:cf:a6:34, length 28
eth2  Out aa:c1:ab:4e:4f:ca ethertype IPv4 (0x0800), length 104: 192.168.10.10 > 192.168.10.20: ICMP echo request, id 2714, seq 1, length 64
eth1  In  aa:c1:ab:cf:a6:34 ethertype IPv4 (0x0800), length 104: 192.168.10.20 > 192.168.10.10: ICMP echo reply, id 2714, seq 1, length 64
```
<!-- /only -->

<!-- only: srl -->
A few seconds later, the same `grep` on `h1` shows:
<!-- /only -->
<!-- only: frr -->
(Timestamps and `bond0` copies cut.) Two problems in five lines. The second line is `h1`'s own Address Resolution Protocol (ARP) broadcast coming back in on `eth1`. `leaf2` flooded it into VNI 10010; `leaf1` received a copy and flooded it down its `bond1`, back to the host that sent it.
<!-- /only -->

<!-- only: srl -->
```text
	Aggregator ID: 1
	Number of ports: 1
	Partner Mac Address: 00:00:00:00:01:01
Slave Interface: eth1
Aggregator ID: 1
    port state: 63
    system mac address: 00:00:00:00:01:01
    port state: 63
Slave Interface: eth2
Aggregator ID: 2
    port state: 7
    system mac address: 00:00:00:00:02:02
    port state: 15
```
<!-- /only -->
<!-- only: frr -->
And the replies arrive on `eth1` while the requests leave on `eth2`. So `leaf1` and `leaf2` both see `h1`'s MAC as a source, and both advertise it. Which slave a frame takes changes per run. In a later run the ARP request and first echo request left by `eth2` and the next ones by `eth1`, with the same result. On `leaf3`:
<!-- /only -->

<!-- only: srl -->
`eth2` now sees a different partner, so it moved to its own aggregator `2`.
<!-- /only -->
<!-- only: frr -->
```on:leaf3
show evpn mac vni 10010
```
<!-- /only -->

<!-- only: srl -->
The bond keeps aggregator `1` (`ad_select stable` sticks with the current one) with `1` port. `eth2`'s own state `7` is Activity, Timeout and Aggregation, without Synchronization, Collecting or Distributing: it negotiates, but carries nothing. `leaf2` shows the same from its side: `show lag lag1 lacp-state` reads `down(lacp-down)` with state `IN_SYNC/True/False/False`. The ping to `h2` still works, over `leaf1` alone. Put it back with `system-id-mac 00:00:00:00:01:01` and both slaves return to aggregator `1` within seconds.
<!-- /only -->
<!-- only: frr -->
```text
MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
00:60:08:69:97:ef remote       10.255.0.12                          0/1
aa:c1:ab:4e:4f:ca remote       10.255.0.11                          1/12
aa:c1:ab:cf:a6:34 local        eth3                                 0/0
```
<!-- /only -->

<!-- only: srl -->
**One host, two leaves, one MAC.** Ping `h2` and capture on `h1` (`tcpdump -nei any "arp or icmp"`):
<!-- /only -->
<!-- only: frr -->
`aa:c1:ab:4e:4f:ca` is `h1`'s bond MAC. `Seq #'s` is the local/remote MAC Mobility sequence (RFC 7432 §15). The remote one reached `12` within a minute of Task 1, one step per move between `10.255.0.11` and `10.255.0.12`. `show bgp l2vpn evpn route type macip` shows the same as `MM:` in the extended communities.
<!-- /only -->

<!-- only: srl -->
```text
eth1  Out aa:c1:ab:a9:8a:7d ethertype ARP (0x0806), length 48: Request who-has 192.168.10.20 tell 192.168.10.10, length 28
eth1  In  aa:c1:ab:c4:c6:45 ethertype ARP (0x0806), length 66: Reply 192.168.10.20 is-at aa:c1:ab:c4:c6:45, length 46
eth2  Out aa:c1:ab:a9:8a:7d ethertype IPv4 (0x0800), length 104: 192.168.10.10 > 192.168.10.20: ICMP echo request, id 2666, seq 1, length 64
eth1  In  aa:c1:ab:c4:c6:45 ethertype IPv4 (0x0800), length 104: 192.168.10.20 > 192.168.10.10: ICMP echo reply, id 2666, seq 1, length 64
```
<!-- /only -->
<!-- only: frr -->
The moves soon trip duplicate detection. In a later run, `show evpn` on every leaf read `Duplicate address detection: Enable` with `Detection max-moves 5, time 180`. About a minute after the ping, `leaf1` and `leaf2` both listed `h1`'s MAC under `show evpn mac vni 10010 duplicate`. On `leaf1`, `show evpn mac vni 10010 mac <h1's MAC>` read `Duplicate, detected at` and a time.
<!-- /only -->

<!-- only: srl -->
(Timestamps and the `bond0` copies cut.) `h1`'s bond hashes the Address Resolution Protocol (ARP) request out `eth1` and the echo request out `eth2`. Its policy is `layer3+4` (`Transmit Hash Policy` in `/proc/net/bonding/bond0`). That policy hashes IP packets on their addresses, plus User Datagram Protocol (UDP) and TCP ports. Non-IP frames such as ARP it hashes on their MAC addresses, like the `layer2` policy (kernel bonding documentation).
<!-- /only -->
<!-- only: frr -->
RFC 7432 §15.1 has a leaf stop sending and processing routes for such a MAC. By default FRR only warns: it logs and marks the duplicate, and goes on advertising it ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mac.c), read, not run). Freezing the MAC is an option you turn on.
<!-- /only -->

<!-- only: srl -->
So the two frames land on different links. `leaf1` learns `h1`'s MAC from the first, `leaf2` from the second, and each advertises it in a Type 2 route with ESI 0. On `leaf3`:

```on:leaf3
show network-instance default protocols bgp routes evpn route-type 2 summary
```

```text
| u*>   | 10.255.0.11:10   | 0         | AA:C1:AB:A9:8A:7 | 0.0.0.0          | 10.255.0.1       | 0     | 10.255.0.11      | 10010            | 00:00:00:00:00:00:00:00:00:00 | Seq:6            |
| u*>   | 10.255.0.12:10   | 0         | AA:C1:AB:A9:8A:7 | 0.0.0.0          | 10.255.0.1       | 0     | 10.255.0.12      | 10010            | 00:00:00:00:00:00:00:00:00:00 | Seq:5            |
```

(Header and the copies from `spine2` cut.) Two Type 2 routes for one MAC, one from each leaf, both with ESI all zeros. A couple of minutes after Task 1, their MAC Mobility sequence numbers were `5` and `6`: each is a move as RFC 7432 §15 defines it.

`leaf3`'s MAC table follows the higher sequence, so the MAC points at `vtep:10.255.0.11` now and `10.255.0.12` a moment later, and its `Last Update` time keeps changing. In our run `Total Duplicate Macs` stayed `0`; how quickly a leaf declares a duplicate depends on its duplicate-detection settings. Sequence numbers and times are per run.

Which link each frame takes is a hash of `h1`'s and `h2`'s addresses, so it changes with each deploy's MAC addresses. In another deploy, the ARP request, `h1`'s ARP reply and all twenty echo requests of `ping -c20` left by `eth1`: `leaf3` held `h1`'s MAC from `leaf1` only, its `Seq` column read `-`, and nothing moved. If yours looks like that, the leaves still don't know about each other; you just haven't sent a frame the hash puts on `eth2`.
<!-- /only -->
<!-- only: frr -->
Once the first Ethernet Segment is configured, FRR switches this detection off altogether ([FRR multihoming source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run). `leaf3`, which only ever sees remote copies, kept following the moves. Your MACs and sequence numbers will differ.
<!-- /only -->

### What happened

<!-- only: srl -->
Because both leaves sent identical LACP System MACs (`00:00:00:00:01:01`), priorities and keys, `h1` placed both `eth1` and `eth2` into the same active aggregator. A different system MAC on one leaf was enough to split them. LACP only ever compares what the partner *says*; it cannot tell two switches from one.
<!-- /only -->
<!-- only: frr -->
Both leaves sent identical LACP system MACs (`00:00:00:00:01:01`), priorities and keys, so `h1` placed both `eth1` and `eth2` into the same active aggregator. Each leaf's own `bond1` has just one port: neither leaf knows about the other.
<!-- /only -->

<!-- only: srl -->
The leaves themselves don't know they share a dual-homed host. Each one learns `h1`'s MAC on its own `lag1.0`, advertises it with ESI 0, and the fabric treats every change of uplink as a MAC move, with the sequence numbers to prove it. The next lab gives `lag1` an Ethernet Segment Identifier on both leaves, so their Type 2 routes carry the same non-zero ESI and RFC 7432 §15 no longer counts them as moves.
<!-- /only -->
<!-- only: frr -->
So `leaf1` and `leaf2` don't know they share a dual-homed host, and the capture proved both costs. `h1` hears its own broadcast back, and its MAC moves between the leaves on every change of uplink. The next lab gives both `bond1`s the same Ethernet Segment Identifier. Two things change then:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
- A leaf drops a flooded frame from the other leaf instead of sending it down the shared segment. That is split horizon, which VXLAN does by the outer source address (RFC 8365 §8.3.1, "Local Bias").
- Both leaves advertise the MAC with the same non-zero ESI, which RFC 7432 §15 does not count as a move.

<details class="deeper"><summary>Going deeper: two "switches" with the same port number</summary>

Look at `details partner lacp pdu` under each slave on `h1`: both leaves report `port number: 1`, because each Linux bond numbers its own first member 1. To `h1` that is one partner system with two ports both called 1. The Linux bond on `h1` aggregates them anyway, as the output shows: it compares the partner's system, priority and key, not its port numbers. A host or switch that did check would see a strange partner; the Linux bond here does not.

</details>

```quiz
question: "leaf1 sends ad_actor_system 00:00:00:00:01:01 and leaf2 sends 00:00:00:00:02:02 on bond1. How many links does h1 put in its active aggregator?"
choices:
  - text: "One; the other link sees a different partner and can't join"
    correct: true
    why: "LACP aggregates only links that report the same partner system and key."
  - text: "Two, because both are LACP-enabled"
    why: "Both must also report the same partner; different system IDs look like two switches."
  - text: "None, LACP refuses to start"
    why: "Each link negotiates fine on its own; they just end up in different aggregators."
```
<!-- /only -->

```quiz
question: "After Task 1, both links are in bond0. What is still missing before dual-homing works cleanly across the fabric?"
choices:
  - text: "An EVPN Ethernet Segment, so leaf1 and leaf2 know they share h1"
    correct: true
    why: "LACP is only the access side; without a shared ESI, h1's MAC flaps between leaves and broadcasts reach h1 twice."
  - text: "A peer link between leaf1 and leaf2"
    why: "EVPN multihoming replaces the peer link with BGP signaling over the spines."
  - text: "Nothing; LACP handles everything"
    why: "LACP can't tell the leaves about each other or elect a Designated Forwarder."
```

## Summary

- Classic MC-LAG lets a server bundle links to two leaves, but the pair needs a peer link, a private sync service and often identical switches.
- EVPN multihoming removes the peer link: the leaves coordinate through BGP EVPN messages over the spines they already use.
- A server bundles two links only when the far end of each one announces the same system ID, system priority and key.
<!-- only: srl -->
- You gave both leaves the same LACP identity, and the server put both of its links into one active aggregator. One different system MAC on a leaf was enough to split them.
<!-- /only -->
<!-- only: frr -->
- You gave both leaves the same LACP identity, and the server put both of its links into one active aggregator. Each leaf's own bond still has only one port.
<!-- /only -->
- Fast LACP notices a silent link failure in about three seconds, at the price of thirty times as many messages.
<!-- only: srl -->
- LACP is only the access half. The leaves still don't know that they share a server, so its MAC address moves back and forth between them when its traffic uses both links.
<!-- /only -->
<!-- only: frr -->
- LACP is only the access half. The leaves still don't know that they share a server, so its MAC address moves back and forth between them, and the server hears its own broadcast come back.
<!-- /only -->
- A leaf that loses all its spine uplinks must take the server's link down too, or half of the server's outbound traffic is lost. That is uplink tracking.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link Aggregation Group (LAG) | Several links that act as one logical link; Linux calls it a bond | Scenario |
<!-- only: srl -->
| MC-LAG | A LAG whose links end on two switches instead of one | Why EVPN multihoming replaced proprietary MC-LAG |
<!-- /only -->
<!-- only: frr -->
| Multi-Chassis LAG (MC-LAG) | A LAG whose links end on two switches instead of one | Why EVPN multihoming replaced proprietary MC-LAG |
<!-- /only -->
| Peer link | The cable between the two leaves of a classic MC-LAG pair; the leaves exchange state over it | Why EVPN multihoming replaced proprietary MC-LAG |
| LACPDU | The LACP message in which each end states who it is and echoes what it last heard from the other end | How LACP bundles links across two independent leaves |
| Actor and Partner | The sender's own values, and the values it holds for the far end | How LACP bundles links across two independent leaves |
| Aggregator | The bundle an LACP host puts matching links into; only one is active at a time | How LACP bundles links across two independent leaves |
| Transmit hash policy | The rule by which the server picks a link for each packet, so that one flow stays on one link | How LACP bundles links across two independent leaves |
| MAC Mobility sequence number | The counter that rises by one each time a MAC address is learned in a new place, so every leaf follows the latest move | How LACP bundles links across two independent leaves |
| Uplink tracking | Taking the server's link down when a leaf has lost every spine uplink | How LACP bundles links across two independent leaves |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-evpn-multihoming-mc-lag-no-peer-link
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-evpn-multihoming-mc-lag-no-peer-link-frr
```
<!-- /only -->

## Security lens

- Without an EVPN Ethernet Segment coordinating the two leaves, a dual-homed host sending traffic on both uplinks triggers rapid MAC-move churn across the EVPN control plane.
<!-- only: srl -->
- If a leaf loses all spine uplinks while `lag1` stays up, LACP keeps advertising an active partner and `h1` blackholes half of its outbound traffic into the isolated leaf.
- Notice it: `show lag lag1` shows `oper-state up` on an isolated leaf with zero established BGP neighbors.
- Stop it: pair the multi-chassis LAG with an EVPN Ethernet Segment (next lab) and uplink tracking (operational groups) that brings down `lag1` if all spine uplinks fail.
<!-- /only -->
<!-- only: frr -->
- If a leaf loses all spine uplinks while `bond1` stays up, LACP keeps advertising an active partner and `h1` blackholes half of its outbound traffic into the isolated leaf.
- Notice it: on an isolated leaf, `cat /proc/net/bonding/bond1` still shows an active partner while `show bgp summary` shows no established neighbors.
- Stop it: pair the multi-chassis LAG with an EVPN Ethernet Segment and uplink tracking (`evpn mh uplink` on the spine-facing interfaces, next lab), which puts the bond into protodown if all spine uplinks fail.
<!-- /only -->

## Further consideration

1. Some peer-link designs stop at two leaves. What lets EVPN multihoming go further (for example, quad-homing a server across four leaves)?
2. Suppose `leaf1` loses *both* spine uplinks while `leaf1–h1` stays physically up. How does uplink tracking prevent `leaf1` from blackholing half of `h1`'s traffic?
<!-- only: srl -->
3. LACP only compares what the partner *says*. If a server were cabled by mistake to two leaves that share a `system-id-mac` and key but no Ethernet Segment, what would the server do, and how would you catch the mistake?
<!-- /only -->
<!-- only: frr -->
3. LACP only compares what the partner *says*. If a server were cabled by mistake to two leaves that share an `ad_actor_system` and key but no Ethernet Segment, what would the server do, and how would you catch the mistake?
<!-- /only -->

## Reference

- [RFC 7432 §8](https://www.rfc-editor.org/rfc/rfc7432.html#section-8): EVPN All-Active multihoming overview
<!-- only: srl -->
- [RFC 7432 §15 and §15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15): MAC Mobility sequence numbers, the same-ESI exception, duplicate-MAC detection with defaults N = 5 moves in M = 180 s
- Live output from this lab (SR Linux 25.10, Linux bonding on `h1`): bond0 before and after Task 1, `show lag lag1 lacp-state`, the LACPDU decode, the `system-id-mac` what-if, the ARP/ICMP split across `eth1`/`eth2` and the `Seq:` values on `leaf3`
<!-- /only -->
<!-- only: frr -->
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): split horizon for VXLAN by the tunnel source address, "Local Bias"
- [RFC 7432 §15 and §15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15): MAC Mobility sequence numbers, the same-ESI exception, duplicate-MAC detection
- Live output from this lab (FRR 10.4, Linux bonding): bond0 before and after Task 1, the LACPDU decode, the reflected ARP broadcast, `show evpn mac vni 10010` sequence numbers and `show evpn` duplicate detection state
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_actor_system`, `ad_actor_sys_prio`; `lacp_rate` asks the link partner to send LACPDUs every 30 s (slow, the default) or every 1 s (fast)
<!-- /only -->
- [RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1), [§4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3): Requirements for Ethernet VPN (A. Sajassi and others, May 2014): flows must stay in order, and multihoming must work without a dedicated link
- [RFC 7275 §3.2](https://www.rfc-editor.org/rfc/rfc7275.html#section-3.2): Inter-Chassis Communication Protocol (L. Martini and others, June 2014): an open protocol for provider edge router groups, over dedicated links or the shared core
- [RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15), [§15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.1): why moves carry a sequence number, and what duplicate detection is for
- [IEEE 802.3ad Link Aggregation Task Force](https://www.ieee802.org/3/ad/): approval of the first standard, March 2000
- [IEEE 802.1AX-2014, Link Aggregation Revision](https://www.ieee802.org/1/pages/802.1AX-2014.html): links that end on more than one device
- [NVIDIA Cumulus Linux 5.9, Multi-Chassis Link Aggregation](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/): one product's peer link, backup path, and limit of two identical switches
<!-- only: srl -->
- [FRR 10.4 user guide: BGP, EVPN Multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): each leaf keeps its own VXLAN address, so a MAC must point at a list of leaves (MAC-ECMP)
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): the same LACP system ID, priority and key on every leaf of a segment; MAC duplication does not count moves between two remote VTEPs
- [Nokia SR Linux YANG models v25.10.1, srl_nokia-lacp](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/interfaces/srl_nokia-lacp.yang): LACP interval default SLOW; automatic admin-key from 32768
- [Nokia SR Linux YANG models v25.10.1, bridge-table mac-duplication](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang): defaults of 5 moves, 3 minutes and a 9-minute hold-down, and the stop-learning action
- [Nokia SR Linux 25.10 Event Handler Guide, operational groups](https://documentation.nokia.com/srlinux/25-10/books/event-handler/operational-groups-overview.html) and [event handler overview](https://documentation.nokia.com/srlinux/25-10/books/event-handler/event-handler-overview.html): uplink tracking as event handler scripts, with Nokia-supplied samples
- [Linux kernel bonding documentation](https://docs.kernel.org/networking/bonding.html): transmit hash policies, ad_select and the one-link limit for a single flow
- [Vendor description of LACP timers (IP Infusion OcNOS)](https://docs.ipinfusion.com/ron-6.3.2-configuration-guide/OcNOS-RON/Layer2-CR/LACPCLIcmds.034.11.html): short timeout is three times 1 second, long timeout three times 30 seconds
- [Nokia SR Linux data models, v25.10.1, LACP](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/interfaces/srl_nokia-lacp.yang): where the system MAC and the key come from when you don't set them; [MAC duplication](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang): the defaults and what the leaf does
- [Nokia SR Linux 25.10, Event Handler Guide, "Operational groups overview"](https://documentation.nokia.com/srlinux/25-10/books/event-handler/operational-groups-overview.html) and ["Event handler overview"](https://documentation.nokia.com/srlinux/25-10/books/event-handler/event-handler-overview.html): how uplink tracking is built, and the sample scripts
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), sections on MAC duplication and EVPN Layer 2 multihoming: which moves count, and `lag1` LACP `system-id-mac` and `admin-key` configuration
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_select`; `lacp_rate` asks the link partner to send LACPDUs every 30 s (slow, the default) or every 1 s (fast); `xmit_hash_policy layer3+4` hashes non-IP traffic like `layer2`
<!-- /only -->
<!-- only: frr -->
- [FRR 10.4 user guide: BGP, EVPN Multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): how FRR uses Linux bonds as Ethernet Segments, why a MAC must point at a list of leaves, and uplink tracking
- [FRR 10.4 source, zebra_evpn_mac.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mac.c), [bgp_evpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c) and [zebra_evpn_mh.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c): duplicate detection warns by default, and stops when the first Ethernet Segment is configured
<!-- /only -->
- [Linux `include/uapi/linux/if_bonding.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): `LACP_STATE_*` flag bits; [`include/net/bond_3ad.h`](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h): the 110-byte `lacpdu` structure
- [Extreme Networks SLX-OS 20.5.1 Layer 2 Configuration Guide, "Configuring the LACP timeout period"](https://documentation.extremenetworks.com/slxos/sw/20xx/20.5.1/l2config/GUID-67DF739B-2115-4055-92BE-D1DB02F72B70.shtml): short timeout 3 s (1 s PDUs), long timeout 90 s (30 s PDUs), as in IEEE 802.1AX
