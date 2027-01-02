# Data center fabric troubleshooting

## Introduction

**What this lab is.** A complete Ethernet Virtual Private Network (EVPN) and Virtual Extensible LAN
(VXLAN) fabric, built from the pieces of every series in this module: the routed underlay, the
overlay sessions, stretched subnets, a dual-homed server and routing between subnets. This time
nobody tells you what was changed. You work from symptoms.

**The skill it trains.** Every overlay service rests on the layers beneath it, so a failure high up
can be a side effect of a broken layer underneath. The method this lab teaches is to divide the
fabric by layer and check each one from the bottom up, with the state tables each layer keeps,
before touching any configuration.

**Where it came from.** The layers are the module's own: `dc-primer` tells how the design came
about, and each reading, `dc-reading-clos-underlay`, `dc-reading-vxlan-evpn-l2`,
`dc-reading-evpn-irb-border` and `dc-reading-evpn-multihoming`, covers one of them in depth.

**Where this lab fits.** This is the last lab of the data center module, after the border leaf
series. It uses what the leaf-spine, EVPN-VXLAN layer 2, EVPN routing and multihoming series built.

## Before you start

Finish the five FRRouting (FRR) data center series first:

- `dc-leaf-spine-underlay-ebgp-underlay-frr` through `dc-leaf-spine-underlay-fast-failover-frr`: the leaf-spine underlay, the routed network between the leaves
- `dc-evpn-vxlan-l2-evpn-overlay-frr` through `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: the Layer 2 overlay, which stretches a server network across leaves
- `dc-evpn-irb-anycast-gateways-frr` through `dc-evpn-irb-route-type-5-forwarding-frr`: routing between subnets inside one tenant
- `dc-evpn-multihoming-mc-lag-no-peer-link-frr` through `dc-evpn-multihoming-aliasing-mass-withdraw-frr`: multihoming, one server connected to two leaves
- `dc-border-leaf-vrf-lite-handoff-frr` through `dc-border-leaf-default-route-injection-frr`: the border leaf, where the fabric meets outside networks

## Scenario

An Ethernet Virtual Private Network (EVPN) and Virtual Extensible LAN (VXLAN) leaf-spine fabric has just finished a maintenance window. Four incident tickets have landed in your queue. Every switch runs FRR on Linux. The fabric has two spines, three leaves and three servers:

- `spine1` and `spine2` are the underlay spines (Autonomous System Number (ASN) `65000`). They also act as EVPN Route Reflectors (RRs) for the overlay, ASN `65500`.
- `leaf1`, `leaf2` and `leaf3` are the leaves, each in its own underlay ASN.

- `h1` (`192.168.10.10/24`, `vlan10`) is dual-homed with a Link Aggregation Control Protocol (LACP) bond, `bond0`, across `leaf1` and `leaf2`.
- `h2` (`192.168.10.20/24`, `vlan10`) is single-homed to `leaf3`.
- `h3` (`192.168.20.30/24`, `vlan20`) is single-homed to `leaf3`.

The four tickets are independent faults somewhere in the fabric. Diagnose each symptom from the live state tables, fix only what is broken, and verify with `labctl check`.

| Node | Role | Underlay ASN | Loopback / VTEP (VXLAN Tunnel Endpoint) | Tenant services |
|------|------|--------------|-----------------|-----------------|
| `spine1` | Spine / EVPN RR | `65000` | `10.255.0.1/32` | Underlay + EVPN RR |
| `spine2` | Spine / EVPN RR | `65000` | `10.255.0.2/32` | Underlay + EVPN RR |
| `leaf1` | Multihomed leaf 1 | `65101` | `10.255.0.11/32` | `br10` (L2 VNI (VXLAN Network Identifier) `10010`, gateway `192.168.10.1/24`), `bond1` to `h1`, Virtual Routing and Forwarding (VRF) `tenant-a` (L3 VNI `50000`) |
| `leaf2` | Multihomed leaf 2 | `65102` | `10.255.0.12/32` | `br10` (L2 VNI `10010`, gateway `192.168.10.1/24`), `bond1` to `h1`, VRF `tenant-a` (L3 VNI `50000`) |
| `leaf3` | Compute leaf 3 | `65103` | `10.255.0.13/32` | `br10` (L2 VNI `10010`, gateway `192.168.10.1/24`), `br20` (L2 VNI `10020`, gateway `192.168.20.1/24`), VRF `tenant-a` (L3 VNI `50000`) |
| `h1` | Dual-homed server | — | — | `bond0` `192.168.10.10/24` (gateway `192.168.10.1`) |
| `h2` | Server (`vlan10`) | — | — | `eth1` `192.168.10.20/24` (gateway `192.168.10.1`) |
| `h3` | Server (`vlan20`) | — | — | `eth1` `192.168.20.30/24` (gateway `192.168.20.1`) |

On every leaf, the pieces are the Linux devices you built in the FRR data center series:

- a bridge per Media Access Control Virtual Routing and Forwarding instance (MAC-VRF): `br10`, `br20`;
- a VXLAN device per VNI: `vxlan10010`, `vxlan10020`, `vxlan50000`;
- a bridge `br50000` for the L3 VNI;
- a VRF device `tenant-a`, bound to routing table `1001`.

FRR's zebra daemon reads them from the kernel over netlink, and `bgpd` advertises them in EVPN.

## Concepts for this lab

This lab touches every layer of an EVPN-VXLAN data center fabric. Each layer has its own reading lesson: `dc-reading-clos-underlay`, `dc-reading-vxlan-evpn-l2`, `dc-reading-evpn-irb-border` and `dc-reading-evpn-multihoming`. This section gives you the diagnostic model: what each layer does, what healthy looks like, and which FRR and Linux commands show it.

### The four-layer EVPN-VXLAN dependency stack

Every overlay service rests on the layers beneath it, so troubleshoot from the bottom up. Fixing a symptom at layer 4 before checking layers 1 to 3 wastes time, because an upper-layer failure is often a side effect of a broken foundation.

**Layer 1: underlay routing and Equal-Cost Multi-Path (ECMP).** The underlay's only job is to make every leaf's loopback reachable. Every leaf peers with both spines over `/31` External Border Gateway Protocol (eBGP) links, and they exchange the `/32` Internet Protocol (IP) addresses of the VTEP loopbacks. A healthy leaf receives two valid paths for every remote loopback in its Border Gateway Protocol (BGP) table, one per spine. It then installs *both* uplinks (`eth1`, `eth2`) in its routing table, so VXLAN flows spread across both spines. In FRR the BGP table (`show bgp ipv4 unicast`) and the routing table (`show ip route`) are separate views. zebra installs only what `bgpd` hands it: the best path plus any multipaths.

**Layer 2: the overlay EVPN control plane.** Each leaf peers from its loopback with `spine1` (`10.255.0.1`) and `spine2` (`10.255.0.2`) in overlay AS `65500`. EVPN routes travel in Address Family Identifier (AFI) 25 / Subsequent Address Family Identifier (SAFI) 70 (Request for Comments (RFC) 7432 §7). The spines reflect routes without changing their next hops. So every leaf sees each remote VTEP directly as the overlay next hop. Route targets decide which routes a leaf imports into which VNI or VRF.

**Layer 3: MAC-VRFs and EVPN multihoming.** Each stretched Virtual LAN (VLAN) is a bridge holding local ports (or bonds) and a VXLAN device.

- Leaves find their flood-list peers through **Route Type 3 (Inclusive Multicast Ethernet Tag (IMET))**.
- They exchange host MAC addresses through **Route Type 2 (MAC/IP)**.
- Two leaves sharing a server's bond coordinate through an **Ethernet Segment (ES)**, named by an Ethernet Segment Identifier (ESI). **Route Type 4 (Ethernet Segment)** lets them find each other and elect a Designated Forwarder (DF).
- **Route Type 1 (Ethernet Auto-Discovery (A-D))** gives remote leaves aliasing and mass withdraw (RFC 7432 §8).

**Layer 4: the IP-VRF and symmetric Integrated Routing and Bridging (IRB).** A distributed anycast gateway is a bridge with the shared gateway MAC and address, placed in VRF `tenant-a` (RFC 9135 §3 to §5). So every host routes at its own leaf. Leaves exchange tenant subnets as **Route Type 5 (IP Prefix)** over the shared L3 VNI `50000` (RFC 9136 §4.4). Each route carries the leaf's Router's MAC (RMAC), so the egress leaf does a second lookup in the tenant VRF. On Linux, an interface joins a VRF by being enslaved to the VRF device. Its connected subnet then lives in table `1001`, and FRR's `redistribute connected` under `router bgp ... vrf tenant-a` picks it up.

`vlan10` has its gateway on all three leaves, so every leaf holds `192.168.10.0/24` as a connected subnet. How does traffic still go straight to the leaf where a `vlan10` server sits? FRR installs the Route Type 2 (MAC/IP) routes of remote `vlan10` servers as `/32` routes in `tenant-a`. For example, `show ip route vrf tenant-a` on `leaf1` lists `192.168.10.20/32` via `10.255.0.13` (`leaf3`) on `br50000`.

### Why the fabric has these layers

Each layer exists because of a problem the one below it can't solve. Knowing the problem helps you judge what a layer should be doing. The history behind each one is in the reading lessons.

**Why an overlay on top of an underlay?** Tenants want their own networks, stretched across racks. The spines should not have to know about any of them. So a leaf wraps each frame in an outer packet, and the network between the leaves forwards on the outer address without caring what is inside ([RFC 7364 §4.1](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.1)). The price is that one fault can live in either of two networks, each with its own tables. Working out which is the first job in any ticket.

**Why eBGP and ECMP underneath?** A Clos fabric gives each leaf several equal paths to every other, and sending over all of them is its basic way to share load ([RFC 7938 §6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1)). RFC 7938 proposes eBGP for this job, partly because the protocol's inner workings are simpler than those of link-state protocols ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)).

**Why a control plane on top?** The first VXLAN design learned where hosts live from the source addresses of frames, with unknown destinations flooded ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). EVPN puts that knowledge in BGP routes instead, so learning needs no flooding, and route reflectors save every leaf from peering with every other ([RFC 8365 §4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4)). It also helps you: what a leaf believes is written down as a route you can look up.

**Why multihoming in EVPN?** A server bonded to two leaves survives the loss of either. The requirements for EVPN asked for this without a dedicated link between the two leaves ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)). So the pair has to agree through BGP on who does what. One example is the Designated Forwarder. For a given VLAN, it is the only leaf of the pair that sends broadcast and multicast traffic on to the server ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)).

**Why route on both leaves?** In symmetric IRB the sending leaf and the receiving leaf each do a routing lookup. In return, a leaf needs Address Resolution Protocol (ARP) entries only for its own hosts, not for every host of the tenant ([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).

### Comparing a working leaf against a failing leaf

In a symmetric Clos fabric, leaves serving the same tenant should show mirror-image state. When a ticket affects one leaf or one service, don't guess at configuration lines. Compare three views side by side, on a healthy leaf and on the affected one:

1. **Control plane.** The BGP tables: the underlay route on each leaf, and the EVPN route types (`es`, `ead`, `multicast`, `macip`, `prefix`) on a spine and on the affected leaf. Was the route originated, reflected, received and accepted?
2. **Service definitions and bindings.** `show running-config` in FRR and `ip -d link` in Linux, compared line by line between leaves that should match. Look at neighbor and AS settings, which bridge or VRF each interface belongs to, bond and LACP settings, VNI parameters and segment identifiers.
3. **Data plane.** The kernel tables FRR programs: `ip route`, `bridge fdb` and the VXLAN flood entries. Did control-plane state actually land in forwarding?

A route in the spine's BGP table does not prove forwarding on a leaf. An `Established` session does not prove ECMP or imported tenant routes. Find the exact boundary where state stops: between BGP table and routing table, between spine and leaf, or between local port and gateway. That boundary points at the root cause.

<details class="deeper"><summary>Going deeper: one route's journey, link by link</summary>

Every piece of overlay state on a remote leaf is the end of a chain that starts with a configuration line on another leaf. Knowing the links of the chain tells you where to look next when the end is missing.

1. **Local state exists.** A port is up, a MAC is learned, a subnet is connected, a segment is configured. No local state, no route.
2. **The route is originated.** The leaf's BGP builds the EVPN route with its Route Distinguisher (RD), route targets and extended communities, and lists it in its own EVPN table as locally originated.
3. **The route is reflected.** Each spine receives it, keeps the next hop unchanged (RFC 4456 §10), and sends it to every other leaf. Two spines means two copies on every leaf.
4. **The route is imported.** The receiving leaf compares the route targets with its import list for each VNI and VRF. A route can sit in the leaf's BGP table and still be imported nowhere.
5. **The next hop resolves.** The VTEP address must be reachable in the underlay. A route whose next hop is unreachable is kept but not used (RFC 4271 §9.1.2).
6. **Forwarding is programmed.** The routing process hands the result to the forwarding plane: a route in the VRF table, a MAC entry pointing at a VTEP or segment, a flood-list entry.
7. **Packets follow.** Only now does traffic depend on the route.

For underlay routes the chain is shorter (no reflection, no route targets) but the same shape: received, selected as best or multipath, installed. Comparing the same link on a working leaf and on the affected leaf tells you whether the break is before or after it.

</details>

### Reading the diagnostic output

| Command | Where | Key fields |
|---|---|---|
| `show bgp summary` | FRR | Every session `Established` (an uptime, not a state name), `PfxRcd` and `PfxSnt` per address family |
| `show bgp ipv4 unicast <ip/32>` | FRR | `Paths: (N available, best #1)`; a second path marked `multipath` is used for ECMP, one without it is a backup only |
| `show ip route <ip/32>` | FRR | One `*` line per installed next hop: two lines (`eth1`, `eth2`) for ECMP across both spines |
| `show evpn es` and `show evpn es detail` | FRR | Each ESI with `Type` (`L` local, `R` remote, `N` non-DF), the interface, and the peer `VTEPs` sharing it |
| `show bgp l2vpn evpn route type es` | FRR (spine) | One Route Type 4 per leaf per ESI: two leaves on one segment show the *same* ESI twice |
| `show evpn vni` and `show evpn vni <VNI>` | FRR | `# Remote VTEPs` and `Remote VTEPs for this VNI` (the flood list), `Tenant VRF` |
| `show evpn mac vni <VNI>` | FRR | `local` MACs on a port or bond, `remote` MACs on a VTEP or an ESI |
| `show bgp l2vpn evpn route type multicast` | FRR | Route Type 3 from every leaf that has the VNI, with the route targets it carries |
| `show ip route vrf tenant-a` | FRR | `C>*` connected tenant subnets and `B>*` subnets from other leaves via `br50000` |
| `ip -br link show master tenant-a` | Linux | The interfaces that belong to the VRF |
| `bridge fdb show dev vxlan10010` | Linux | `00:00:00:00:00:00 dst <VTEP>` lines are the flood list in the kernel |

## Part 1 — Divide by layer before touching config

### Why layered isolation beats guessing

An EVPN-VXLAN fabric stacks four layers: underlay routing, overlay BGP, Layer 2 switching and multihoming, and Layer 3 IRB. A fault low in the stack shows up as symptoms higher up. So verify from layer 1 upward, and compare state across leaves before you change any configuration.

```mermaid
flowchart TD
  L1["1. Underlay eBGP & ECMP<br/>show bgp / show ip route"] --> L2["2. Overlay EVPN<br/>sessions & Route Types 1-5"]
  L2 --> L3["3. MAC-VRF & multihoming<br/>flood list, MAC table, ES/DF"]
  L3 --> L4["4. IP-VRF & IRB<br/>VRF members, tenant-a routes"]
```

**Predict.** If a leaf loses underlay reachability to a remote VTEP loopback, which of the four layers above break at the same time, and why does checking layer 1 first save you from chasing overlay symptoms?

```show
title: Check the layers bottom up, one table per layer
text: Simulated. A healthy fabric built layer by layer; each step names the table that proves that layer before you look at the next one.
tables:
  "Bottom-up checklist":
    columns: [layer, where to look, healthy]
    rows: []
simulate:
  - caption: "Layer 1, the underlay. leaf3 advertises its loopback 10.255.0.13/32 over eBGP to both spines."
    send:
      - {from: leaf3, to: spine1, label: "UPDATE 10.255.0.13/32", color: "#1c7ed6"}
      - {from: leaf3, to: spine2, label: "UPDATE 10.255.0.13/32", color: "#1c7ed6"}
  - caption: "Both spines pass it on to leaf1. Healthy: show ip route 10.255.0.13/32 on leaf1 lists next hops through both uplinks, eth1 and eth2."
    send:
      - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.13/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.13/32, AS_PATH: "65000 65103", NEXT_HOP: 10.0.1.1}}
      - {from: spine2, to: leaf1, label: "UPDATE 10.255.0.13/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.13/32, AS_PATH: "65000 65103", NEXT_HOP: 10.0.2.1}}
    tables: {"Bottom-up checklist": {set: [["1 underlay", "show ip route", "2 next hops per VTEP"]]}}
  - caption: "Layer 2, the overlay. Over those loopbacks every leaf runs an EVPN session from lo to each spine in AS 65500. Healthy: every session Established, EVPN prefixes received."
    send:
      - {from: leaf1, to: spine1, label: "EVPN session · AS 65500", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "EVPN session · AS 65500", color: "#1c7ed6"}
    tables: {"Bottom-up checklist": {set: [["2 overlay", "show bgp summary", "Established, PfxRcd"]]}}
  - caption: "Layer 3, the MAC-VRF. leaf3 announces vlan10 (VNI 10010) with a Route Type 3 (IMET); spine1 reflects it to leaf1 with the next hop unchanged. Healthy: leaf1's flood list for vlan10 (VNI 10010) holds the remote VTEPs."
    send:
      - path: [leaf3, spine1, leaf1]
        label: "EVPN Type 3 · VNI 10010"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-3), Route type: 3 (IMET), Originator IP: 10.255.0.13, Next hop: 10.255.0.13, VNI: 10010}
    tables: {"Bottom-up checklist": {set: [["3 MAC-VRF", "show evpn vni 10010", "remote VTEPs listed"]]}}
  - caption: "Layer 4, the IP-VRF. leaf1 advertises its tenant-a routes as Route Type 5 (IP Prefix) over the L3 VNI 50000, and leaf3 receives them. Healthy: each leaf's tenant-a table shows its own connected subnets and B routes from the others."
    send:
      - path: [leaf1, spine2, leaf3]
        label: "EVPN Type 5 · tenant-a"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-5), Route type: 5 (IP Prefix), Prefix: 192.168.10.0/24, Next hop: 10.255.0.11, VNI: 50000}
    tables: {"Bottom-up checklist": {set: [["4 IP-VRF", "show ip route vrf tenant-a", "C + B routes"]]}}
```

## Part 2 — Ticket 1: underlay load imbalance on `leaf3`

### Symptom

Fabric telemetry reports that `leaf3` sends 100% of its VXLAN traffic toward one spine (`spine1` or `spine2`; it can differ from run to run), leaving its link to the other spine idle even though both underlay eBGP sessions are up. Compare `leaf3`'s BGP table, routing table, and BGP configuration for `10.255.0.11/32` against `leaf1`'s view of `10.255.0.13/32`.

```mermaid
flowchart TD
  S1["spine1 · AS 65000"]
  S2["spine2 · AS 65000"]
  L3["leaf3 · AS 65103"]
  L3 -->|"all traffic (one spine)"| S1
  L3 -.->|"idle (the other)"| S2
```

**Predict.** With both spine sessions up, what is the difference between seeing one valid path in the BGP table, and seeing two valid paths in the BGP table while only one appears in the routing table?

```show
title: Healthy underlay ECMP, counted at each stage
text: "Simulated: what a healthy leaf3 shows for leaf1's loopback. Live: BGP KEEPALIVEs on leaf3–spine2, proof that the sessions on that link are up."
live: {link: "leaf3:eth2", filter: "tcp port 179", match: KEEPALIVE, label: KEEPALIVE, color: "#1c7ed6"}
tables:
  "leaf3: BGP paths to 10.255.0.11/32":
    columns: [neighbor, AS_PATH]
    rows: []
  "leaf3: route table 10.255.0.11/32":
    columns: [next hop, interface]
    rows: []
simulate:
  - caption: "leaf1 advertises 10.255.0.11/32 over its eBGP sessions to both spines, one per uplink."
    send:
      - {from: leaf1, to: spine1, label: "UPDATE 10.255.0.11/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.11/32, AS_PATH: "65101", NEXT_HOP: 10.0.1.0}}
      - {from: leaf1, to: spine2, label: "UPDATE 10.255.0.11/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.11/32, AS_PATH: "65101", NEXT_HOP: 10.0.2.0}}
  - caption: "Each spine adds AS 65000 and sends the route on to leaf3. Stage one, the BGP table: show bgp ipv4 unicast 10.255.0.11/32 on leaf3 shows two valid paths, one from each spine."
    send:
      - {from: spine1, to: leaf3, label: "UPDATE 10.255.0.11/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.11/32, AS_PATH: "65000 65101", NEXT_HOP: 10.0.5.1}}
      - {from: spine2, to: leaf3, label: "UPDATE 10.255.0.11/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.11/32, AS_PATH: "65000 65101", NEXT_HOP: 10.0.6.1}}
    tables: {"leaf3: BGP paths to 10.255.0.11/32": {set: [[10.0.5.1, "65000 65101"], [10.0.6.1, "65000 65101"]]}}
  - caption: "Stage two, the routing table. A healthy leaf3 installs both, one next hop per uplink, so show ip route lists two * lines, eth1 and eth2."
    tables: {"leaf3: route table 10.255.0.11/32": {set: [[10.0.5.1, eth1], [10.0.6.1, eth2]]}}
    ports: {leaf3:eth1: {text: installed, tone: ok}, leaf3:eth2: {text: installed, tone: ok}}
  - caption: "Stage three, the traffic. leaf3 hashes each VXLAN flow onto one of the two next hops, so both uplinks carry traffic toward leaf1."
    send:
      - {path: [leaf3, spine1, leaf1], label: "VXLAN flow A", color: "#e8590c", pdu: {proto: VXLAN (UDP), Outer src IP: 10.255.0.13, Outer dst IP: 10.255.0.11, UDP dst port: 4789}}
      - {path: [leaf3, spine2, leaf1], label: "VXLAN flow B", color: "#e8590c", at: 0.4}
  - caption: "The method: count the paths at each stage (sessions, BGP table, routing table) on leaf3 and on a healthy leaf. The first stage where the counts differ is where to look next."
    ports: {leaf3:eth1: null, leaf3:eth2: null}
```

Start your investigation on `leaf3`:

```on:leaf3
show bgp summary
show bgp ipv4 unicast 10.255.0.11/32
show ip route 10.255.0.11/32
```

And compare with `leaf1`:

```on:leaf1
show ip route 10.255.0.13/32
```

**Task 1.** Diagnose why `leaf3` uses only one spine in the underlay and restore active-active two-path ECMP on `leaf3` toward `leaf1` (`10.255.0.11/32`) and `leaf2` (`10.255.0.12/32`).

### Verify your fix

Confirm `show ip route 10.255.0.11/32` on `leaf3` lists next hops through both `eth1` and `eth2`, and that `show bgp ipv4 unicast 10.255.0.11/32` now marks both paths `multipath`. Explain to yourself *why* the BGP table held two valid paths while the routing table used only one.

## Part 3 — Ticket 2: multihoming split between `leaf1` and `leaf2`

### Symptom

Server `h1`'s LACP `bond0` shows both `eth1` and `eth2` up in one aggregator. Yet `leaf1` and `leaf2` do not list each other as peers on `h1`'s Ethernet Segment, and `spine1`'s EVPN Route Type 4 table does not show both leaves sharing a single segment.

```mermaid
flowchart TD
  L1["leaf1 · bond1<br/>sees no segment peer"] --- H1["h1 · bond0"]
  L2["leaf2 · bond1<br/>sees no segment peer"] --- H1
```

**Predict.** If `h1`'s bond has both links active, which EVPN table on `spine1` proves whether `leaf1` and `leaf2` are advertising the same segment? And why can LACP look healthy while EVPN does not?

```show
title: A healthy all-active Ethernet Segment, and where each fact shows
text: Simulated. How leaf1 and leaf2 come to share h1's segment and elect one Designated Forwarder (DF); values from this lab's configs.
tables:
  "leaf1: h1's segment":
    columns: [VTEP, role]
    rows: [[10.255.0.11, local]]
  "leaf2: h1's segment":
    columns: [VTEP, role]
    rows: [[10.255.0.12, local]]
simulate:
  - caption: "h1's bond0 runs LACP on both links. Both leaves' bond1 answer with actor system 00:00:00:00:01:01 and priority 100, so h1 sees one partner and puts eth1 and eth2 in one aggregator."
    send:
      - {from: h1, to: leaf1, label: "LACPDU · actor h1", color: "#1c7ed6"}
      - {from: h1, to: leaf2, label: "LACPDU · actor h1", color: "#1c7ed6"}
      - {from: leaf1, to: h1, label: "sys 00:00:00:00:01:01", color: "#1c7ed6", at: 0.8}
      - {from: leaf2, to: h1, label: "sys 00:00:00:00:01:01", color: "#1c7ed6", at: 0.8}
    ports: {h1:eth1: {text: same aggregator, tone: ok}, h1:eth2: {text: same aggregator, tone: ok}}
  - caption: "The leaves find each other in EVPN instead. Each originates a Route Type 4 (Ethernet Segment) for its bond1 segment toward the route reflectors."
    send:
      - {from: leaf1, to: spine1, label: "EVPN Type 4 · bond1", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN RT-4), Route type: 4 (Ethernet Segment), Originator IP: 10.255.0.11, Next hop: 10.255.0.11}}
      - {from: leaf2, to: spine1, label: "EVPN Type 4 · bond1", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN RT-4), Route type: 4 (Ethernet Segment), Originator IP: 10.255.0.12, Next hop: 10.255.0.12}}
  - caption: "spine1 reflects each leaf's Route Type 4 to the other leaf, next hop unchanged."
    send:
      - {from: spine1, to: leaf2, label: "Type 4 from leaf1", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "Type 4 from leaf2", color: "#1c7ed6"}
  - caption: "Each leaf accepts the other as a peer on the segment, which becomes local and remote, and both run the same election. With DF preference the higher value wins: leaf1 (200) over leaf2 (100), so leaf1 is DF and leaf2 is marked N."
    tables:
      "leaf1: h1's segment": {set: [[10.255.0.11, DF], [10.255.0.12, non-DF]]}
      "leaf2: h1's segment": {set: [[10.255.0.11, DF], [10.255.0.12, non-DF]]}
    ports: {leaf1:eth3: {text: DF, tone: ok}, leaf2:eth3: {text: non-DF, tone: muted}}
  - caption: "What healthy looks like at each check: /proc/net/bonding/bond0 on h1 with both links in one aggregator, show evpn es detail on each leaf naming the other leaf as peer VTEP, and spine1 holding a Route Type 4 from each leaf for one segment."
```

Start your investigation on `h1`, `leaf1`, `leaf2`, and `spine1`:

```bash on:h1
cat /proc/net/bonding/bond0
```

```on:leaf1
show evpn es detail
```

```on:leaf2
show evpn es detail
```

```on:spine1
show bgp l2vpn evpn route type es
```

```vendors
ios-xe:
  cmd: show l2vpn evpn ethernet-segment detail
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst_standalones/Multihoming/multihoming-in-bgp-evpn-vxlan-fabric.pdf
junos:
  cmd: show evpn instance extensive
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/evpn/topics/topic-map/evpn-mh-df-election.html
sros:
  cmd: show router bgp routes evpn eth-seg
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```

**Task 2.** Diagnose why `leaf1` and `leaf2` are not peering on the same EVPN Ethernet Segment for `h1` and restore all-active multihoming with a single elected DF.

### Verify your fix

Confirm `show evpn es` on `leaf1` and on `leaf2` now shows the segment toward `h1` as both local and remote, each with the other leaf as its peer, and that exactly one of them is the DF (the other is marked `N`). Explain how Route Type 4 scopes segment peering to the right leaves.

## Part 4 — Ticket 3: stretched `vlan10` unreachable between `h1` and `h2`

### Symptom

`h1` (`192.168.10.10`) and `h2` (`192.168.10.20`) belong to the same Layer 2 broadcast domain (`vlan10`, VNI `10010`), yet **Ticket 3 test: Ping h1 → h2 (vlan10 L2)** fails with 100% packet loss.

```mermaid
flowchart LR
  H1["h1 · .10.10"] --- L12["leaf1 / leaf2<br/>br10"]
  L12 -.-x|"no L2 reachability"| L3["leaf3<br/>br10"]
  L3 --- H2["h2 · .10.20"]
```

**Predict.** Before an Address Resolution Protocol (ARP) broadcast from `h1` can reach `h2`, what must appear in `leaf3`'s flood list for VNI `10010`, and which EVPN route type puts it there?

```show
title: How a healthy vlan10 floods an ARP from h1 to h2
text: Simulated. What a healthy vlan10 looks like before and during the first broadcast that crosses the fabric, seen from leaf1.
tables:
  "leaf1: vlan10 (VNI 10010) flood list":
    columns: [remote VTEP, kernel entry]
    rows: []
simulate:
  - caption: "leaf2 and leaf3 each announce VNI 10010 with a Route Type 3 (IMET), and the spines reflect them to leaf1. Healthy: show evpn vni 10010 on leaf1 lists both under Remote VTEPs for this VNI, and bridge fdb shows a 00:00:00:00:00:00 entry on vxlan10010 for each."
    send:
      - path: [leaf2, spine2, leaf1]
        label: "EVPN Type 3 · VNI 10010"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-3), Route type: 3 (IMET), Originator IP: 10.255.0.12, Next hop: 10.255.0.12, Tunnel: ingress replication, VNI: 10010}
      - path: [leaf3, spine1, leaf1]
        label: "EVPN Type 3 · VNI 10010"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-3), Route type: 3 (IMET), Originator IP: 10.255.0.13, Next hop: 10.255.0.13, Tunnel: ingress replication, VNI: 10010}
    tables: {"leaf1: vlan10 (VNI 10010) flood list": {set: [[10.255.0.12, "00:00:00:00:00:00 dst 10.255.0.12"], [10.255.0.13, "00:00:00:00:00:00 dst 10.255.0.13"]]}}
  - caption: "h1 wants h2's MAC address and broadcasts an ARP request. Its bond picks one link, here the one to leaf1."
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .10.20", color: "#e8590c", pdu: {proto: ARP request, Sender IP: 192.168.10.10, Target IP: 192.168.10.20}}
  - caption: "leaf1's br10 floods the broadcast into vxlan10010, which sends one VXLAN copy to every VTEP in the flood list. leaf3 decapsulates its copy and floods it out of br10 to h2."
    send:
      - path: [leaf1, spine1, leaf3, h2]
        label: "VXLAN 10010 · ARP"
        color: "#e8590c"
        pdu: {proto: VXLAN (UDP), Outer src IP: 10.255.0.11, Outer dst IP: 10.255.0.13, UDP dst port: 4789, VNI: 10010, Inner: ARP who-has 192.168.10.20}
  - caption: "h2 answers with a unicast ARP reply. leaf3 sends it toward h1's MAC address, which it learned from a Route Type 2 (show evpn mac vni 10010 lists it as remote)."
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "ARP reply", color: "#c2255c", pdu: {proto: ARP reply, Sender IP: 192.168.10.20, Target IP: 192.168.10.10}}
  - caption: "Where each step shows: the Route Type 3 routes in spine1's and leaf3's show bgp l2vpn evpn route type multicast (originated, reflected, received), show evpn vni 10010 and bridge fdb on leaf3 (programmed for the VNI), and show evpn mac vni 10010 (remote MACs)."
```

Start your investigation by comparing VNI `10010`'s flood list, MAC table, Route Type 3 routes, and service configuration across `leaf1` and `leaf3`:

```on:leaf3
show evpn vni 10010
show evpn mac vni 10010
show bgp l2vpn evpn route type multicast
```

```vendors
ios-xe:
  cmd: show nve peers
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/vxlan/b_1716_bgp_evpn_vxlan_9300_cg/configuring_evpn_vxlan_layer_2_overlay_network.html
sros:
  cmd: show router bgp routes evpn incl-mcast
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```

```bash on:leaf3
bridge fdb show dev vxlan10010
```

```on:leaf1
show evpn vni 10010
```

**Task 3.** Diagnose why VNI `10010` is isolated between `leaf3` and `leaf1`/`leaf2`, and restore Layer 2 VXLAN reachability between `h1` and `h2`.

### Verify your fix

Run `ping -c 3 -W 1 192.168.10.20` on `h1`, and verify that `show evpn vni 10010` on `leaf3` lists both `10.255.0.11` and `10.255.0.12` under `Remote VTEPs for this VNI`, and that `show evpn mac vni 10010` shows `h1`'s MAC as `remote`. Explain why `leaf3` had an empty flood list for VNI `10010` even though every overlay session was up.

## Part 5 — Ticket 4: inter-subnet routing broken for `h3` (`vlan20`)

### Symptom

Server `h3` (`192.168.20.30/24`, in `vlan20` on `leaf3`) answers pings to its own gateway `192.168.20.1`, but cannot reach `h1` (`192.168.10.10`) in `vlan10`. `h2` (`192.168.10.20`, `vlan10`), on the same leaf as `h3`, cannot reach `h3` either. The other leaves have no route to `192.168.20.0/24`.

```mermaid
flowchart LR
  H3["h3 · .20.30"] -->|"gw .20.1 answers"| L3["leaf3<br/>br20 / tenant-a"]
  L3 -.-x|"L3 VNI 50000"| L1["leaf1<br/>br10"]
```

**Predict.** If `h3` reaches its gateway but nothing beyond it, and `leaf1` has never heard of `192.168.20.0/24`, should you start with `leaf3`'s local gateway and VRF state, or with `spine1`'s EVPN table? Where on `leaf3` does a packet from `h3` to `192.168.10.10` get looked up?

```show
title: Healthy symmetric IRB, from h3's gateway to h1
text: Simulated. A healthy leaf3 routes h3's traffic at its own gateway, then over the L3 VNI 50000.
tables:
  "leaf1: tenant-a routes":
    columns: [prefix, type, via]
    rows:
      - [192.168.10.0/24, C (connected), br10]
  "leaf3: tenant-a routes from other leaves":
    columns: [prefix, type, via]
    rows: []
simulate:
  - caption: "h3 first resolves its default gateway 192.168.20.1. leaf3's br20 answers with the shared gateway MAC address 00:00:5e:00:01:01, the same on every leaf."
    send:
      - {from: h3, to: leaf3, label: "ARP who-has .20.1", color: "#1c7ed6", pdu: {proto: ARP request, Sender IP: 192.168.20.30, Target IP: 192.168.20.1}}
      - {from: leaf3, to: h3, label: "ARP reply · gw MAC", color: "#1c7ed6", at: 0.8, pdu: {proto: ARP reply, Sender IP: 192.168.20.1, Sender MAC: "00:00:5e:00:01:01"}}
    ports: {leaf3:eth4: {text: gw .20.1, tone: ok}}
  - caption: "leaf1 advertises h1's MAC/IP as a Route Type 2; spine1 reflects it, and leaf3 installs it as a /32 B route in tenant-a, pointing at the leaf where h1 sits (here leaf1)."
    send:
      - {path: [leaf1, spine1, leaf3], label: "EVPN Type 2 · h1", color: "#2b8a3e"}
    tables: {"leaf3: tenant-a routes from other leaves": {set: [[192.168.10.10/32, B (EVPN), 10.255.0.11 · br50000]]}}
  - caption: "h3 pings h1. leaf3 routes it and sends it in VXLAN with VNI 50000 to leaf1, which looks it up in tenant-a and delivers it to h1."
    send:
      - path: [h3, leaf3, spine1, leaf1, h1]
        label: "ICMP echo · VNI 50000"
        color: "#e8590c"
        pdu: {proto: VXLAN (UDP), Outer src IP: 10.255.0.13, Outer dst IP: 10.255.0.11, VNI: 50000, Inner src IP: 192.168.20.30, Inner dst IP: 192.168.10.10}
  - caption: "h1's reply comes back the same way: leaf1 routes it in tenant-a and sends it in VXLAN with VNI 50000 to leaf3, which delivers it to h3."
    send:
      - {path: [h1, leaf1, spine1, leaf3, h3], label: "ICMP echo reply", color: "#c2255c"}
  - caption: "The method: compare each table along the path with the same table on a healthy leaf."
```

Start your investigation on `leaf3`, then compare with `leaf1`:

```on:leaf3
show evpn vni
show ip route vrf tenant-a
show ip route 192.168.10.10
```

```vendors
ios-xe:
  cmd: show ip route vrf tenant-a
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/26-x/configuration_guide/vxlan/26x-bgp-evpn-vxlan-9300-cg/configuring_evpn_vxlan_integrated_routing_and_bridging.html
junos:
  cmd: show route table tenant-a.inet.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/evpn/topics/example/evpn-vxlan-irb-within-data-center.html
```

```bash on:leaf3
ip -br link show master tenant-a
```

```on:leaf1
show evpn vni
show ip route vrf tenant-a
```

**Task 4.** Diagnose why `h3` cannot route to `vlan10`, and restore full symmetric IRB connectivity between `h3` (`192.168.20.30`) and `h1` (`192.168.10.10`), and routing between `h2` and `h3`.

### Verify your fix

Run **Ticket 4 test: Ping h3 → h1 (vlan20 → vlan10 L3)** and **Ticket 4 test: Ping h2 → h3 (vlan10 → vlan20 L3)** from **Tests**, and confirm that `192.168.20.0/24` now appears in both `leaf3`'s and `leaf1`'s `tenant-a` route tables. Explain why `leaf1` received no Route Type 5 route for `192.168.20.0/24` before your fix, and where `h3`'s packets to `h1` were going instead.

## Implementation notes

The same questions, asked of FRRouting (FRR) 10.4 and the Linux kernel. The rows follow no ticket order: use them as a menu.

| Diagnostic area | FRR / Linux command | What it tells you |
|---|---|---|
| **Overlay sessions** | `show bgp summary` | Whether every underlay and EVPN session is `Established`, and `PfxRcd` / `PfxSnt` per address family |
| **IRB and L3 VRF** | `ip -br link show master tenant-a` and `show ip route vrf tenant-a` | Which interfaces belong to the VRF, and its local and EVPN Type 5 routes |
| **EVPN routes on a route reflector** | `show bgp l2vpn evpn route type <ead\|macip\|multicast\|es\|prefix>` | Which leaves originated each route type, and the route targets each route carries |
| **Underlay ECMP** | `show bgp ipv4 unicast <ip/32>` and `show ip route <ip/32>` | How many valid paths BGP holds, how many it uses, and which uplinks zebra installed |
| **Remote MAC learning** | `show evpn mac vni <VNI>` | `local` MACs on a port or bond, and `remote` MACs on a VTEP or an ESI |
| **L2 VXLAN flood list** | `show evpn vni <VNI>` and `bridge fdb show dev vxlan<VNI>` | Whether Route Type 3 routes from the other leaves were imported for this VNI |
| **Multihoming / DF** | `show evpn es detail` | Each segment's ESI, DF status and preference, and the peer VTEPs that share it |

Changes to FRR go through `configure terminal` in `vtysh`. Changes to bridges, bonds and VRF membership go through `ip` in the Linux shell, exactly as in the series.

## Summary

- An EVPN-VXLAN fabric works in four layers: the underlay, the overlay control plane, Layer 2 services, and Layer 3 services. Each one rests on the layers beneath it.
- Troubleshoot from the bottom up. A symptom in an upper layer is often a side effect of something lower down.
- Each layer solves a problem the one below it can't. Knowing the problem tells you what the layer should be doing.
- Compare a healthy leaf with the affected one in three views: the control plane, the service definitions, and the data plane.
- A healthy answer from one table proves that table only. Find the exact point where the expected state stops.
- Overlay state on a remote leaf is the end of a chain of steps that starts on another leaf. Checking the same step on both leaves shows whether the break is before or after it.
- Each diagnostic command answers one question. Know its healthy output first, then compare.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The bottom layer: the routed network that makes every leaf's loopback reachable | The four-layer EVPN-VXLAN dependency stack |
| Overlay | The tenant networks, which leaves carry by wrapping each frame in an outer packet | Why the fabric has these layers |
| VTEP | A leaf's end of a VXLAN tunnel; its address is the leaf's loopback | The four-layer EVPN-VXLAN dependency stack |
| Route reflector | A spine that passes EVPN routes between leaves without changing their next hops | The four-layer EVPN-VXLAN dependency stack |
| Designated Forwarder (DF) | For a given VLAN, the only leaf of a pair that sends broadcast and multicast traffic on to the server | Why the fabric has these layers |
| Symmetric IRB | Routing between subnets in which the sending leaf and the receiving leaf each do a routing lookup | Why the fabric has these layers |
| Control plane | The view that shows which routes were originated, reflected and received | Comparing a working leaf against a failing leaf |
| Data plane | The view that shows what actually landed in the forwarding tables | Comparing a working leaf against a failing leaf |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-troubleshooting-frr
```

## Further consideration

1. **Silent versus loud EVPN failures.** None of the four faults in this lab tore down a BGP session: every underlay and overlay session stayed up the whole time. Which counters or automated checks would catch silent control-plane mismatches before customers report them? Think of established sessions per leaf, flood-list size per VNI, received EVPN routes per peer, VRF membership, MAC count per VNI, ECMP path count, Route Type 5 count per VRF, or ES peer count.
2. **Preventing configuration drift across leaves.** On a 100-leaf fabric with hundreds of tenant services, manual per-leaf edits drift apart. How does configuration as code (`auto-config-as-code-frr`) keep every leaf consistent before a change reaches production? Which of this lab's tickets would a configuration rendered from a template have prevented?
3. **Control-plane versus data-plane verification.** A BGP route on a spine route reflector does not guarantee forwarding on a leaf. What sequence of checks proves a route moved all the way from the BGP table into the kernel's VRF table or bridge forwarding database?

## Reference

- [RFC 7938 §5](https://www.rfc-editor.org/rfc/rfc7938.html#section-5): underlay eBGP design and ECMP in Clos fabrics (Concepts, Part 2)
- [RFC 7432 §7–§8](https://www.rfc-editor.org/rfc/rfc7432.html#section-7): BGP EVPN route types, MAC-VRFs and all-active multihoming (Concepts, Parts 3 and 4)
- [RFC 8365 §5 & §8](https://www.rfc-editor.org/rfc/rfc8365.html#section-5): VXLAN EVPN encapsulation, ingress replication and multihoming (Parts 3 and 4)
- [RFC 9135 §3–§5](https://www.rfc-editor.org/rfc/rfc9135.html#section-3): EVPN distributed anycast gateways and symmetric IRB (Concepts, Part 5)
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): EVPN Route Type 5 IP Prefix advertisements (Concepts, Part 5)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): BGP-4: a route whose next hop does not resolve is not used (Concepts fold)
- [RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456.html#section-10): BGP route reflection: a reflector does not change the next hop (Concepts fold)
- [RFC 7364 §4.1](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.1): overlays: map, encapsulate, and a core that ignores the payload (Concepts)
- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1) and [§6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1): why eBGP, and ECMP as the way a Clos fabric shares load (Concepts)
- [RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4): Virtual Extensible LAN (VXLAN) with data-plane learning (Concepts)
- [RFC 8365 §4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4): what EVPN brings to a VXLAN overlay (Concepts)
- [RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3): the requirement for multihoming without a dedicated link between the leaves (Concepts)
- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5): what the Designated Forwarder does (Concepts)
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4): symmetric and asymmetric IRB compared (Concepts)
- [FRRouting (FRR) 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): VNIs, the L3 VNI and its SVI, and the show evpn vni and show evpn mac vni commands (Concepts, Implementation notes)
- [FRRouting (FRR) 10.4 user guide: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): the show bgp l2vpn evpn route command and its route-type filter (Implementation notes)
- [FRR 10.4 source, zebra_evpn_mh.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c) and [bgp_evpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c): the show evpn es command, and Type 2 routes imported into a VRF (Concepts, Implementation notes)
- [Linux kernel documentation: VRF](https://docs.kernel.org/networking/vrf.html): VRF devices and enslaved interfaces (Concepts, Part 5)
