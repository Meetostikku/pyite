# EVPN multihoming, DF election and fast recovery

## Introduction

**The problem.** A server plugged into a single top-of-rack leaf loses connectivity the moment that leaf reboots or fails. The cure is to give the server two cables, one to each of two leaves, and use both. This is **dual-homing**, or multihoming.

**The old answer.** A Link Aggregation Group (LAG) bundles several cables into one logical link. Classic **Multi-Chassis LAG (MC-LAG)** stretches that bundle across two switches. The details differ by vendor. A product may ask for:

- a dedicated physical peer cable between the two leaves,
- the vendor's own protocol to keep the pair in sync,
- identical switch models on both sides,
- and exactly two leaves.

NVIDIA's guide for Cumulus Linux, for example, asks for all four ([NVIDIA MLAG guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/)).

**The EVPN answer.** **Ethernet Virtual Private Network (EVPN) multihoming** (Request for Comments (RFC) 7432 §8) is built to do without them. The leaves coordinate with open Border Gateway Protocol (BGP) messages over the existing spines, with no peer link.

**The catch.** Two leaves that share a server but not a brain cause three kinds of trouble: broadcasts that loop back, broadcasts that arrive twice, and a server that seems to jump from leaf to leaf. Every mechanism in this lesson exists to stop one of those three, or to recover quickly when a cable or a leaf dies.

