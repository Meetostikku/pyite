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

- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: Ethernet Virtual Private Network (EVPN) over Virtual Extensible LAN (VXLAN), Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Border Gateway Protocol (BGP) EVPN Route Types 2 and 3. You should know how a leaf advertises a server's MAC address and how it floods a broadcast to the other leaves.
- `switching-lacp-lldp-frr`: Link Aggregation Control Protocol (LACP) and Institute of Electrical and Electronics Engineers (IEEE) 802.3ad link aggregation on Linux bonds. The parts this lab uses are explained again below.

## Scenario

A single leaf switch is a single point of failure for every server plugged into it. So here server `h1` (`192.168.10.10/24`) is dual-homed: it connects to both `leaf1` and `leaf2` with an IEEE 802.3ad LACP bond (`bond0`). Server `h2` (`192.168.10.20/24`) sits single-homed on `leaf3`. The underlay, the EVPN VXLAN overlay and MAC-VRF `tenant-a` are already running.

In this lab you bring up a multi-chassis Link Aggregation Group (LAG) across `leaf1` and `leaf2`, with no peer link between them. A LAG makes several links act as one logical link.

The leaves run FRRouting (FRR) 10.4 on Linux. MAC-VRF `tenant-a` is the Linux bridge `br10` on each leaf, with L2 VXLAN Network Identifier (VNI) `10010` as the VXLAN device `vxlan10010` inside it. The server-facing LAG is a Linux **bond**, which is what Linux calls a LAG. It is the same driver `h1` uses.

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Access interface |
|------|------|--------------|------------------|
| `leaf1` | Multihomed Leaf 1 | `10.255.0.11/32` | `eth3` → `h1 eth1` (in `bond1`) |
| `leaf2` | Multihomed Leaf 2 | `10.255.0.12/32` | `eth3` → `h1 eth2` (in `bond1`) |
| `leaf3` | Remote Leaf | `10.255.0.13/32` | `eth3` → `h2 eth1` (in `br10`) |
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

**What each end says.** Every Link Aggregation Control Protocol Data Unit (LACPDU) carries three values that identify its sender, the *Actor*: the **Actor System Priority** (2 bytes), the **Actor System ID** (a 6-byte MAC address) and the **Actor Key** (2 bytes). It also echoes the values it last heard from its peer.

**How `h1` decides.** `h1` stores the Actor values each leaf sends as that port's **Partner System Priority**, **Partner System MAC** and **Partner Key**.

Then it compares `eth1` with `eth2`. An *aggregator* is the bundle those links join, and a bond uses one aggregator at a time, the active one. An LACP host puts two links into the **same active aggregator** only when all three values match. Say `leaf1` and `leaf2` both announce the same system MAC (`00:00:00:00:01:01`), the same priority (`100`) and the same key. Both leaves then impersonate one switch. `h1` bundles `eth1` and `eth2` into one active-active LAG and hashes its outbound flows across both leaves.

On a Linux bond those values are bond options:

| LACP field | Linux bond option | Value here |
|---|---|---|
| Actor System ID | `ad_actor_system` | `00:00:00:00:01:01` on both leaves |
| Actor System Priority | `ad_actor_sys_prio` | `100` on both leaves |
| Actor Key | derived by the driver from the port speed and duplex (plus `ad_user_port_key`, default `0`) | `15` on both leaves, since both ports are alike |
| LACPDU interval | `lacp_rate fast` | every 1 second, 3-second timeout |

**Why set the first two by hand?** Because left alone, two leaves would differ. Without a system MAC in the options, a Linux bond uses its own MAC address, which is different on every machine.

The key takes care of itself as long as both ports run at the same speed and duplex, because the driver builds it from those ([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)). That also means that a 10-gigabit port on one leaf and a 25-gigabit port on the other would never share a bond. Nothing compares the two leaves' settings for you. The only sign of a mismatch is a link that stays out of the bond.

**How fast.** `lacp_rate fast` on a leaf's bond asks `h1` to send its LACPDUs every second, with a 3-second timeout, instead of every 30 seconds with a 90-second timeout. So a leaf notices a silent link failure within three seconds. `h1` notices as fast only if its own bond also uses `lacp_rate fast`, which asks the leaves to send every second. The price is thirty times as many LACPDUs. A cable that is pulled doesn't need any of this, because the port itself goes down.

**How traffic spreads.** Once both links are in the active aggregator, `bond0` picks a link for each outbound packet with its transmit hash policy (`layer3+4`: Internet Protocol (IP) addresses and ports). Every packet of one Transmission Control Protocol (TCP) flow gets the same hash, so the flow stays in order on one uplink. Parallel flows spread across `leaf1` and `leaf2`.