**Where it came from.** The list of loops, duplicates and a flapping address table comes from a draft that Ali Sajassi, Samer Salam and Keyur
Patel of Cisco published in March 2010. Three days later a second group published a sister proposal called MAC VPN. Its authors were R.
Aggarwal and R. Shekhar of Juniper, A. Isaac of Bloomberg and J. Uttaro of AT&T. It already
had an Ethernet Segment Identifier, a Designated Forwarder and a label for split horizon ([draft-raggarwa-mac-vpn](https://www.ietf.org/archive/id/draft-raggarwa-mac-vpn-00.txt)).

**One joint draft, then the standard.** In October 2010 people from both groups signed a joint draft called "BGP MPLS Based Ethernet VPN"
([draft-raggarwa-sajassi-l2vpn-evpn](https://www.ietf.org/archive/id/draft-raggarwa-sajassi-l2vpn-evpn-00.txt)).
The requirements followed in May 2014 as RFC 7209. Its authors came from Cisco, AT&T,
Verizon, Alcatel-Lucent, Bloomberg and Arktan. RFC 7432 followed in February 2015.

**Where this lesson fits.** `dc-primer` told the module's story, and `dc-reading-vxlan-evpn-l2`
and `dc-reading-evpn-irb-border` built the overlay that this lesson adds a second leaf to. The
EVPN multihoming labs build it: `dc-evpn-multihoming-mc-lag-no-peer-link`,
`dc-evpn-multihoming-esi-type-4-type-1`, `dc-evpn-multihoming-df-election` and
`dc-evpn-multihoming-aliasing-mass-withdraw`. The module ends with `dc-troubleshooting`.

## Before you start

This reading assumes you know:

- how a switch learns MAC addresses, and why it floods a broadcast or a frame to an unknown address.
- the leaf-spine fabric: leaves connect servers, spines connect leaves, and every leaf has a loopback address that the others can reach.
- the basics of Virtual Extensible LAN (VXLAN) with EVPN. A leaf wraps an Ethernet frame in an IP packet and sends it to another leaf's tunnel address. BGP routes carry the server addresses (Route Type 2) and the list of leaves that want broadcasts (Route Type 3). The VXLAN and EVPN Layer 2 reading in this module teaches both.
- BGP route reflectors and route targets: a reflector passes routes on between leaves, and a route target decides which leaves import a route.

You don't need to have configured link aggregation before. The next section explains the part you need.

## Presenting two leaves as one switch to the server

From the server's point of view, nothing changes: it runs standard Institute of Electrical and Electronics Engineers (IEEE) 802.3ad **Link Aggregation Control Protocol (LACP)** across its two network interfaces (`eth1` to `leaf1`, `eth2` to `leaf2`). LACP is the protocol that two ends use to agree on a LAG. Linux calls the same kind of bundle a **bond**.

An LACP host only puts two cables into the same active aggregator (bundle) if both switch ports at the far end send the same two things:

- the **same System ID**: a System Priority plus a 6-byte system Media Access Control (MAC) address, such as `00:00:00:00:01:01`. From the host's side this is its **Partner System ID**.
- the **same Admin Key**.

So `leaf1` and `leaf2` both configure identical LACP `system-id-mac` and `admin-key` values on `lag1`. The server then sees one logical switch, and it hashes its outbound flows across both uplinks at the same time.

Notice what this trick needs and what it doesn't. The server needs no new software, because it still speaks plain LACP. The leaves don't need to exchange LACP state either, as long as someone gives them the same values. That is a manual job. Nokia requires the same system ID, system priority and port key on every node of a segment ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). In this lab nothing on the leaves compares them, so a typing error shows up on the server, not on the leaf.

```show
title: Two leaves pretend to be one LACP partner
text: h1 runs LACP on bond0 with one cable to leaf1 and one to leaf2.
simplifies: LACP timers and the full LACP Data Unit (LACPDU) are left out; only the partner System ID and key matter here.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
simulate:
  - caption: Both leaves send LACPDUs. If leaf1 said system 00:00:00:00:01:01 and leaf2 said something else, h1 would see two different switches and bundle only one of its links.
    send:
      - {from: leaf1, to: h1, label: "LACPDU · sys 00:..:01:01", color: "#1c7ed6"}
      - {from: leaf2, to: h1, label: "LACPDU · sys 00:..:02:02", color: "#c92a2a"}
    ports: {h1:leaf2: {text: not bundled, tone: warn}}
  - caption: With the same system-id-mac and admin-key on lag1 of both leaves, h1 sees one partner and puts both links in the active aggregator.
    send:
      - {from: leaf1, to: h1, label: "LACPDU · sys 00:..:01:01", color: "#1c7ed6"}
      - {from: leaf2, to: h1, label: "LACPDU · sys 00:..:01:01", color: "#1c7ed6"}
    ports: {h1:leaf1: {text: active, tone: ok}, h1:leaf2: {text: active, tone: ok}}
  - caption: h1 now hashes flows across both links. But the leaves themselves don't yet know they share h1; that's EVPN's job.
    send:
      - {from: h1, to: leaf1, label: "flow A", color: "#e8590c"}
      - {from: h1, to: leaf2, label: "flow B", color: "#c2255c"}
```

```mermaid
flowchart TD
  L1["leaf1 · 10.255.0.11<br/>lag1 · ESI ...01"]
  L2["leaf2 · 10.255.0.12<br/>lag1 · ESI ...01"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1 (active)"| H1
  L2 ---|"eth2 (active)"| H1
```

LACP fools only the server. Without EVPN, `leaf1` and `leaf2` would have no idea they share `h1`. Both would forward every broadcast down to `h1`, so it would get duplicate frames. And `h1`'s MAC address would keep flapping between `leaf1` and `leaf2`.

```quiz
question: "leaf1 and leaf2 use different LACP system-id-mac values on lag1. What does h1's bond do?"
choices:
  - text: "It puts only one link in the active aggregator, because the two ports seem to belong to different switches"
    correct: true
    why: "LACP bundles links only toward one partner System ID and key; two IDs mean two separate partners."
  - text: "It bundles both links anyway, since both are LACP"
    why: "Running LACP isn't enough; the partner identity on both links must match."
  - text: "It shuts down both links"
    why: "The bond keeps one aggregator working; it just can't include the second link."
```

<details class="deeper"><summary>Going deeper: what LACP actually exchanges</summary>

LACP is a small hello protocol: each end tells the other who it is and what it is willing to bundle, and a link joins the bundle only when both ends agree. The Linux bonding driver calls the LACP mode `802.3ad`.

Each Link Aggregation Control Protocol Data Unit (LACPDU) is 110 bytes (the size of the Linux kernel's `lacpdu` structure). It carries two halves, Actor (me) and Partner (what I last heard from you), each with:

| Field | Size | Meaning |
|---|---|---|
| System Priority | 2 bytes | Tie-breaker for which end decides which links are active |
| System ID | 6 bytes | A MAC address naming the switch or host |
| Key | 2 bytes | Groups ports that may be bundled together |
| Port Priority, Port Number | 2 + 2 bytes | Identify the individual link |
| State | 1 byte | Flags, lowest bit first: Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing, Defaulted, Expired (Linux `if_bonding.h`) |

The host's bond groups links by the partner's (System Priority, System ID, Key). That is why both leaves must send the same three values: a mismatch on any one makes `h1` form two aggregators and use only one. In the Linux bonding driver, a port starts to carry traffic only after its partner reports the Synchronization flag ([Linux bond_3ad.c](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c)).

That last rule gives a leaf a polite way to refuse traffic. On a segment where only one leaf may be active, SR Linux can clear the Synchronization flag on the standby leaf. The server then keeps the cable but doesn't use it ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).

Rate: the Linux `lacp_rate` option asks the partner to send a LACPDU every second (fast) or every 30 seconds (slow, the default). The rate matters when a leaf stops working but its cable stays lit. The link still looks healthy, so the missing LACPDUs are the sign that something is wrong. With the fast rate they are missed sooner, at the cost of more small packets to send and process.

</details>

### What MC-LAG solved, and what it charged for it

LACP was made for a bundle between two systems. MC-LAG has to make two switches act as one of those
systems, so it must keep them in agreement. They need to agree on their LACP identity, on which
bundle belongs to which server, and on which addresses live behind it.

The usual tool is the **peer link**, a cable between the two switches. It does more than carry the
sync messages. If a server is attached to only one of the pair, about half of the traffic to it
arrives at the wrong switch and crosses over ([NVIDIA MLAG guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/)). So
the peer link has to be sized for failures: each server that loses a cable adds to its load.

It also creates a new kind of failure. Suppose only the peer link breaks. Both switches are healthy,
but each may go on alone with the same identity. Cumulus Linux checks over a separate backup path
whether the peer is still alive. If it is, MC-LAG ports are taken down to be safe ([NVIDIA MLAG
guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/)). So a fault between two switches can cost servers their
links, although nothing is wrong with those links.

A peer link and a private protocol are not laws of nature. They are design choices, and there are open
standards for the same job (see the fold below).

<details class="deeper"><summary>Going deeper: open standards for the same job</summary>

**Opening up MC-LAG.** Engineers did try to standardize the idea. RFC 7275, from June 2014, defines a standard protocol for
keeping two or more devices of a group in step. Its messages may use a dedicated cable or simply
cross the shared core network ([RFC 7275 §3.2](https://www.rfc-editor.org/rfc/rfc7275.html#section-3.2)). In
December 2014 the IEEE approved a new edition of its link aggregation standard,
802.1AX. It covers bundles that end on more than one node ([IEEE 802.1](https://www.ieee802.org/1/pages/802.1AX-2014.html)).

</details>

**EVPN takes a different road.** It doesn't try to turn two switches into one. Each leaf keeps its own
address and its own BGP sessions, and the rest of the fabric is told openly that the server has two
doors. NVIDIA lists what that buys: no peer links, more than two switches per group, a single control
plane, and switches from different vendors in one group ([NVIDIA EVPN multihoming guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Network-Virtualization/Ethernet-Virtual-Private-Network-EVPN/EVPN-Multihoming/)).

It has a price too. The remote leaves now have work to do. Where an MC-LAG pair can hide behind one
shared tunnel address, each EVPN leaf has its own. A remote leaf must therefore be able to point one
MAC address at a list of leaves. The FRRouting (FRR) project calls this a new construct in the forwarding hardware
or kernel ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)). And a fault that used to
sit in one pair of switches can now sit in a route that some distant leaf didn't get.

### Where all-active multihoming came from

EVPN did not start in the data center. Service providers already sold Ethernet links between a
customer's sites with **Virtual Private LAN Service (VPLS)**, which RFC 7432 §1 calls "a proven and
widely deployed technology". Its weak spot was a site hung off two provider routers for safety:
VPLS could multihome it only in **single-active** mode. Just one of the two routers forwards a given
Virtual LAN (VLAN), and the other waits for it to fail (RFC 7209 §1).

Why couldn't both routers simply be switched on? A proposal from 2010 wrote down what happens if you try ([draft-sajassi-l2vpn-rvpls-bgp, §4](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-rvpls-bgp-00.txt)):

- **Loops.** The site sends a frame to an unknown address through router 1. Router 1 floods it to
  every other router, including router 2, which floods it back down to the same site.
- **Duplicates.** A broadcast from far away reaches both routers, and both deliver it.
- **A flapping address table.** The site's traffic leaves through both routers. A distant router
  learns addresses by watching where frames come from, so it sees the same MAC address move back and
  forth without end.

Keep these three in mind. Today's EVPN has one answer for each, and each has its own section below:

- **Split horizon** stops the loop: traffic never goes back out the way it came.
- The **Designated Forwarder (DF)** stops the duplicate: one elected leaf delivers the broadcast.
- The **Ethernet Segment** stops the flapping: the server's cables share one name, so two leaves with the same address are no surprise.

RFC 7209 set out the requirements for a successor in 2014. Among them: **all-active** redundancy,
where every router attached to the site forwards at the same time (§3), and load balancing per flow
across those links and routers (§4.1). With single-active, half the cables carry nothing until
something breaks.

Four more of its requirements explain the shape of everything below:

- **No dedicated link between the routers of a group** (§4.3). A provider may put them in different
  buildings, so that one power cut or flood can't take both. A private cable between two sites is
  expensive, which is the reason the authors give ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)).
- **Free grouping** (§4.5). Router 1 can share one customer with router 2 and another with router 3.
  A fixed pair of switches can't do that.
- **Routers of a group should find each other** (§6), so that nobody has to list the members by hand.
- **Recovery time must not depend on the number of MAC addresses** (§8). Virtual machines were
  pushing that number up ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).

**RFC 7432 (February 2015) delivered it as EVPN: all-active multihoming coordinated in BGP, with
MAC addresses learned in the control plane** (§4, §8). Its §1 adds that the same limits matter in
data centers, which is why `leaf1` and `leaf2` can both carry `h1`'s traffic. The rest of this
lesson is that machinery: segments, the routes that announce them, and the rules that stop
duplicates.

```show
title: Single-active VPLS against all-active EVPN
text: One server with a cable to each of two edge routers, first the VPLS way, then the EVPN way.
simplifies: One VLAN and two flows; VPLS's own signaling and EVPN's routes are left out, only which links forward is shown.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    leaf1: {at: [300, 200], kind: switch}
    leaf2: {at: [700, 200], kind: switch}
    h1: {at: [500, 370], kind: host, label: two cables}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h1-leaf2]
simulate:
  - caption: Single-active, as VPLS could do it. Only leaf1 forwards the VLAN; the link to leaf2 is standby.
    links: {h1:leaf2: blocked}
    ports: {leaf1:h1: {text: active, tone: ok}, leaf2:h1: {text: standby, tone: warn}}
  - caption: Both of h1's flows have to use leaf1. The second cable and leaf2's capacity sit idle until leaf1 fails.
    send:
      - {path: [h1, leaf1, spine1], label: flow A, color: "#e8590c"}
      - {path: [h1, leaf1, spine1], label: flow B, color: "#c2255c", at: 0.3}
  - caption: RFC 7209 (2014) asked for all-active instead. Both routers forward the same VLAN at the same time.
    links: {h1:leaf2: up}
    ports: {leaf2:h1: {text: active, tone: ok}}
  - caption: "In the end, RFC 7432 (2015) made this EVPN multihoming: flows hash across both cables, and BGP keeps the two leaves from duplicating or looping traffic."
    send:
      - {path: [h1, leaf1, spine1], label: flow A, color: "#e8590c"}
      - {path: [h1, leaf2, spine1], label: flow B, color: "#c2255c"}
```

## Ethernet Segments and the 10-byte ESI

EVPN needs a name for "the cables to this one server", so every leaf can tell the fabric which server it shares. The set of links connecting a multihomed server (or access switch) to two or more leaves is an **Ethernet Segment (ES)**. It is named by a 10-byte **Ethernet Segment Identifier (ESI)** that is unique across the network (RFC 7432 §5).

What does a new name add, when the fabric can already learn the server's MAC address? It exists before the server has said a word, and it covers everything behind the cables. One cable may lead to a single server today and to a chassis with thousands of addresses tomorrow. If the shared thing has its own name, a leaf can say one sentence about the whole of it: "I'm attached", "I'm not attached any more".

A failure can then be announced once instead of once per address. This is the lesson's own reasoning; RFC 7432 §8.2, below, describes the mechanism it leads to.

The name also settles the flapping. When two leaves announce the same MAC address with the same ESI, the others know it is one server with two doors, not a server on the move ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)).

```figure
type: header
title: Ethernet Segment Identifier, Type 0
note: "Layout from RFC 7432 §5."
fields:
  - {name: ESI Type, bits: 8, value: "0x00", about: "How the value was made: 0 means an operator-configured value"}
  - {name: Operator-assigned Value, bytes: 9, highlight: true, about: "Any 9 bytes the operator picks; the same on every leaf attached to the server"}
```

The first byte specifies the ESI type:

- **Type 0 (`00:...`):** Manually assigned 9-byte operator value, such as `00:11:11:11:11:11:11:11:11:01`.
- **Type 1 (`01:...`):** Automatically derived from the 6-byte LACP Partner System MAC plus 2-byte Partner Port Key (RFC 7432 §5).
- **All zeros (`00:00:00:00:00:00:00:00:00:00`):** Reserved to mean a **single-homed** host.

The type byte tells you where the value came from. The other types defined by RFC 7432 are 2, made from the identity of a spanning-tree root bridge; 3, from a switch MAC address plus a number; 4, from a router ID plus a number; and 5, from an Autonomous System number plus a number.

**Automatic or by hand?** An automatic value saves work and typing errors, but it is allowed only where the result is unique. Type 1 needs LACP, since both leaves derive the value from what the server tells them. For equipment that the operator doesn't manage, RFC 7432 insists on a configured value ([RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5)).

You don't always get the choice. SR Linux 25.10 takes a manual ESI ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)), while FRR accepts a full value or builds a type 3 from a MAC address and a number ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

**What if you get it wrong?** Two leaves with different ESIs each believe they have a segment to themselves. Each elects itself to deliver broadcasts, so the server hears them twice. The opposite mistake is one ESI on two different servers. Remote leaves can then send traffic for one server to leaves that are attached only to the other. (Both results are the lesson's reasoning from the rules above, not tested results.)

An Ethernet Segment runs in one of two redundancy modes. The choice depends on what is at the other end of the cables:

- **All-Active:** Both `leaf1` and `leaf2` forward unicast traffic for `h1` simultaneously, doubling access bandwidth.
- **Single-Active:** Only one leaf forwards unicast and Broadcast, Unknown Unicast, and Multicast (BUM) traffic; the second leaf stays standby until failure.

All-active needs a partner that treats the cables as one bundle. If a small switched network hangs off two leaves without a bundle, only one cable may be active for a given VLAN, and RFC 7432 requires single-active there ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)). Single-active costs you the capacity of the idle cable. In return, traffic takes one known path, and different VLANs can still use different leaves.

## Route Type 4 and Route Type 1: the coordination machinery

The moment `leaf1` and `leaf2` bind `lag1` to the same ESI in All-Active mode, BGP EVPN sends two route types (RFC 7432 §8.1–§8.4). Between them, they replace the old MC-LAG peer link completely.

Why two types? In the lesson's reading, there are two audiences. The leaves on the segment need to know *each other*, so they can divide the work. Everyone else needs to know *the segment*, so they can send traffic to all of its doors. The first is a private matter between two or three leaves; the second concerns every leaf that serves the tenant. Keeping them apart means a leaf with no interest in the election never has to store its routes.

### Route Type 4 — Ethernet Segment (ES) Route

This is the "who else is on my segment?" route. Each leaf attached to `es-h1` advertises a **Route Type 4** containing its Route Distinguisher (RD), the 10-byte ESI, and its Originating Router's Internet Protocol (IP) address (`10.255.0.11` or `10.255.0.12`).

The key is how it is tagged. Route Type 4 carries a special **ES-Import Route Target (RT)** built from the ESI (RFC 7432 §7.6; in this lab SR Linux uses bytes 1–6, see below). Only leaves configured with a matching ESI import that RT. So **`leaf1` and `leaf2` discover each other**, while the remote leaf `leaf3` ignores Route Type 4 completely. This list of peers is what Designated Forwarder election works from.

An ordinary Route Target couldn't do this. It names a tenant, so it would deliver the route to every leaf that serves the tenant. RFC 7432 requires that only leaves on the same segment import a Type 4 route, and has each leaf build that filter from the ESI itself ([RFC 7432 §8.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1)). Nobody has to configure it, and no two leaves can disagree about it unless their ESIs differ.

That is also its weak side. If the ESIs do differ, nothing in the import filter reports it. Each leaf simply doesn't import the other's route, as somebody else's business, and carries on alone. A missing peer in the candidate list is the only trace.

### Route Type 1 — Ethernet Auto-Discovery (A-D) Route

This is the "tell everyone else" route. Each multihomed leaf also sends **Route Type 1** in two flavors, and remote leaves such as `leaf3` import both. The two answer different questions. Per ES: "is this leaf still attached to the segment, and how is the segment run?" Per Ethernet VPN Instance (EVI): "can this leaf deliver for this tenant, and with which number should I label the packet?"

| Flavor | Ethernet Tag ID | Route Targets carried | Purpose |
|---|---|---|---|
| **A-D per-ES** | `0xFFFFFFFF` (`MAX-ET`) | All Ethernet VPN Instances (EVIs) on the segment | Carries the **ESI Label Extended Community** (signaling All-Active vs Single-Active) and enables **Mass Withdraw** |
| **A-D per-EVI** | `0` (per VLAN / EVI) | Single EVI RT (`target:65500:10010`) | Carries the Layer 2 (L2) Virtual Extensible LAN (VXLAN) Network Identifier (VNI) (`10010`). Tells remote leaves which VXLAN Tunnel Endpoints (VTEPs) can reach this ESI in this EVI, enabling **Aliasing** |

```figure
type: header
title: EVPN Route Type 1, Ethernet Auto-discovery
note: "Layout from RFC 7432 §7.1."
fields:
  - {name: Route Type, bits: 8, value: 1, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 25, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, highlight: true, about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, about: "A VLAN tag, or all ones (the maximum value) for a per-segment route (RFC 7432 §8.2)"}
  - {name: MPLS Label, bytes: 3, about: "Label used for aliasing; zero for a per-segment route (RFC 7432 §8.2)"}
```

```show
title: Type 4 finds the segment's peers, Type 1 tells everyone else
text: leaf1 and leaf2 both configure ESI 00:11:11:11:11:11:11:11:11:01 on lag1; leaf3 does not.
simplifies: The spine reflects every route; per-ES and per-EVI Type 1 routes are drawn as one message.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
tables:
  "leaf3: what it knows about ESI ...:01":
    columns: [VTEP, from]
    rows: []
simulate:
  - caption: leaf1 sends a Type 4 Ethernet Segment route with an ES-Import Route Target built from the ESI. The route reflector passes it to all leaves.
    send:
      - {path: [leaf1, spine1, leaf2], label: "type 4 · ES-Import RT", color: "#1c7ed6"}
      - {path: [leaf1, spine1, leaf3], label: "type 4 · ES-Import RT", color: "#1c7ed6", at: 0.2}
  - caption: Only leaves with that ESI import that RT. leaf2 now knows leaf1 shares the segment; leaf3 ignores the route. leaf2's Type 4 does the same in the other direction.
    ports: {leaf2:spine1: {text: peer found, tone: ok}, leaf3:spine1: {text: ignored, tone: muted}}
    send: [{path: [leaf2, spine1, leaf1], label: "type 4 · ES-Import RT", color: "#1c7ed6"}]
  - caption: Both leaves send Type 1 Ethernet Auto-Discovery routes, per ES and per EVI. These carry normal EVI route targets, so leaf3 imports them.
    send:
      - {path: [leaf1, spine1, leaf3], label: "type 1 A-D · ESI ...:01", color: "#2b8a3e"}
      - {path: [leaf2, spine1, leaf3], label: "type 1 A-D · ESI ...:01", color: "#2b8a3e", at: 0.3}
    tables: {"leaf3: what it knows about ESI ...:01": {set: [[10.255.0.11, type 1], [10.255.0.12, type 1]]}}
```

```mermaid
sequenceDiagram
  participant L1 as leaf1 (es-h1)
  participant L2 as leaf2 (es-h1)
  participant S1 as spine1 (route reflector)
  participant L3 as leaf3 (remote)
  L1->>S1: Type 4 ES (ES-Import RT)
  S1->>L2: Reflect Type 4 ES (leaf1)
  L2->>S1: Type 4 ES (ES-Import RT)
  S1->>L1: Reflect Type 4 ES (leaf2)
  Note over L1,L2: Auto-discovered -> run DF election
  L1->>S1: Type 1 A-D (per-ES + per-EVI)
  L2->>S1: Type 1 A-D (per-ES + per-EVI)
  S1->>L3: Reflect both Type 1 A-D routes
  Note over L3: Ready for Aliasing and Mass Withdraw
```

<details class="deeper"><summary>Going deeper: Type 4 fields, the ES-Import RT and the ESI Label community</summary>

Type 4 is the "who else is on my segment?" route, so it carries only the segment's name and the sender's address. RFC 7432 §7.4 lays it out as RD (8 bytes), ESI (10), IP Address Length (1, value 32 or 128) and Originating Router's IP Address (4 or 16): 23 bytes for IPv4. The originating address is the sender's VTEP address, and it is the number that DF election sorts.

The ES-Import Route Target (RFC 7432 §7.6) is an extended community holding 6 bytes. For ESI types 1, 2 and 3, the RFC derives it automatically from the high-order 6 bytes of the ESI value, which is a MAC address in those types. For a type 0 ESI such as this one, the implementation chooses the value. Unlike an ordinary route target, it names a segment, not a VPN. A leaf imports it only if it has a segment with a matching ESI.

Only 6 of the 9 value bytes go into the RT, so two different ESIs can share an ES-Import RT. A leaf may therefore receive Type 4 routes for segments it does not have.

The ESI Label extended community (RFC 7432 §7.5) rides on the per-ES Type 1 route. It has a flags byte whose low bit, Single-Active, says how the segment is run, and a 3-byte label. Multiprotocol Label Switching (MPLS) EVPN uses that label for split horizon; VXLAN EVPN has no label stack to put it in and uses local bias instead (RFC 8365 §8.3.1). A remote leaf that sees Single-Active treats the MAC as reachable only through the primary leaf and keeps the other as a backup path rather than load-balancing (RFC 7432 §8.4, §14.1.1).

How many per-ES routes should you expect? Not always one. The route must reach every tenant that uses the segment, so it carries all their route targets. If they don't fit into one route, a leaf sends a set of them, each with its own RD ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)).

SR Linux makes it simple and sends one per MAC-VRF (MAC Virtual Routing and Forwarding table, a tenant's Layer 2 table), with that table's own RD and route target ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). "One route" in this lesson therefore means one per tenant network at most, still far fewer than one per MAC address.

The two flavors can arrive in either order. RFC 7432 forbids a remote leaf to forward on a per-EVI route until the per-ES routes are there too ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4)). The per-ES route is mandatory and the per-EVI route optional. Some vendors leave the second one out, and FRR has a setting to work without it ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

</details>

Meanwhile, whenever `leaf1` learns `h1`'s MAC address locally, it advertises `h1` in **Route Type 2** as usual. But the route carries the **non-zero ESI `00:11:11:11:11:11:11:11:11:01`** instead of all zeros. That ESI ties `h1`'s MAC to the Ethernet Segment across the entire fabric.

```quiz
question: "leaf3 receives leaf1's Type 4 route for ESI ...:01 but has no host on that segment. What does it do with it?"
choices:
  - text: "Ignores it, because it doesn't import that ESI's ES-Import Route Target"
    correct: true
    why: "Type 4 is scoped to leaves configured with the same ESI; that's how the segment's peers find each other and no one else."
  - text: "Joins the DF election for the segment"
    why: "Only leaves attached to the segment are candidates; leaf3 isn't attached."
  - text: "Installs it as a MAC route for h1"
    why: "Type 4 carries no MAC addresses; h1's MAC comes in a Type 2 route."
```