**What the standard leaves open.** Link aggregation doesn't prescribe a hash. Its one rule for spreading traffic is that the frames of a flow must arrive in order, so each end picks its own method ([RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1)).

Two things follow. A single flow never gets more than one link's bandwidth, however many links the bond has ([Linux bonding documentation](https://docs.kernel.org/networking/bonding.html)). And the two directions of one conversation may use different links, because h1 decides one and the fabric decides the other. You will see that in a capture below.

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

**What LACP can't do.** LACP is only the access half of multihoming. Until the next lab binds `bond1` to a shared EVPN Ethernet Segment, `leaf1` and `leaf2` don't know they share `h1`. Say `h1` hashes flow A up `leaf1` and flow B up `leaf2`. Both leaves then advertise `h1`'s MAC in an EVPN Route Type 2, each with an all-zero Ethernet Segment Identifier (ESI).

So remote `leaf3` sees `h1`'s MAC move back and forth between `10.255.0.11` and `10.255.0.12`, and its MAC Mobility sequence number climbs. And both leaves deliver a copy of every broadcast from `h2` down to `h1`. You will see both for real after Task 1.

**Where the sequence number comes from.** To the fabric, this looks like a host that moves between two single-homed ports. The leaf that newly learns the MAC advertises it with a number one higher than in the route it heard, and everyone follows the higher number.

**Why a number, and not just the newest route?** A MAC can move back and forth between the same two places, and each move means a withdrawal and a new route. These cross several BGP routers on the way. The number lets every leaf follow them correctly ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)).

RFC 7432 also has a brake, duplicate detection. It was meant for something else than this lab's fault: two hosts set up by mistake with the same MAC address, which would push the number up without end ([RFC 7432 §15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.1)). Here one healthy server can trip the same alarm, because the leaves were never told that it has two links.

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

**Uplink tracking.** A dual-homed leaf also needs **uplink tracking** next to LACP. Picture `leaf1` losing *all* its spine uplinks while `eth3` to `h1` stays physically up. LACP would keep advertising an active partner, and `h1` would blackhole half its outbound traffic into an isolated leaf. FRR tracks uplinks with `evpn mh uplink` on the spine-facing interfaces (next lab). When every uplink is down, zebra puts the Ethernet Segment's bond into **protodown**. `h1`'s link goes down, and `h1` shifts all its flows onto `leaf2`.

**Why isn't it automatic?** This is the lesson's own reasoning, not FRR's. LACP speaks for one cable. Nothing in it says whether the switch behind that cable can still reach anything, so the leaf has to turn its own problem into a link failure, the one signal that the server understands. In FRR you mark the uplinks yourself, per interface ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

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

```mermaid
flowchart TD
  L1["leaf1 · VTEP 10.255.0.11<br/>bond1 (LACP sys-mac ...01:01)"]
  L2["leaf2 · VTEP 10.255.0.12<br/>bond1 (LACP sys-mac ...01:01)"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1"| H1
  L2 ---|"eth2"| H1
```

Look at `h1`'s bond before you start. `h1` is sending LACPDUs, but nobody answers: `eth3` on the leaves is a plain interface, not in a bond.

```bash on:h1
grep -E "Number of ports|Partner Mac|Aggregator ID|port state" /proc/net/bonding/bond0
```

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

The two slaves (`eth1` first, then `eth2`) sit in separate aggregators. The bond uses one of them, with one port. Under each slave the first `port state` is `h1`'s own, the second the partner's: `0`, nothing heard. Decode `h1`'s with the flag table in the Concepts fold. `71` is 64 + 4 + 2 + 1: Defaulted, Aggregation, Timeout (fast) and Activity. `79` adds 8, Synchronization, on the slave whose aggregator is in use. Which slave that is differs per deploy.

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

On the wire, a capture on `leaf1`'s `eth3` with filter `ether proto 0x8809` (the Slow Protocols EtherType) shows `leaf1`'s LACPDU:

```text
aa:c1:ab:f8:a9:a6 > 01:80:c2:00:00:02, ethertype Slow Protocols (0x8809), length 124: LACPv1, length 110
	Actor Information TLV (0x01), length 20
	  System 00:00:00:00:01:01, System Priority 100, Key 15, Port 1, Port Priority 255
	  State Flags [Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing]
	Partner Information TLV (0x02), length 20
	  System aa:c1:ab:4e:4f:ca, System Priority 65535, Key 15, Port 1, Port Priority 255
	  State Flags [Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing]
```