```quiz
question: "leaf1 advertises h1's MAC in a Type 2 route. Why does the route carry ESI 00:11:...:01 instead of all zeros?"
choices:
  - text: "To tie h1's MAC to the Ethernet Segment, so remote leaves know every leaf on that segment can reach it"
    correct: true
    why: "The non-zero ESI is what lets aliasing and mass withdraw work across the fabric."
  - text: "Because all-zero ESIs are invalid in Type 2 routes"
    why: "All zeros is valid and means single-homed; it just doesn't fit h1, which is dual-homed."
  - text: "So leaf3 can join the segment"
    why: "Joining a segment takes configuration on the leaf and a physical link; the ESI in a Type 2 route only describes where the MAC lives."
```

## Designated Forwarder (DF) election

**The problem.** Remote server `h2` on `leaf3` sends an Address Resolution Protocol (ARP) broadcast. `leaf3` uses ingress replication (Route Type 3) to send one VXLAN copy to `leaf1` and one copy to `leaf2`. If both leaves forwarded that broadcast down `lag1`, `h1` would receive every broadcast and multicast frame twice.

Twice is a nuisance. The bigger fear is a loop. An Ethernet frame has no hop limit, so nothing ever removes one that goes round in circles. RFC 8584 gives this as the reason why only one leaf may send such traffic to a multihomed server ([RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2)).

**The fix.** **DF election** (RFC 7432 §8.5). For each Ethernet Segment and EVI, the leaves that found each other through Route Type 4 elect **exactly one DF**. Only the DF forwards BUM traffic down `lag1`. Every **non-DF** leaf drops BUM traffic headed down `lag1`, but still forwards *unicast* traffic normally.

**An election without a vote.** The leaves have no cable between them and no referee. So nobody asks "who wants to be DF?". Every leaf takes the same list, does the same sum and must get the same answer ([RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2)). That is robust, since there is no leader to lose. But it works only while all leaves hold the same list and use the same rule. When two leaves both claim the role, check those two conditions first.

**Why not one DF for everything?** RFC 7432 elects per segment *and* per VLAN, and calls it "service carving". The aim is to share the broadcast load, so that each leaf is DF for its own part of the VLANs ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)).

You will meet three DF election algorithms in the standards. Modulo came first. The other two were added for things it doesn't do well:

- **Modulo (default, RFC 7432 §8.5 and RFC 8365 §8.1.5):** All candidate leaves sort their VTEP IP addresses in ascending order and number them `0` to `N-1`. The network's number is divided by the number of leaves, and the remainder is the index of the winner.

  RFC 7432 divides the VLAN number. For VXLAN, the leaves may use the VNI instead, `VNI mod N`, or the number of the EVI, if they all use the same one ([RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5)). It needs no configuration. But adding or rebooting a leaf changes `N`, and that also moves VLANs whose DF was fine.
- **Highest Random Weight (HRW), RFC 8584 §3:** Each candidate computes a fixed hash over `(VNI, ESI, VTEP-IP)`, and the highest weight wins. The DF roles spread more or less evenly across the leaves. When one leaf fails, only the VLANs it owned move; nothing else reshuffles. Its drawback is that you can't choose the winner.
- **Preference-based (RFC 9785, updating RFC 8584):** Operators give each leaf an explicit 16-bit preference, carried in the **DF Election Extended Community** on Route Type 4. The highest preference wins (or the lowest, if so configured). It is meant for operators who want to say who wins, or to move the role away before maintenance ([RFC 9785 §1.1](https://www.rfc-editor.org/rfc/rfc9785.html#section-1.1)). The price is balance: one leaf carries the broadcasts of the whole segment, unless you spread the preferences over segments.

What if two leaves on a segment are configured with *different* algorithms by mistake? RFC 8584 makes both fall back to default Modulo election, so they never disagree and elect two DFs at once. The fallback is modulo because older leaves know nothing else, and send no hint of what they use ([RFC 8584 §2.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.2)).

**What your switch offers is a shorter list.** SR Linux 25.10 has modulo, preference and a manual type, but no HRW ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)). FRR 10.4 has only preference ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)). It can't fall back to modulo either: if a peer uses another algorithm, the FRR leaf makes itself non-DF ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run). On a mixed segment, set every leaf to preference.