(Collector and Terminator Type-Length-Value (TLV) fields cut.) The frame's source is `eth3`'s own MAC, but the Actor System inside is the shared `00:00:00:00:01:01`; only the Actor fields count for aggregation. The six state flags are the `63` from `h1`'s output, written out.

```show
title: LACPDUs on the leaf1–h1 link
text: Live. One LACPDU each way every second (lacp_rate fast); h1 sends even before Task 1.
live:
  link: leaf1:eth3
  filter: ether proto 0x8809
  label: LACPDU
  color: "#1c7ed6"
```

**One host, two leaves, one MAC.** Ping `h2` from `h1` and capture on `h1` (`tcpdump -nei any "arp or icmp"`):

```text
eth2  Out aa:c1:ab:4e:4f:ca ethertype ARP (0x0806), length 48: Request who-has 192.168.10.20 tell 192.168.10.10, length 28
eth1  B   aa:c1:ab:4e:4f:ca ethertype ARP (0x0806), length 48: Request who-has 192.168.10.20 tell 192.168.10.10, length 28
eth1  In  aa:c1:ab:cf:a6:34 ethertype ARP (0x0806), length 48: Reply 192.168.10.20 is-at aa:c1:ab:cf:a6:34, length 28
eth2  Out aa:c1:ab:4e:4f:ca ethertype IPv4 (0x0800), length 104: 192.168.10.10 > 192.168.10.20: ICMP echo request, id 2714, seq 1, length 64
eth1  In  aa:c1:ab:cf:a6:34 ethertype IPv4 (0x0800), length 104: 192.168.10.20 > 192.168.10.10: ICMP echo reply, id 2714, seq 1, length 64
```

(Timestamps and `bond0` copies cut.) Two problems in five lines. The second line is `h1`'s own Address Resolution Protocol (ARP) broadcast coming back in on `eth1`. `leaf2` flooded it into VNI 10010; `leaf1` received a copy and flooded it down its `bond1`, back to the host that sent it.

And the replies arrive on `eth1` while the requests leave on `eth2`. So `leaf1` and `leaf2` both see `h1`'s MAC as a source, and both advertise it. Which slave a frame takes changes per run. In a later run the ARP request and first echo request left by `eth2` and the next ones by `eth1`, with the same result. On `leaf3`:

```on:leaf3
show evpn mac vni 10010
```

```text
MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
00:60:08:69:97:ef remote       10.255.0.12                          0/1
aa:c1:ab:4e:4f:ca remote       10.255.0.11                          1/12
aa:c1:ab:cf:a6:34 local        eth3                                 0/0
```

`aa:c1:ab:4e:4f:ca` is `h1`'s bond MAC. `Seq #'s` is the local/remote MAC Mobility sequence (RFC 7432 §15). The remote one reached `12` within a minute of Task 1, one step per move between `10.255.0.11` and `10.255.0.12`. `show bgp l2vpn evpn route type macip` shows the same as `MM:` in the extended communities.

The moves soon trip duplicate detection. In a later run, `show evpn` on every leaf read `Duplicate address detection: Enable` with `Detection max-moves 5, time 180`. About a minute after the ping, `leaf1` and `leaf2` both listed `h1`'s MAC under `show evpn mac vni 10010 duplicate`. On `leaf1`, `show evpn mac vni 10010 mac <h1's MAC>` read `Duplicate, detected at` and a time.

RFC 7432 §15.1 has a leaf stop sending and processing routes for such a MAC. By default FRR only warns: it logs and marks the duplicate, and goes on advertising it ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mac.c), read, not run). Freezing the MAC is an option you turn on.