**Two numbers to watch.** The default preference is 32767, the middle of the range, so that you can go above or below it ([RFC 9785 §3](https://www.rfc-editor.org/rfc/rfc9785.html#section-3)). If you use small values such as 200 and 100, a new leaf that joins with preference election and the default value wins. And by default a returning leaf takes its role back, which interrupts broadcasts a second time. The "Don't Preempt" option avoids that ([RFC 9785 §4.3](https://www.rfc-editor.org/rfc/rfc9785.html#section-4.3)).

<details class="deeper"><summary>Going deeper: the DF election state machine and its timer</summary>

DF election is not instant: each leaf waits a short while so every peer's Type 4 route has time to arrive, because electing from a partial list gives a wrong answer. RFC 7432 §8.5 sets the steps; RFC 8584 §2.1 turns them into a state machine:

1. **`INIT`.** The segment comes up (here, `lag1` with its ESI). The leaf advertises its Type 4 route.
2. **`DF_WAIT`.** The leaf starts the DF Wait timer, 3 seconds by default (RFC 7432 §8.5), and collects peers' Type 4 routes.
3. **`DF_CALC`.** When the timer expires, the leaf builds the ordered candidate list and runs the algorithm for every VNI on the segment.
4. **`DF_DONE`.** The leaf forwards or blocks BUM traffic per VNI according to the result.

Once the election is done, any change in the candidate list sends the leaf straight back to `DF_CALC`. That change can be a new peer's Type 4 route or a withdrawal. Changes that arrive during the wait do not restart the timer (RFC 8584 §2.1).

During the wait the leaf acts as non-DF (RFC 8584 §2.1). So there can be a short window with no DF, when broadcasts to `h1` are lost. That is the price of never having two DFs and duplicated frames. After a failure, the withdrawal of a peer's Type 4 route is what triggers re-election. So how fast the fabric notices a dead leaf also decides how fast broadcast delivery recovers.

**What the wait trades.** Too short, and two leaves may both act as DF for a moment, with duplicates and possibly loops. Too long, and traffic is lost while nobody forwards. No number is right for every network. RFC 9722 (May 2025) takes another way: leaves with synchronized clocks announce the moment of the handover, and all switch over at that time ([RFC 9722 §1.3 and §1.4](https://www.rfc-editor.org/rfc/rfc9722.html#section-1.3)).

**What SR Linux adds.** It has two timers of its own. After a boot, it waits for a boot timer, 10 seconds by default, before it elects. A leaf that has just been elected then runs an activation timer, 3 seconds by default, before it takes up the role ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)).

So even after a clean withdrawal, the activation timer can add a gap of up to about three seconds at the default setting (the lesson's reading of the data model; Nokia gives no measured figure).

The DF Election Extended Community (RFC 8584 §2.2) on the Type 4 route carries the algorithm number (0 modulo, 1 HRW, 2 and 3 highest and lowest preference per RFC 9785) and capability bits. Each leaf compares what its peers advertise; if they do not all agree, every leaf falls back to modulo. A trap to know about: modulo sorts by VTEP address, so renumbering a loopback can change the order. With two leaves, that swaps the DF for every VLAN at once.

**One VLAN down, the segment up.** The Type 4 route speaks for the whole segment. If someone shuts down a single VLAN on the DF's port, that route stays, and the other leaf never takes over. Broadcasts for that VLAN disappear.

RFC 8584 calls this traffic black-holing and offers a cure, attachment-circuit-influenced election: a leaf counts as a candidate for a network only while its per-EVI Type 1 route for it is present ([RFC 8584 §4](https://www.rfc-editor.org/rfc/rfc8584.html#section-4)). SR Linux has it on by default ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).

</details>

### Modulo by hand, and where it goes wrong

Modulo is easy to compute yourself, which is the best way to see its two weaknesses. Each leaf sorts
the candidates by VTEP address and numbers them from 0. The DF is the candidate whose number is the
network's ID modulo N, the number of candidates. The examples here assume that all leaves divide the
VNI. If yours divide the VLAN or EVI number, the sums are the same but the results can differ. Nokia's
Layer 2 guide doesn't say which one SR Linux uses.

**Uneven VNIs.** On `es-h1` there are two candidates: `leaf1` (`10.255.0.11`) is 0 and `leaf2`
(`10.255.0.12`) is 1. If the segment carries VNIs 10100, 10200 and 10300, every one of them is even,
so every VNI mod 2 is 0 and `leaf1` is DF for all three; `leaf2` never forwards a broadcast.

RFC 8584 §1.3.1 lists exactly this as the first problem with modulo: when the tags are all even, or all
odd, one of two Provider Edge (PE) routers is DF for every VLAN. A PE is the RFC's word for a leaf.

**Needless moves.** Now picture a segment on three leaves, `10.255.0.11`, `.12` and `.13`, numbered
0, 1 and 2, carrying VNIs 10100, 10101 and 10102. Modulo 3 gives 2, 0 and 1: one VNI each. If `.13`
fails, N drops to 2 and the results become 10100 mod 2 = 0, 10101 mod 2 = 1, 10102 mod 2 = 0. VNI
10100 had to move, since its DF died, but 10101 and 10102 also swap leaves although both their DFs
are still up.

A withdrawn route starts the new election at once, without the DF Wait timer. But every
move still means that one leaf must stop and another must start, and on SR Linux the new DF first
runs its activation timer. That is RFC 8584 §1.3.1's third problem, disruption for no good reason, and one of the
reasons HRW was added.

**How bad is it?** It depends on N. If the numbers are spread evenly, going from three leaves to two
moves two thirds of the networks, although only one third lost their DF. Going from two leaves to one
moves just the half that had to move. So on a pair, a failure causes no extra churn. The
uneven split is the weakness to watch for there.

```show
title: Modulo election on three leaves, before and after one fails
text: Step through the DF for three VNIs on a segment multihomed to three leaves, then remove one leaf.
simplifies: "A stage of its own: a segment on three leaves, not the lesson's lab. The leaves divide the VNI. Only the DF result per VNI is shown; the DF Wait timer is left out."
stage:
  nodes:
    srv: {at: [380, 250], kind: host, label: multihomed server}
    l1: {at: [130, 70], kind: router, label: "leaf 10.255.0.11"}
    l2: {at: [380, 70], kind: router, label: "leaf 10.255.0.12"}
    l3: {at: [630, 70], kind: router, label: "leaf 10.255.0.13"}
  links: [srv-l1, srv-l2, srv-l3]
tables:
  "DF per VNI":
    columns: [VNI, "N = 3", "N = 2 (.13 gone)"]
    rows: []
simulate:
  - caption: The three leaves sort their VTEP addresses and number themselves 0, 1 and 2. N = 3.
    ports: {l1:srv: {text: "index 0", tone: info}, l2:srv: {text: "index 1", tone: info}, l3:srv: {text: "index 2", tone: info}}
  - caption: 10100 mod 3 = 2, 10101 mod 3 = 0, 10102 mod 3 = 1. Each leaf is DF for one VNI.
    tables: {"DF per VNI": {set: [["10100", ".13", "-"], ["10101", ".11", "-"], ["10102", ".12", "-"]]}}
  - caption: Leaf .13 fails and its Type 4 route is withdrawn. The two survivors renumber, 0 and 1, and N = 2.
    ports: {l3:srv: {text: failed, tone: warn}}
  - caption: 10100 mod 2 = 0, 10101 mod 2 = 1, 10102 mod 2 = 0. VNI 10100 had to move, but 10101 and 10102 swap leaves too, though both their DFs are still up.
    tables: {"DF per VNI": {set: [["10100", ".13", ".11"], ["10101", ".11", ".12 (moved)"], ["10102", ".12", ".11 (moved)"]]}}
```

```quiz
question: "Two leaves share a segment that carries VNIs 10100, 10200 and 10300. With modulo election on the VNI, which leaf is DF?"
choices:
  - text: "The leaf with the lower VTEP address, for all three: every VNI is even, so VNI mod 2 is always 0"
    correct: true
    why: "RFC 8584 §1.3.1 names this case: with all-even tags, one of two PEs is DF for every VLAN."
  - text: "Each leaf for some of them, spread evenly"
    why: "Modulo spreads evenly only when the VNIs themselves are spread over the remainders."
  - text: "Both, for redundancy"
    why: "Exactly one DF per VNI per segment; two would duplicate every broadcast."
```

<details class="deeper"><summary>Going deeper: the HRW weight, step by step</summary>

HRW gives every candidate a pseudorandom **weight** for each Ethernet Tag and picks the highest. RFC
8584 §3.2 specifies the function so that every PE computes the same answer:

1. Concatenate the 4-byte Ethernet Tag V (the VNI, if the leaves elect on it) and the 10-byte ESI, in network byte
   order: 14 bytes.
2. Take their CRC-32 (a 32-bit Cyclic Redundancy Check) and drop the most significant bit: a 31-bit
   digest D(V, Es).
3. For each candidate's IP address Si (only its low-order 31 bits matter), compute
   `Wrand = (1103515245 × ((1103515245 × Si + 12345) XOR D) + 12345) mod 2^31`, where `XOR` is
   bitwise exclusive or.
4. The highest weight is the DF; ties go to the numerically lowest address. The second highest is the
   Backup DF, the leaf that takes over if the DF fails.

Why a hash, and not simply a better division? Division keeps the pattern of its input: numbers that are all even stay on one side. A hash scrambles the pattern, so it no longer matters how you number your networks.

Two properties follow. First, a leaf's weight for a VNI doesn't depend on which other leaves exist.
So when a leaf that was neither DF nor Backup DF for a VNI fails, nothing moves for that VNI. When the
DF fails, the Backup DF, already known, takes over.

Second, because the ESI is part of the digest, two segments on the same
pair of leaves don't end up with the same DF for the same VLANs (RFC 8584 §3.2). The algorithm also
works when some PEs have IPv4 and others IPv6 addresses, which modulo's ordered list can't handle.

**Where HRW comes from.** The idea came from web caching, where it maps each object to a server, and was published in 1998 ([RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584.html#section-3)).

</details>

```show
title: One copy for h1, chosen by DF election
text: h2 on leaf3 sends an ARP broadcast in VNI 10010.
simplifies: Modulo election shown for one VNI, and the leaves divide the VNI, not the VLAN or EVI number; HRW and preference elections pick a DF differently but block the non-DF the same way.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
tables:
  "DF election, ESI ...:01":
    columns: [index, VTEP]
    rows: []
simulate:
  - caption: leaf1 and leaf2 each sort the candidates they learned from Type 4 routes by VTEP address, so both build the same ordered list.
    tables: {"DF election, ESI ...:01": {set: [["0", 10.255.0.11], ["1", 10.255.0.12]]}}
  - caption: Modulo election, 10010 mod 2 = 0. Index 0, leaf1, is the DF for VNI 10010; leaf2 is non-DF.
    ports: {leaf1:h1: {text: DF, tone: ok}, leaf2:h1: {text: non-DF, tone: muted}}
  - caption: h2's broadcast reaches leaf3, which sends one copy to every VTEP on its flood list, including both of h1's leaves.
    send:
      - {from: h2, to: leaf3, label: "ARP · bcast", color: "#e8590c"}
      - {path: [leaf3, spine1, leaf1], label: "BUM copy", color: "#e8590c", at: 0.7}
      - {path: [leaf3, spine1, leaf2], label: "BUM copy", color: "#e8590c", at: 0.9}
  - caption: leaf1, the DF, sends it down lag1. leaf2 drops its copy before lag1, so h1 hears the broadcast exactly once. Unicast is not affected.
    send:
      - {from: leaf1, to: h1, label: "ARP · bcast", color: "#e8590c"}
      - {from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "non-DF"}
```

```quiz
question: "With modulo election on the VNI, VNI 10011 on a segment shared by 10.255.0.11 and 10.255.0.12. Which leaf is DF?"
choices:
  - text: "10.255.0.12, because 10011 mod 2 = 1 and index 1 is the higher address"
    correct: true
    why: "Candidates are sorted ascending (index 0 = .11, index 1 = .12), and the VNI modulo the count picks the index."
  - text: "10.255.0.11, because the lowest address always wins"
    why: "Lowest address only wins when VNI mod N is 0; different VNIs land on different leaves."
  - text: "Both, so each forwards half the broadcasts"
    why: "Exactly one DF per segment and VNI; two forwarders would duplicate every broadcast."
```

```quiz
question: "Why might an operator choose HRW over modulo election?"
choices:
  - text: "When a leaf joins or fails, modulo also moves VLANs whose DF is still up, while HRW only moves the VLANs that have to move"
    correct: true
    why: "Modulo depends on N, so a change in N also changes results for VLANs whose DF was fine; HRW's per-candidate weights are independent."
  - text: "HRW lets both leaves forward broadcasts"
    why: "Every algorithm elects exactly one DF per segment and VNI."
  - text: "Modulo only works with MPLS"
    why: "Modulo is the default for VXLAN too; the leaves may divide the VLAN, VNI or EVI number."
```

## Split horizon: VXLAN Local Bias

**The problem.** One more loop hazard remains. What if `h1` itself sends an ARP broadcast up `eth1` to `leaf1`? `leaf1` copies that broadcast across VXLAN to both `leaf3` (for `h2`) and `leaf2` (because `leaf2` is on its Route Type 3 flood list). If `leaf2` happened to be the DF for `es-h1`, it would send `h1`'s own broadcast straight back down `eth2` to `h1`.

Why is that worse than an odd echo? Think of a switch in the server's place. It would see frames from its own servers arrive from the fabric, and learn that they live out there. The DF rule can't help, because the DF is doing its job. The DF needs one more fact: where the frame first came in.

**The fix.** "Split horizon" means never sending traffic back out the way it came. In Multiprotocol Label Switching (MPLS) EVPN, leaves add a special ESI MPLS label to do this (RFC 7432 §8.3). VXLAN has no MPLS label stack, so **RFC 8365 §8.3.1** defines **Local Bias** instead:

1. A BUM VXLAN packet arrives at `leaf2`. `leaf2` checks its **outer source IP** (`10.255.0.11`).
2. `leaf2` knows from Route Type 4 that `10.255.0.11` shares `es-h1`.
3. So `leaf2` does not send that packet back out `lag1`. It still delivers it to its other local ports that are single-homed.

**What was gained.** In the MPLS version the packet carries the segment's name along with it. VXLAN has room for one identifier, the VNI, and not for a stack of them. One way out would be an address per segment on every leaf, so that the source address tells the story. Local bias needs only one address per leaf, and the RFC names that as its advantage ([RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1)).

**What it costs.** The receiving leaf no longer knows which segment a frame came from, only which leaf. So it blocks the frame on *every* segment it shares with that leaf. For this to be safe, the first leaf must have served all of them already. That local replication is the basis for the name ([RFC 9746 §1.2](https://www.rfc-editor.org/rfc/rfc9746.html#section-1.2)): the first leaf favors its local ports, and delivers a broadcast to all its own segments, even those where it isn't the DF ([RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1)).

**Where it bends.**

- If the first leaf can't deliver to a shared segment, nobody does, because the second leaf assumes it did. Nokia warns that broadcasts can be lost this way when a local subinterface is administratively disabled. SR Linux ties the filter to the Type 4 route, not to the Type 1 routes ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).
- It doesn't suit single-active segments. The standby leaf has switched its port off, so it can't deliver locally ([RFC 9746 §1.2](https://www.rfc-editor.org/rfc/rfc9746.html#section-1.2)).
- Leaves that use labels and leaves that use local bias must not share a segment ([RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1)). Some tunnels could support either method. Since March 2025, RFC 9746 lets each leaf announce which one it intends to use.

**A gap that both rules leave open.** Suppose the remote leaf hasn't learned the server's address yet, but both of the server's leaves have. It floods the frame to both. Each knows the address, takes the frame for ordinary unicast and delivers it, so the server gets two copies. It stops once the remote leaf learns the address.

MPLS avoids this with a separate label for flooded traffic. Plain VXLAN has no such mark; the RFC says the VXLAN Generic Protocol Extension (VXLAN-GPE), with its BUM traffic bit, would be needed ([RFC 8365 §8.3.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.3)).

```show
title: Local bias stops h1 hearing its own broadcast
text: h1 sends an ARP broadcast up its link to leaf1. Suppose leaf2 is the DF for this VNI.
simplifies: leaf1's local delivery to other ports and the copy to leaf3 are summarized in one step.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
start:
  ports: {leaf2:h1: {text: DF, tone: ok}, leaf1:h1: {text: non-DF, tone: muted}}
simulate:
  - caption: h1's bond hashes the broadcast onto its link to leaf1.
    send: [{from: h1, to: leaf1, label: "ARP · bcast", color: "#e8590c"}]
  - caption: leaf1 replicates it to every VTEP on its flood list, leaf2 and leaf3, with outer source address 10.255.0.11.
    send:
      - {path: [leaf1, spine1, leaf3], label: "BUM · src .11", color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2], label: "BUM · src .11", color: "#e8590c", at: 0.2}
  - caption: leaf2 is the DF, but it checks the outer source address. 10.255.0.11 shares this Ethernet Segment, so h1 already has the frame. leaf2 won't send it down lag1, though it still delivers to any single-homed ports.
    send: [{from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "local bias"}]
```

```quiz
question: "leaf2 is the DF. A broadcast arrives at leaf2 from VTEP 10.255.0.11, which shares es-h1. Does leaf2 send it down lag1?"
choices:
  - text: "No; local bias drops it because a leaf on the same segment already delivered it locally"
    correct: true
    why: "RFC 8365 local bias uses the outer source address: BUM from a peer on the same segment never goes back down that segment."
  - text: "Yes, because leaf2 is the DF"
    why: "DF status applies to BUM from elsewhere; local bias overrides it for traffic that came from the segment itself."
  - text: "No, because only unicast crosses lag1"
    why: "Broadcasts from other leaves do cross lag1 through the DF; this one is blocked because of where it came from."
```

## Aliasing and Mass Withdraw

Two final mechanisms make All-Active multihoming fast: aliasing in normal running, and mass withdraw during failures.

### Aliasing

**The problem.** Suppose `h1` hashes its first ARP request up `eth1` to `leaf1` only. `leaf1` learns `h1`'s MAC and advertises a Route Type 2 (`ESI = ...01`, next hop `10.255.0.11`). `leaf2` has never seen a frame from `h1`, so it advertises nothing. Without aliasing, `leaf3` would send 100% of `h2 → h1` traffic to `leaf1` alone.

**The fix.** With **Aliasing** (RFC 7432 §8.4), `leaf3` works it out from the ESI:

1. It reads `h1`'s Route Type 2 and sees the non-zero ESI `00:11:...01`.
2. It looks up every leaf that sent a **Route Type 1 (A-D per-EVI)** for that ESI: `10.255.0.11` and `10.255.0.12`.
3. It installs an Equal-Cost Multi-Path (ECMP) forwarding group across **both** leaves, even though `leaf2` never advertised `h1`'s MAC.

**Why "aliasing"?** One name, the ESI, stands for several addresses. In effect the second leaf says: "I haven't met this server, but anything on that segment can be reached through me." RFC 7432 gives two ways the one-sided picture comes about. The server's hash may keep one MAC address on one cable. Or the leaves learn from ARP, and each ARP message travels over only one cable ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4)).

**Why not have the leaves copy the address to each other?** They may do that too, and then both advertise it. But that takes time, and until it is done half the capacity stands idle. With aliasing the remote leaf can use both doors as soon as one leaf advertises the address, because the Type 1 routes were already there.

**What it takes.** The remote leaf must be allowed to install more than one next hop. On SR Linux the limit is set per tenant and starts at 1, so there is no sharing until you raise it. Nothing breaks without it, which makes it easy to miss: the server is reachable, yet one of its cables gets no traffic from the fabric.

### Mass Withdraw

**The problem.** Imagine `lag1` on `leaf1` connects not one server but a blade chassis or virtual switch holding 2,000 MAC addresses. The `leaf1–h1` link fails. Withdrawing 2,000 separate Route Type 2 MAC routes takes time, more as the number of MACs grows, and how much depends on the platform.

**The fix.** With **Mass Withdraw** (RFC 7432 §8.2), `leaf1` withdraws its **Route Type 1 (A-D per-ES)** for `es-h1`. As soon as `leaf3` receives that BGP withdrawal, it removes `10.255.0.11` from the `es-h1` ECMP group. All 2,000 MACs shift onto `leaf2` in one step, long before the separate Route Type 2 withdrawals finish arriving.

**Why it works.** The remote leaf doesn't have to store "this MAC address is behind that leaf" 2,000 times. It can store "this MAC address is on that segment" 2,000 times, and "that segment is behind these leaves" once. The withdrawal changes the one line. That is the pay-off for giving the segment a name, and the answer to the requirement that recovery shouldn't slow down as addresses are added.

**What it doesn't say.** The withdrawal speaks only for the leaf that sent it. The MAC entries stay valid as long as another leaf still advertises the segment. If none does, they become invalid at once ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)). And it helps only with failures the leaf survives to report. A leaf that loses power withdraws nothing, as the fold below explains.

<details class="deeper"><summary>Going deeper: failure cases and the single-active fallback</summary>

Multihoming protects the server from one leaf failing, but only if the failure is visible. Three cases behave differently:

- **The leaf–server link fails.** The leaf sees the port go down, withdraws its per-ES Type 1 route (mass withdraw), its Type 4 route (DF re-election) and, more slowly, its Type 2 routes. The server's bond drops the link as soon as it sees the port go down.
- **The whole leaf dies.** Its BGP sessions to the route reflectors go down when the hold timer expires ([RFC 4271 §6.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5)), or sooner if Bidirectional Forwarding Detection (BFD) is in use ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)), and the reflectors withdraw everything it sent. Remote leaves can stop using it even earlier. Once its loopback disappears from the underlay, routes with that next hop can't be resolved, so they are removed (RFC 4271 §9.1.2).
- **The leaf loses all its spine uplinks but stays up.** This is the dangerous one: `lag1` stays up, the server keeps hashing half its traffic to a leaf that cannot reach anyone. The fix is core-isolation or uplink tracking, which shuts the server-facing ports (or stops LACP) when the leaf has no route to the fabric. How it is configured is vendor-specific. FRR, for example, shuts the server ports when every tracked uplink is down ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

There is a fourth case, and it is good news that arrives too early: **a leaf comes back.** Its server port may be up before the leaf has learned its routes. The server sees a healthy link, sends half its traffic there, and loses it. SR Linux has a reload-delay timer that keeps the port dark for a set time after a boot. It has no default, so without configuration there is no delay ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). The price is a longer spell on one cable.

In single-active mode, remote leaves reach the segment's MACs only through the primary leaf. They keep the other leaf as a backup path, learned from the Type 1 routes with the Single-Active flag (RFC 7432 §8.4, §14.1.1). When the primary withdraws its per-ES route and there is one backup, the remote leaf can switch to it without waiting for new Type 2 routes. With more than one backup it can't tell which will take over, so it floods until new Type 2 routes arrive ([RFC 7432 §14.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-14.1.1)).

When `leaf2` also learns `h1`'s MAC, it advertises its own Type 2 route with the same ESI. Remote leaves then hold two routes for one MAC on one segment. RFC 7432 §15 compares the ESI precisely so that this is not mistaken for a host move.

</details>

```show
title: Aliasing spreads traffic, mass withdraw moves it at once
text: leaf3 has learned h1's MAC from leaf1 only.
simplifies: One MAC stands in for the 2,000 a blade chassis might have; the spine reflects every route.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
tables:
  "leaf3: next hops for ESI ...:01 MACs":
    columns: [VTEP, because]
    rows:
      - [10.255.0.11, "type 2 + type 1"]
simulate:
  - caption: Only leaf1 has seen h1's frames, so only leaf1 sent a Type 2 for h1, with ESI ...:01.
    send: [{path: [leaf1, spine1, leaf3], label: "type 2 · h1 · ESI ...:01", color: "#1c7ed6"}]
  - caption: Aliasing. leaf3 sees the non-zero ESI and finds Type 1 per-EVI routes for it from both leaves, so it builds an ECMP group over both.
    tables: {"leaf3: next hops for ESI ...:01 MACs": {set: [[10.255.0.12, "type 1 (aliasing)"]]}}
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "flow A", color: "#e8590c"}
      - {path: [h2, leaf3, spine1, leaf2, h1], label: "flow B", color: "#c2255c", at: 0.3}
  - caption: The leaf1–h1 link fails. leaf1 withdraws one route, its Type 1 per-ES for the segment.
    links: {h1:leaf1: down}
    send: [{path: [leaf1, spine1, leaf3], label: "WITHDRAW type 1 per-ES", color: "#c92a2a"}]
  - caption: Mass withdraw. leaf3 drops 10.255.0.11 from the group for every MAC on the segment at once, before any per-MAC Type 2 withdrawals arrive.
    tables: {"leaf3: next hops for ESI ...:01 MACs": {del: [10.255.0.11]}}
    send: [{path: [h2, leaf3, spine1, leaf2, h1], label: "all flows", color: "#e8590c"}]
```

```quiz
question: "leaf2 has never seen a frame from h1. Why does leaf3 still send some of its h1 traffic to leaf2?"
choices:
  - text: "Aliasing: h1's Type 2 carries ESI ...:01, and leaf2 sent a Type 1 per-EVI route for that ESI"
    correct: true
    why: "The ESI links the MAC to the segment, and Type 1 routes list every leaf on it, so leaf3 can load-share."
  - text: "leaf3 floods to both leaves until leaf2 learns h1"
    why: "h1's MAC is known, so traffic is unicast; aliasing, not flooding, adds leaf2."
  - text: "leaf1 forwards half of it to leaf2 over a peer link"
    why: "EVPN multihoming needs no peer link; leaf3 sends straight to leaf2."
```

```quiz
question: "A chassis with 2,000 MACs sits behind lag1, and leaf1's link to it fails. What lets leaf3 move all 2,000 at once?"
choices:
  - text: "leaf1 withdraws its Type 1 per-ES route, and leaf3 removes leaf1 from the segment's next hops"
    correct: true
    why: "Mass withdraw acts on the segment, so one withdrawal updates every MAC tied to that ESI. A leaf may send one such route per tenant network, but never one per MAC."
  - text: "leaf1 sends 2,000 Type 2 withdrawals very fast"
    why: "Those do follow, but one per MAC, so they take longer as the MAC count grows; the Type 1 per-ES withdrawal gets there first."
  - text: "DF election moves the MACs to the new DF"
    why: "DF election only governs BUM traffic toward the segment; unicast next hops follow Type 1 and Type 2 routes."
```

## Seen in a running lab

In `dc-evpn-multihoming-aliasing-mass-withdraw`, `h1` is dual-homed to `leaf1` and `leaf2` over
`lag1`, and both leaves configure ESI `00:11:11:11:11:11:11:11:11:01` with preference-based DF
election (`leaf1` preference 200). `leaf1` reports the segment and the election result:

```text
A:leaf1# show system network-instance ethernet-segments detail
...
Name                 : es-h1
Admin State          : enable              Oper State        : up
ESI                  : 00:11:11:11:11:11:11:11:11:01
Multi-homing         : all-active          Oper Multi-homing : all-active
Interface            : lag1
...
ES Activation Timer  : 3
DF Election          : preference          Oper DF Election  : preference
...
DF Candidates
...
Network-instances:
    tenant-a
     Candidates : 10.255.0.11 (DF), 10.255.0.12
     Interface : lag1.0
...
A:leaf1# show network-instance default protocols bgp routes evpn route-type 4 detail
...
Route Distinguisher: 10.255.0.12:0
ESI                : 00:11:11:11:11:11:11:11:11:01
Originating Router : 10.255.0.12
...
    Communities       : [df-election::DF-Type:Preference/DP:0/DF-Preference:100/AC:1, target:11:11:11:11:11:11]
...
```

`ES Activation Timer : 3` is SR Linux's per-segment activation timer, 3 seconds by default in its
YANG (Yet Another Next Generation) data model, the same length as the RFC's DF Wait timer. It does another job, though: it holds back a leaf that has just been elected.

The candidate list holds both
VTEPs, and `10.255.0.11` (`leaf1`) is DF because its preference 200 beats the 100 that `leaf2`
advertises in its Type 4 route's DF Election community. Its other community, `target:11:11:11:11:11:11`, is the
ES-Import RT; SR Linux built it from bytes 1–6 of the ESI.

On remote `leaf3` (no Type 4 routes, as expected), the Type 1 routes and the MAC table show
aliasing:

```text
A:leaf3# show network-instance default protocols bgp routes evpn route-type 1 summary
...
| u*>    | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 0          | 10.255.0.1                     | 0      | 10.255.0.11                    | 10010                          |
| *      | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 0          | 10.255.0.2                     | 0      | 10.255.0.11                    | 10010                          |
| u*>    | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 4294967295 | 10.255.0.1                     | 0      | 10.255.0.11                    | -                              |
| *      | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 4294967295 | 10.255.0.2                     | 0      | 10.255.0.11                    | -                              |
| u*>    | 10.255.0.12:10                 | 00:11:11:11:11:11:11:11:11:01  | 0          | 10.255.0.1                     | 0      | 10.255.0.12                    | 10010                          |
...
| u*>    | 10.255.0.12:10                 | 00:11:11:11:11:11:11:11:11:01  | 4294967295 | 10.255.0.1                     | 0      | 10.255.0.12                    | -                              |
...
A:leaf3# show network-instance tenant-a bridge-table mac-table all
...
| AA:C1:AB:7F:14:9E  | vxlan-interface:vxlan1.10                               | 8418278931 | evpn            | true    | N/A    | 2026-12-09T04:37:06.000Z                                |
|                    | esi:00:11:11:11:11:11:11:11:11:01                       |            |                 |         |        |                                                         |
...
A:leaf3# show tunnel-interface vxlan1 vxlan-interface 10 bridge-table unicast-destinations destination
...
| 00:11:11:11:11:11:11:11:11:01 | 8418278931        | 8418278931 | 10.255.0.11  | 10010      | up                 | 1(1/0)                      |
|                               |                   | 8418278929 | 10.255.0.12  | 10010      | up                 |                             |
...
```

Each leaf sends two kinds of Type 1 route: per-EVI (Tag-ID `0`, with the VNI `10010` as label) and
per-ES (Tag-ID `4294967295`, which is `0xFFFFFFFF`, the `MAX-ET` value). `leaf3` hears each one
through both route reflectors.

`h1`'s MAC points at the ESI, not at a VTEP. The ESI resolves to both
`10.255.0.11` and `10.255.0.12`. That is aliasing: both leaves are used for `h1`, even if only one
of them advertised the MAC. If one leaf's per-ES route is withdrawn, its VTEP leaves this list for
every MAC on the segment at once, which is mass withdraw.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Server `bond0` puts only 1 of 2 links into the active aggregator | Mismatched LACP `system-id-mac` or `admin-key` between `leaf1` and `leaf2` | Host `/proc/net/bonding/bond0` Partner MAC / Aggregator ID and leaf LAG config |
| Both `leaf1` and `leaf2` elect themselves DF (missing peer in candidate list) | Mismatched 10-byte ESI between `leaf1` and `leaf2`, or Route Type 4 not reflected | `ethernet-segments detail` candidate list and spine Route Type 4 table |
| Remote leaf `leaf3` sends all traffic for `h1` to one leaf only | Aliasing ECMP disabled on `leaf3` (`ecmp 1` default), or missing Route Type 1 per-EVI | `leaf3` MAC table destination (`vtep:` means no segment; `esi:` alone doesn't prove sharing), the list of VTEPs behind the ESI, and the `bgp-evpn ecmp` setting |
| Server loses half its outbound traffic when `leaf1` loses all spine uplinks | `lag1` stayed up on isolated `leaf1` without uplink tracking | Leaf operational group / uplink tracking and BGP neighbor state |

## Summary

- A server with two cables to two leaves should be able to use both, and it should keep working when one leaf or cable fails.
- The server needs no new software: both leaves send the same LACP system ID and key, so it sees one logical switch.
- EVPN multihoming needs no peer link, because the leaves coordinate with BGP routes over the existing spines.
- The cables to one server form an Ethernet Segment, and its 10-byte identifier lets a leaf say one thing about everything behind them.
- Route Type 4 lets the leaves on a segment find each other, and Route Type 1 tells every leaf that serves the tenant which leaves reach the segment.
- One leaf per segment and network is elected Designated Forwarder, and only that leaf sends broadcast traffic down to the server. Unicast is not affected.
- With VXLAN, local bias stops a server's own broadcast from coming back: a leaf doesn't forward a frame to a segment it shares with the leaf that sent it.
- Aliasing lets a remote leaf use both doors after only one leaf has advertised the address, and mass withdraw closes one door for every address in one step.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ethernet Segment (ES) | The set of links connecting a multihomed server or access switch to two or more leaves | Ethernet Segments and the 10-byte ESI |
| Ethernet Segment Identifier (ESI) | The 10-byte name of an Ethernet Segment, unique across the network | Ethernet Segments and the 10-byte ESI |
| All-active | The mode in which every leaf on the segment forwards unicast traffic at the same time | Ethernet Segments and the 10-byte ESI |
| Single-active | The mode in which only one leaf forwards, and the other stays on standby until a failure | Ethernet Segments and the 10-byte ESI |
| Route Type 4 | The route by which the leaves on one segment discover each other | Route Type 4 — Ethernet Segment (ES) Route |
| ES-Import Route Target | The tag built from the ESI, so that only leaves with a matching segment import the Type 4 route | Route Type 4 — Ethernet Segment (ES) Route |
| Route Type 1 | The route that tells every leaf serving the tenant about the segment, sent per segment and per EVI | Route Type 1 — Ethernet Auto-Discovery (A-D) Route |
| Designated Forwarder (DF) | The one leaf that forwards broadcast, unknown unicast and multicast traffic down a segment for a given network | Designated Forwarder (DF) election |
| Modulo election | The default rule: sort the leaves by address, divide the network's number by the number of leaves, and let the remainder pick the winner | Designated Forwarder (DF) election |
| Local bias | VXLAN's split-horizon rule: a leaf checks the outer source address and doesn't send the frame to a segment it shares with that sender | Split horizon: VXLAN Local Bias |
| Aliasing | A remote leaf sends to every leaf on the segment, even one that never advertised the server's address | Aliasing |
| Mass withdraw | One withdrawn per-ES route removes a leaf from the next hops of every address on the segment | Mass Withdraw |

## Check your understanding

1. Server `h1` connects `eth1` to `leaf1` and `eth2` to `leaf2` with 802.3ad LACP, but `bond0` leaves `eth2` in standby with a different Aggregator ID. What LACP parameter is most likely mismatched between `leaf1` and `leaf2`?

   <details class="deeper"><summary>Answer</summary>

   The LACP Partner System ID (`system-id-mac` or `system-priority`) or `admin-key`. Both leaves must advertise identical values so `h1` treats them as one logical switch.

   </details>

2. Why does remote leaf `leaf3` import Route Type 1 (A-D) for `es-h1` while ignoring Route Type 4 (ES) for `es-h1`?

   <details class="deeper"><summary>Answer</summary>

   Route Type 4 carries an ES-Import Route Target built from the ESI. Only leaves attached to `es-h1` (`leaf1` and `leaf2`) import it, for DF election. Route Type 1 carries the tenant's EVI Route Target (`target:65500:10010`), so every leaf in `tenant-a`, `leaf3` included, imports it for Aliasing and Mass Withdraw.

   </details>

3. `leaf1` (preference `200`) is elected DF and `leaf2` (preference `100`) is non-DF for `es-h1` in All-Active mode. Does `leaf2` drop *unicast* packets destined for `h1`?

   <details class="deeper"><summary>Answer</summary>

   No. DF election governs only **BUM** traffic sent down the Ethernet Segment. In All-Active mode, both DF and non-DF leaves forward unicast traffic normally.

   </details>

4. How does VXLAN EVPN prevent `leaf2` from looping a broadcast originated by `h1` on `leaf1` back down to `h1`, without using MPLS labels?

   <details class="deeper"><summary>Answer</summary>

   **Local Bias** (RFC 8365 §8.3.1). `leaf2` checks the outer VXLAN source IP (`10.255.0.11`). It knows from Route Type 4 that this peer shares `es-h1`, so it does not forward that BUM frame back out `lag1`.

   </details>

## Where you'll see this

- `dc-evpn-multihoming-mc-lag-no-peer-link`: configuring LACP `lag1` with a shared `system-id-mac` across `leaf1` and `leaf2`.
- `dc-evpn-multihoming-esi-type-4-type-1`: binding `es-h1` to a 10-byte ESI and inspecting Route Type 4 and Route Type 1.
- `dc-evpn-multihoming-df-election`: configuring RFC 9785 preference-based DF election (`200` vs `100`) and inspecting DF candidates.
- `dc-evpn-multihoming-aliasing-mass-withdraw`: enabling `ecmp 2` aliasing on `leaf3` and running a Mass Withdraw failover drill.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Sajassi et al., ["Requirements for Ethernet VPN (EVPN)"](https://www.rfc-editor.org/rfc/rfc7209.html), RFC 7209, May 2014: VPLS multihoming only single-active (§1), the all-active requirement (§3), flow-based load balancing (§4.1), the authors' affiliations (Where all-active multihoming came from)
- Sajassi et al., ["BGP MPLS-Based Ethernet VPN"](https://www.rfc-editor.org/rfc/rfc7432.html), RFC 7432, February 2015: VPLS "proven and widely deployed" but limited in multihoming and load balancing, important for data centers (§1); control-plane MAC learning (§4) (Where all-active multihoming came from)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): A Border Gateway Protocol 4 (BGP-4), routes with an unresolvable next hop are removed (failure cases fold)
- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5): BGP MPLS-Based Ethernet VPN, the Ethernet Segment Identifier, its types and its layout (figure)
- [RFC 7432 §7.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.1): the Ethernet Auto-discovery route (Route Type 1 figure)
- [RFC 7432 §7.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.4): the Ethernet Segment route (Route Type 4) fields
- [RFC 7432 §7.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.5): the ESI Label Extended Community and its Single-Active flag
- [RFC 7432 §7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6): the ES-Import Route Target
- [RFC 7432 §8](https://www.rfc-editor.org/rfc/rfc7432.html#section-8): multihoming functions; §8.1–§8.4 segment discovery, mass withdraw (§8.2), split horizon with the ESI label (§8.3), aliasing and backup paths (§8.4)
- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5): Designated Forwarder election, modulo, and the 3-second DF Wait timer
- [RFC 7432 §14.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-14.1.1): single-active redundancy, the primary and backup paths
- [RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15): MAC mobility, and why the same MAC on one ESI is not a move
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5): A Network Virtualization Overlay Solution Using EVPN, DF election with VXLAN, by host VLAN or by another ID that all leaves share
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): local bias, the VXLAN split-horizon rule
- [RFC 8584 §1.3.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.3.1): Framework for EVPN DF Election Extensibility, modulo's problems: all-even or all-odd tags give one PE every VLAN; a PE failure recomputes the DF for every VLAN (Modulo by hand)
- [RFC 8584 §2.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.1): the DF election state machine
- [RFC 8584 §2.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.2): the DF Election Extended Community and the fallback to modulo
- [RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584.html#section-3): Highest Random Weight (HRW) election
- [RFC 8584 §3.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-3.2): the HRW weight function (CRC-32 digest of Ethernet Tag and ESI, Wrand), lowest-address tie-break, Backup DF, mixed IPv4 and IPv6 PEs
- [RFC 9785](https://www.rfc-editor.org/rfc/rfc9785.html): Preference-Based EVPN Designated Forwarder (DF) Election
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_select`, `lacp_rate`
- [Linux `include/uapi/linux/if_bonding.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): `LACP_STATE_*` flag bits; [`include/net/bond_3ad.h`](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h): the 110-byte `lacpdu` structure
- [RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3), [§8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8): no dedicated link between the leaves, and recovery that doesn't depend on the number of MAC addresses; §4.5 and §6 of the same document: free grouping and automatic discovery
- [RFC 7275 §3.2](https://www.rfc-editor.org/rfc/rfc7275.html#section-3.2): Inter-Chassis Communication Protocol for Layer 2 Virtual Private Network Provider Edge Redundancy (L. Martini and others, June 2014), a standard sync protocol that can run without a dedicated link
- [IEEE 802.1: 802.1AX-2014, Link Aggregation Revision](https://www.ieee802.org/1/pages/802.1AX-2014.html): scope and approval date (December 10, 2014)
- [draft-sajassi-l2vpn-rvpls-bgp-00](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-rvpls-bgp-00.txt), "Routed VPLS using BGP" (March 23, 2010), §4: loops, duplicates and an unstable MAC table
- [draft-raggarwa-mac-vpn-00](https://www.ietf.org/archive/id/draft-raggarwa-mac-vpn-00.txt), "BGP MPLS Based MAC VPN" (March 26, 2010): an early ESI, Designated Forwarder and split-horizon label
- [draft-raggarwa-sajassi-l2vpn-evpn-00](https://www.ietf.org/archive/id/draft-raggarwa-sajassi-l2vpn-evpn-00.txt), "BGP MPLS Based Ethernet VPN" (October 18, 2010): the joint draft
- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5), [§8.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1), [§15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15): when an ESI must be configured by hand, the import filter built from it, and one MAC address on one segment
- [RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2), [§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4), [§8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5), [§14.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-14.1.1): sets of per-ES routes and what their withdrawal means, why aliasing is needed, service carving and when single-active is required, and several backup leaves
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5), [§8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1), [§8.3.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.3): which number the election may use, the reasoning behind local bias, and brief duplicates of flooded unicast
- [RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2), [§2.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.2), [§3](https://www.rfc-editor.org/rfc/rfc8584.html#section-3), [§4](https://www.rfc-editor.org/rfc/rfc8584.html#section-4): why one forwarder, the fallback, where HRW comes from, and attachment-circuit-influenced election
- [RFC 9722 §1.3 and §1.4](https://www.rfc-editor.org/rfc/rfc9722.html#section-1.3): Fast Recovery for EVPN Designated Forwarder Election (May 2025), a wait that is too short or too long, and the clock-synchronization design
- [RFC 4271 §6.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5): the BGP Hold Timer; [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): why Bidirectional Forwarding Detection exists
- [Linux bonding driver, bond_3ad.c](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c): the Synchronization check before a port carries traffic
- [RFC 9746 §1.2](https://www.rfc-editor.org/rfc/rfc9746.html#section-1.2): BGP EVPN Multihoming Extensions for Split-Horizon Filtering (March 2025), the two split-horizon methods, and local replication as the basis for the term local bias
- [RFC 9785 §1.1](https://www.rfc-editor.org/rfc/rfc9785.html#section-1.1), [§3](https://www.rfc-editor.org/rfc/rfc9785.html#section-3), [§4.3](https://www.rfc-editor.org/rfc/rfc9785.html#section-4.3): why operators wanted a preference, the default of 32767, and the non-revertive option (June 2025)
- [NVIDIA Cumulus Linux 5.9, Multi-Chassis Link Aggregation](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Layer-2/Multi-Chassis-Link-Aggregation-MLAG/): what one MC-LAG product requires, what crosses the peer link, and what happens when it fails
- [NVIDIA Cumulus Linux 5.9, EVPN Multihoming](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-59/Network-Virtualization/Ethernet-Virtual-Private-Network-EVPN/EVPN-Multihoming/): the benefits of replacing MC-LAG
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), section EVPN Layer 2 multihoming: LACP settings, manual ESI, per-ES routes per MAC-VRF, local bias filters, standby signaling, reload-delay timer
- [Nokia SR Linux data models, v25.10.1, Ethernet Segments](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang): DF algorithm types, boot and activation timers
- [FRR 10.4 user guide: BGP, EVPN Multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): one MAC address on several leaves, ESI types, preference election, uplink tracking, working without per-EVI routes
- [FRR 10.4 source, zebra_evpn_mh.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c): what an FRR leaf does when a peer uses another DF algorithm