Once the first Ethernet Segment is configured, FRR switches this detection off altogether ([FRR multihoming source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run). `leaf3`, which only ever sees remote copies, kept following the moves. Your MACs and sequence numbers will differ.

### What happened

Both leaves sent identical LACP system MACs (`00:00:00:00:01:01`), priorities and keys, so `h1` placed both `eth1` and `eth2` into the same active aggregator. Each leaf's own `bond1` has just one port: neither leaf knows about the other.

So `leaf1` and `leaf2` don't know they share a dual-homed host, and the capture proved both costs. `h1` hears its own broadcast back, and its MAC moves between the leaves on every change of uplink. The next lab gives both `bond1`s the same Ethernet Segment Identifier. Two things change then:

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
- You gave both leaves the same LACP identity, and the server put both of its links into one active aggregator. Each leaf's own bond still has only one port.
- Fast LACP notices a silent link failure in about three seconds, at the price of thirty times as many messages.
- LACP is only the access half. The leaves still don't know that they share a server, so its MAC address moves back and forth between them, and the server hears its own broadcast come back.
- A leaf that loses all its spine uplinks must take the server's link down too, or half of the server's outbound traffic is lost. That is uplink tracking.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link Aggregation Group (LAG) | Several links that act as one logical link; Linux calls it a bond | Scenario |
| Multi-Chassis LAG (MC-LAG) | A LAG whose links end on two switches instead of one | Why EVPN multihoming replaced proprietary MC-LAG |
| Peer link | The cable between the two leaves of a classic MC-LAG pair; the leaves exchange state over it | Why EVPN multihoming replaced proprietary MC-LAG |
| LACPDU | The LACP message in which each end states who it is and echoes what it last heard from the other end | How LACP bundles links across two independent leaves |
| Actor and Partner | The sender's own values, and the values it holds for the far end | How LACP bundles links across two independent leaves |
| Aggregator | The bundle an LACP host puts matching links into; only one is active at a time | How LACP bundles links across two independent leaves |
| Transmit hash policy | The rule by which the server picks a link for each packet, so that one flow stays on one link | How LACP bundles links across two independent leaves |
| MAC Mobility sequence number | The counter that rises by one each time a MAC address is learned in a new place, so every leaf follows the latest move | How LACP bundles links across two independent leaves |
| Uplink tracking | Taking the server's link down when a leaf has lost every spine uplink | How LACP bundles links across two independent leaves |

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

1. Some peer-link designs stop at two leaves. What lets EVPN multihoming go further (for example, quad-homing a server across four leaves)?
2. Suppose `leaf1` loses *both* spine uplinks while `leaf1–h1` stays physically up. How does uplink tracking prevent `leaf1` from blackholing half of `h1`'s traffic?
3. LACP only compares what the partner *says*. If a server were cabled by mistake to two leaves that share an `ad_actor_system` and key but no Ethernet Segment, what would the server do, and how would you catch the mistake?

## Reference

- [RFC 7432 §8](https://www.rfc-editor.org/rfc/rfc7432.html#section-8): EVPN All-Active multihoming overview
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): split horizon for VXLAN by the tunnel source address, "Local Bias"
- [RFC 7432 §15 and §15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15): MAC Mobility sequence numbers, the same-ESI exception, duplicate-MAC detection
- Live output from this lab (FRR 10.4, Linux bonding): bond0 before and after Task 1, the LACPDU decode, the reflected ARP broadcast, `show evpn mac vni 10010` sequence numbers and `show evpn` duplicate detection state
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_actor_system`, `ad_actor_sys_prio`; `lacp_rate` asks the link partner to send LACPDUs every 30 s (slow, the default) or every 1 s (fast)
- [RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1), [§4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3): Requirements for Ethernet VPN (A. Sajassi and others, May 2014): flows must stay in order, and multihoming must work without a dedicated link
- [RFC 7275 §3.2](https://www.rfc-editor.org/rfc/rfc7275.html#section-3.2): Inter-Chassis Communication Protocol (L. Martini and others, June 2014): an open protocol for provider edge router groups, over dedicated links or the shared core
- [RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15), [§15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.1): why moves carry a sequence number, and what duplicate detection is for
- [IEEE 802.3ad Link Aggregation Task Force](https://www.ieee802.org/3/ad/): approval of the first standard, March 2000
- [IEEE 802.1AX-2014, Link Aggregation Revision](https://www.ieee802.org/1/pages/802.1AX-2014.html): links that end on more than one device
- [NVIDIA Cumulus Linux 5.9, Multi-Chassis Link Aggregation](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/): one product's peer link, backup path, and limit of two identical switches
- [FRR 10.4 user guide: BGP, EVPN Multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): how FRR uses Linux bonds as Ethernet Segments, why a MAC must point at a list of leaves, and uplink tracking
- [FRR 10.4 source, zebra_evpn_mac.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mac.c), [bgp_evpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c) and [zebra_evpn_mh.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c): duplicate detection warns by default, and stops when the first Ethernet Segment is configured
- [Linux `include/uapi/linux/if_bonding.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): `LACP_STATE_*` flag bits; [`include/net/bond_3ad.h`](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h): the 110-byte `lacpdu` structure
- [Extreme Networks SLX-OS 20.5.1 Layer 2 Configuration Guide, "Configuring the LACP timeout period"](https://documentation.extremenetworks.com/slxos/sw/20xx/20.5.1/l2config/GUID-67DF739B-2115-4055-92BE-D1DB02F72B70.shtml): short timeout 3 s (1 s PDUs), long timeout 90 s (30 s PDUs), as in IEEE 802.1AX
