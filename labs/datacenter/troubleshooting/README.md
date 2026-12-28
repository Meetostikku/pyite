# Data center fabric troubleshooting

## Before you start

Finish the five data center series first:

- `dc-leaf-spine-underlay-ebgp-underlay` through `dc-leaf-spine-underlay-fast-failover`: the leaf-spine underlay, the routed network between the leaves
- `dc-evpn-vxlan-l2-evpn-overlay` through `dc-evpn-vxlan-l2-route-type-2-forwarding`: the Layer 2 overlay, which stretches a server network across leaves
- `dc-evpn-irb-anycast-gateways` through `dc-evpn-irb-route-type-5-forwarding`: routing between subnets inside one tenant
- `dc-evpn-multihoming-mc-lag-no-peer-link` through `dc-evpn-multihoming-aliasing-mass-withdraw`: multihoming, one server connected to two leaves
- `dc-border-leaf-vrf-lite-handoff` through `dc-border-leaf-default-route-injection`: the border leaf, where the fabric meets outside networks

## Scenario

An Ethernet Virtual Private Network (EVPN) and Virtual Extensible LAN (VXLAN) leaf-spine fabric has just finished a maintenance window. Four incident tickets have landed in your queue. The fabric has two spines, three leaves and three servers:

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
| `leaf1` | Multihomed leaf 1 | `65101` | `10.255.0.11/32` | `vlan10` (L2 VNI (VXLAN Network Identifier) `10010`), `irb0.10` (`192.168.10.1/24`), `tenant-a` (L3 VNI `50000`) |
| `leaf2` | Multihomed leaf 2 | `65102` | `10.255.0.12/32` | `vlan10` (L2 VNI `10010`), `irb0.10` (`192.168.10.1/24`), `tenant-a` (L3 VNI `50000`) |
| `leaf3` | Compute leaf 3 | `65103` | `10.255.0.13/32` | `vlan10` (L2 VNI `10010`), `vlan20` (L2 VNI `10020`), `irb0.10` (`192.168.10.1/24`), `irb0.20` (`192.168.20.1/24`), `tenant-a` (L3 VNI `50000`) |
| `h1` | Dual-homed server | — | — | `bond0` `192.168.10.10/24` (gateway `192.168.10.1`) |
| `h2` | Server (`vlan10`) | — | — | `eth1` `192.168.10.20/24` (gateway `192.168.10.1`) |
| `h3` | Server (`vlan20`) | — | — | `eth1` `192.168.20.30/24` (gateway `192.168.20.1`) |

## Concepts for this lab

This lab touches every layer of an EVPN-VXLAN data center fabric. Each layer has its own reading lesson: `dc-reading-clos-underlay`, `dc-reading-vxlan-evpn-l2`, `dc-reading-evpn-irb-border` and `dc-reading-evpn-multihoming`. This section gives you the diagnostic model: what each layer does, what healthy looks like, and where to look.

### The four-layer EVPN-VXLAN dependency stack

Every overlay service rests on the layers beneath it, so troubleshoot from the bottom up. Fixing a symptom at layer 4 before checking layers 1 to 3 wastes time. An upper-layer failure is often just a side effect of a broken foundation.

**Layer 1: underlay routing and Equal-Cost Multi-Path (ECMP).** The underlay's only job is to make every leaf's loopback reachable. Every leaf peers with both spines over `/31` External Border Gateway Protocol (eBGP) links, in the `ipv4-unicast` address family, and they exchange the `/32` Internet Protocol (IP) addresses of the VTEP loopbacks. A healthy leaf receives two valid paths for every remote loopback, one per spine, in its Border Gateway Protocol (BGP) Routing Information Base (RIB). It then installs *both* uplinks (`ethernet-1/1.0`, `ethernet-1/2.0`) in the Forwarding Information Base (FIB) of its `default` network instance, so flows spread across both spines.

**Layer 2: the overlay EVPN control plane.** Each leaf runs an Internal BGP (iBGP) session from its `system0` loopback to `spine1` (`10.255.0.1`) and `spine2` (`10.255.0.2`) in overlay AS `65500`. EVPN routes travel in Address Family Identifier (AFI) 25 / Subsequent Address Family Identifier (SAFI) 70 (Request for Comments (RFC) 7432 §7). The spines reflect routes without changing their next hops. So every leaf sees each remote VTEP loopback directly as the overlay next hop.

**Layer 3: MAC-VRFs and EVPN multihoming.** A stretched Virtual LAN (VLAN) lives in a Media Access Control Virtual Routing and Forwarding instance (MAC-VRF, a `mac-vrf` network instance). It binds the local access ports, or Link Aggregation Groups (LAGs), and a `bridged` VXLAN interface.

- Leaves find their flood-list peers through **Route Type 3 (Inclusive Multicast Ethernet Tag (IMET))**.
- They exchange host MAC addresses through **Route Type 2 (MAC/IP)**.
- Two leaves sharing a server's bond coordinate through an **Ethernet Segment**. **Route Type 4 (Ethernet Segment)** lets them find each other and elect a Designated Forwarder (DF).
- **Route Type 1 (Ethernet Auto-Discovery (A-D))** gives remote leaves aliasing and mass withdraw (RFC 7432 §8).

**Layer 4: the IP-VRF and symmetric Integrated Routing and Bridging (IRB).** A distributed anycast gateway (`irb0.x`) links a `mac-vrf` to the tenant's IP-VRF, an `ip-vrf` network instance (RFC 9135 §3 to §5). So every host routes at its own leaf. Leaves exchange tenant subnets as **Route Type 5 (IP Prefix)** over the shared L3 VNI `50000` (RFC 9136 §4.4). Each route also carries the leaf's Router's MAC (RMAC). The egress leaf does a second IP lookup in the tenant VRF. On SR Linux the packet is classified for that lookup in the tenant VRF, and the inner Ethernet header is ignored ([Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).

`vlan10` has its gateway `irb0.10` on all three leaves, so every leaf holds `192.168.10.0/24` as a local subnet. How does traffic still go straight to the leaf where a `vlan10` server sits? Each leaf turns the servers it has learned by Address Resolution Protocol (ARP) into `/32` host routes (`arp host-route populate dynamic` on `irb0.10`). It advertises them as Route Type 5 too. For example, `leaf3`'s `tenant-a` table shows `192.168.10.10/32` as a `bgp-evpn` route from `leaf1` or `leaf2`: whichever learned `h1`'s ARP entry, which varies per run.

### Why the fabric has these layers

Each layer exists because of a problem the one below it can't solve. Knowing the problem helps you judge what a layer should be doing. The history behind each one is in the reading lessons.

**Why an overlay on top of an underlay?** Tenants want their own networks, stretched across racks. The spines should not have to know about any of them. So a leaf wraps each frame in an outer packet, and the network between the leaves forwards on the outer address without caring what is inside ([RFC 7364 §4.1](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.1)). The price is that one fault can live in either of two networks, each with its own tables. Working out which is the first job in any ticket.

**Why eBGP and ECMP underneath?** A Clos fabric gives each leaf several equal paths to every other, and sending over all of them is its basic way to share load ([RFC 7938 §6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1)). RFC 7938 proposes eBGP for this job, partly because the protocol's inner workings are simpler than those of link-state protocols ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)).

**Why a control plane on top?** The first VXLAN design learned where hosts live from the source addresses of frames, with unknown destinations flooded ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). EVPN puts that knowledge in BGP routes instead, so learning needs no flooding, and route reflectors save every leaf from peering with every other ([RFC 8365 §4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4)). It also helps you: what a leaf believes is written down as a route you can look up.

**Why multihoming in EVPN?** A server bonded to two leaves survives the loss of either. The requirements for EVPN asked for this without a dedicated link between the two leaves ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)). So the pair has to agree through BGP on who does what. One example is the Designated Forwarder. For a given VLAN, it is the only leaf of the pair that sends broadcast and multicast traffic on to the server ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)).

**Why route on both leaves?** In symmetric IRB the sending leaf and the receiving leaf each do a routing lookup. In return, a leaf needs ARP entries only for its own hosts, not for every host of the tenant ([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).

### Comparing a working leaf against a failing leaf

In a symmetric Clos fabric, leaves serving the same tenant should show mirror-image state. When a ticket affects one leaf or one service, don't guess at configuration lines. Compare three views side by side, on a healthy leaf and on the affected one:

1. **Control plane.** The BGP EVPN route tables (`route-type 1`, `2`, `3`, `4` or `5`) on a spine and on the affected leaf. Was the route originated, reflected and received?
2. **Service definitions and bindings.** `info network-instance …` and `show system network-instance …`, compared between leaves that should match. Look at BGP neighbor settings, tunnel definitions, LAG and LACP settings, segment definitions and the virtual switch (`mac-vrf`) settings.
3. **Data plane.** `route-table`, `multicast-destinations`, `mac-table` and `show interface`. Did control-plane state actually land in the forwarding tables?

A route in the spine's BGP table does not prove forwarding on a leaf. An `established` session does not prove ECMP or imported tenant routes. Find the exact boundary where state stops: between RIB and FIB, between spine and leaf VRF, or between local port and gateway. That boundary points at the root cause.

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

### Reading the diagnostic `show` output

| Command | Key fields to check |
|---|---|
| `show network-instance default protocols bgp neighbor` | `Session State` (`established`), `Received` / `Sent` routes per AFI-SAFI |
| `show network-instance default route-table ipv4-unicast prefix <ip/32>` | `Active` (`True`) and number of `Next-hop Interface` rows (2 for active ECMP across both spines) |
| `show system network-instance ethernet-segments detail` | `Oper Multi-homing`, `Oper DF Election`, and `Candidates` (should list all peer VTEPs sharing the segment, with one `(DF)`) |
| `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` | Remote `VTEP Address` list, `Egress VNI`, and `NextHop Oper-State` (`up`) |
| `show network-instance <mac-vrf> bridge-table mac-table all` | `learnt` local MACs vs `evpn` remote MACs and their `vtep:` / `esi:` destinations |
| `show interface irb0.<id>` | `Admin State`, `Oper State`, anycast MAC, and attached network-instances |
| `show network-instance tenant-a route-table ipv4-unicast summary` | `local` connected subnets (`irb0.x`) and `bgp-evpn` remote subnets (`indirect/vxlan`) |

## Part 1 — Divide by layer before touching config

### Why layered isolation beats guessing

An EVPN-VXLAN fabric stacks four layers: underlay routing, overlay BGP, Layer 2 switching and multihoming, and Layer 3 IRB. A fault low in the stack shows up as symptoms higher up. So verify from layer 1 upward, and compare state across leaves before you change any configuration.

```mermaid
flowchart TD
  L1["1. Underlay eBGP & ECMP<br/>default route-table + BGP"] --> L2["2. Overlay iBGP EVPN<br/>EVPN sessions & RT-1/2/3/4/5"]
  L2 --> L3["3. L2 MAC-VRF & Multihoming<br/>flood list, MAC table, ES/DF"]
  L3 --> L4["4. L3 IP-VRF & IRB<br/>irb0 state, tenant-a routes"]
```

**Predict.** If a leaf loses underlay reachability to a remote VTEP loopback, which of the four layers above break at the same time, and why does checking Layer 1 first save you from chasing overlay symptoms?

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
  - caption: "Both spines pass it on to leaf1. Healthy: leaf1's default route table holds 10.255.0.13/32 through both uplinks, ethernet-1/1.0 and ethernet-1/2.0."
    send:
      - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.13/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.13/32, AS_PATH: "65000 65103", NEXT_HOP: 10.0.1.1}}
      - {from: spine2, to: leaf1, label: "UPDATE 10.255.0.13/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.13/32, AS_PATH: "65000 65103", NEXT_HOP: 10.0.2.1}}
    tables: {"Bottom-up checklist": {set: [["1 underlay", "default route-table", "2 next hops per VTEP"]]}}
  - caption: "Layer 2, the overlay. Over those loopbacks every leaf runs an internal BGP (iBGP) EVPN session from system0 to each spine in AS 65500. Healthy: every session established, EVPN routes received."
    send:
      - {from: leaf1, to: spine1, label: "EVPN session · AS 65500", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "EVPN session · AS 65500", color: "#1c7ed6"}
    tables: {"Bottom-up checklist": {set: [["2 overlay", "bgp neighbor", "established, routes rcvd"]]}}
  - caption: "Layer 3, the MAC-VRF. leaf3 announces vlan10 with a Route Type 3 (IMET); spine1 reflects it to leaf1 with the next hop unchanged. Healthy: leaf1's flood list for vlan10 (VNI 10010) holds the remote VTEPs."
    send:
      - path: [leaf3, spine1, leaf1]
        label: "EVPN Type 3 · vlan10"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-3), Route type: 3 (IMET), Originator IP: 10.255.0.13, Next hop: 10.255.0.13, VNI: 10010}
    tables: {"Bottom-up checklist": {set: [["3 MAC-VRF", "multicast-destinations", "remote VTEPs, up"]]}}
  - caption: "Layer 4, the IP-VRF. leaf1 advertises its tenant-a routes as Route Type 5 (IP Prefix) over the L3 VNI 50000, and leaf3 receives them. Healthy: each leaf's tenant-a table shows its local irb0 subnets and bgp-evpn routes from the others."
    send:
      - path: [leaf1, spine2, leaf3]
        label: "EVPN Type 5 · tenant-a"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-5), Route type: 5 (IP Prefix), Prefix: 192.168.10.0/24, Next hop: 10.255.0.11, VNI: 50000}
    tables: {"Bottom-up checklist": {set: [["4 IP-VRF", "tenant-a route-table", "local + bgp-evpn"]]}}
```

What healthy looks like at each layer, read from all three leaves in a run of this lab with the fabric working end to end:

```show
title: The four layers, healthy, on every leaf
text: The same five show commands run on leaf1, leaf2 and leaf3 of a healthy fabric, one layer per row, bottom up.
simplifies: Each cell is cut to the one fact that proves the layer; the full outputs are longer. leaf3 has no Ethernet Segment, only h3.
scene:
  type: lanes
  from: "dc-troubleshooting, healthy fabric, route-table, bgp neighbor, flood list, tenant-a on each leaf"
  lanes: [{underlay: 1 underlay}, {overlay: 2 overlay}, {macvrf: 3 MAC-VRF}, {ipvrf: 4 IP-VRF}]
  slots: [leaf1, leaf2, leaf3]
simulate:
  - caption: "Layer 1. Every leaf's default route table holds 9 routes, and 2 of them use ECMP: the other two leaves' loopbacks, each over both uplinks. Both underlay eBGP sessions are established."
    mark: {underlay.leaf1: {text: ".12 + .13 on 2 uplinks", tone: ok}, underlay.leaf2: {text: ".11 + .13 on 2 uplinks", tone: ok}, underlay.leaf3: {text: ".11 + .12 on 2 uplinks", tone: ok}}
  - caption: "Layer 2. Both iBGP EVPN sessions to the spines are established on every leaf, and each receives 12 EVPN routes from each spine. The route counts match from leaf to leaf."
    mark: {overlay.leaf1: {text: "2/2 up, 12 rcvd each", tone: ok}, overlay.leaf2: {text: "2/2 up, 12 rcvd each", tone: ok}, overlay.leaf3: {text: "2/2 up, 12 rcvd each", tone: ok}}
  - caption: "Layer 3. Each leaf's vlan10 flood list (VNI 10010) holds the other two VTEPs, both up. On es-h1, leaf1 and leaf2 print the same line: 10.255.0.11 (DF), 10.255.0.12."
    mark: {macvrf.leaf1: {text: "flood .12 .13, ES DF", tone: ok}, macvrf.leaf2: {text: "flood .11 .13, ES non-DF", tone: ok}, macvrf.leaf3: {text: "flood .11 .12", tone: ok}}
  - caption: "Layer 4. leaf3 holds vlan20's subnet 192.168.20.0/24 locally on irb0.20, and leaf1 and leaf2 learn it as bgp-evpn via 10.255.0.13. All three hold 192.168.10.0/24 locally on irb0.10."
    mark: {ipvrf.leaf1: {text: ".20/24 via .13 evpn", tone: ok}, ipvrf.leaf2: {text: ".20/24 via .13 evpn", tone: ok}, ipvrf.leaf3: {text: ".10 + .20 /24 local", tone: ok}}
```

## Part 2 — Ticket 1: underlay load imbalance on `leaf3`

### Symptom

Fabric telemetry reports that `leaf3` sends 100% of its VXLAN traffic toward `spine1`, leaving `leaf3–spine2` idle even though both underlay eBGP sessions are `established`. Compare `leaf3`'s underlay BGP table, route table, and BGP configuration for `10.255.0.11/32` against `leaf1`'s view of `10.255.0.13/32`.

```mermaid
flowchart TD
  S1["spine1 · AS 65000"]
  S2["spine2 · AS 65000"]
  L3["leaf3 · AS 65103"]
  L3 -->|"all traffic"| S1
  L3 -.->|"idle"| S2
```

**Predict.** When both spine eBGP sessions are `established`, what is the difference between seeing one valid path in the BGP RIB versus seeing two valid paths in the BGP RIB while only one appears in the FIB?

```show
title: Healthy underlay ECMP, counted at each stage
text: "Simulated: what a healthy leaf3 shows for leaf1's loopback. Live: BGP KEEPALIVEs on leaf3–spine2, proof that the sessions on that link are up."
live: {link: "leaf3:e1-2", filter: "tcp port 179", match: KEEPALIVE, label: KEEPALIVE, color: "#1c7ed6"}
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
  - caption: "Each spine adds AS 65000 and sends the route on to leaf3. Stage one, the BGP table: leaf3 receives two valid paths, one from each spine."
    send:
      - {from: spine1, to: leaf3, label: "UPDATE 10.255.0.11/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.11/32, AS_PATH: "65000 65101", NEXT_HOP: 10.0.5.1}}
      - {from: spine2, to: leaf3, label: "UPDATE 10.255.0.11/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.11/32, AS_PATH: "65000 65101", NEXT_HOP: 10.0.6.1}}
    tables: {"leaf3: BGP paths to 10.255.0.11/32": {set: [[10.0.5.1, "65000 65101"], [10.0.6.1, "65000 65101"]]}}
  - caption: "Stage two, the route table (FIB). A healthy leaf3 installs both, one next hop per uplink, so the route shows two next-hop rows."
    tables: {"leaf3: route table 10.255.0.11/32": {set: [[10.0.5.1, ethernet-1/1.0], [10.0.6.1, ethernet-1/2.0]]}}
    ports: {leaf3:e1-1: {text: in FIB, tone: ok}, leaf3:e1-2: {text: in FIB, tone: ok}}
  - caption: "Stage three, the traffic. leaf3 hashes each VXLAN flow onto one of the two next hops, so both uplinks carry traffic toward leaf1."
    send:
      - {path: [leaf3, spine1, leaf1], label: "VXLAN flow A", color: "#e8590c", pdu: {proto: VXLAN (UDP), Outer src IP: 10.255.0.13, Outer dst IP: 10.255.0.11, UDP dst port: 4789}}
      - {path: [leaf3, spine2, leaf1], label: "VXLAN flow B", color: "#e8590c", at: 0.4}
  - caption: "The method: count the paths at each stage (sessions, BGP table, route table) on leaf3 and on a healthy leaf. The first stage where the counts differ is where to look next."
    ports: {leaf3:e1-1: null, leaf3:e1-2: null}
```

Start your investigation on `leaf3`:

```on:leaf3
show network-instance default protocols bgp neighbor
show network-instance default protocols bgp routes ipv4 prefix 10.255.0.11/32
show network-instance default route-table ipv4-unicast prefix 10.255.0.11/32
```

**Task 1.** Diagnose why `leaf3` uses only one spine in the underlay and restore active-active two-path ECMP on `leaf3` toward `leaf1` (`10.255.0.11/32`) and `leaf2` (`10.255.0.12/32`).

### Verify your fix

Confirm `show network-instance default route-table ipv4-unicast prefix 10.255.0.11/32` on `leaf3` lists both `ethernet-1/1.0` and `ethernet-1/2.0`. Explain to yourself *why* the BGP table held two valid paths while the FIB used only one.

## Part 3 — Ticket 2: multihoming split between `leaf1` and `leaf2`

### Symptom

Server `h1`'s LACP `bond0` shows both `eth1` and `eth2` up. Yet `leaf1` and `leaf2` do not appear as peers in each other's DF candidate list for `es-h1`, and `spine1`'s EVPN Route Type 4 table does not show both leaves sharing a single segment.

```mermaid
flowchart TD
  L1["leaf1 · es-h1<br/>sees only self"] --- H1["h1 · bond0"]
  L2["leaf2 · es-h1<br/>sees only self"] --- H1
```

**Predict.** If `h1`'s LACP `bond0` has both links active, which EVPN control-plane table on `spine1` proves whether `leaf1` and `leaf2` are advertising the same segment?

```show
title: A healthy all-active Ethernet Segment, and where each fact shows
text: Simulated. How leaf1 and leaf2 come to share h1's segment and elect one Designated Forwarder (DF); values from this lab's configs.
tables:
  "leaf1: es-h1 candidates":
    columns: [VTEP, role]
    rows: [[10.255.0.11, self]]
  "leaf2: es-h1 candidates":
    columns: [VTEP, role]
    rows: [[10.255.0.12, self]]
simulate:
  - caption: "h1's bond0 runs LACP on both links. Both leaves answer with system ID 00:00:00:00:01:01 and key 1, so h1 sees one partner and bundles eth1 and eth2. LACP runs between h1 and each leaf: it tells the leaves nothing about each other."
    send:
      - {from: h1, to: leaf1, label: "LACPDU · actor h1", color: "#1c7ed6"}
      - {from: h1, to: leaf2, label: "LACPDU · actor h1", color: "#1c7ed6"}
      - {from: leaf1, to: h1, label: "sys 00:00:00:00:01:01 · key 1", color: "#1c7ed6", at: 0.8}
      - {from: leaf2, to: h1, label: "sys 00:00:00:00:01:01 · key 1", color: "#1c7ed6", at: 0.8}
    ports: {h1:eth1: {text: bundled, tone: ok}, h1:eth2: {text: bundled, tone: ok}}
  - caption: "The leaves find each other in EVPN instead. Each originates a Route Type 4 (Ethernet Segment) for es-h1 toward the route reflectors."
    send:
      - {from: leaf1, to: spine1, label: "EVPN Type 4 · es-h1", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN RT-4), Route type: 4 (Ethernet Segment), Originator IP: 10.255.0.11, Next hop: 10.255.0.11}}
      - {from: leaf2, to: spine1, label: "EVPN Type 4 · es-h1", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN RT-4), Route type: 4 (Ethernet Segment), Originator IP: 10.255.0.12, Next hop: 10.255.0.12}}
  - caption: "spine1 reflects each leaf's Route Type 4 to the other leaf, next hop unchanged."
    send:
      - {from: spine1, to: leaf2, label: "Type 4 from leaf1", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "Type 4 from leaf2", color: "#1c7ed6"}
  - caption: "Each leaf accepts the other as a candidate on es-h1 and both run the same election. With the preference algorithm the higher value wins: leaf1 (200) over leaf2 (100), so leaf1 is DF."
    tables:
      "leaf1: es-h1 candidates": {set: [[10.255.0.11, DF], [10.255.0.12, candidate]]}
      "leaf2: es-h1 candidates": {set: [[10.255.0.11, DF], [10.255.0.12, candidate]]}
    ports: {leaf1:e1-3: {text: DF, tone: ok}, leaf2:e1-3: {text: non-DF, tone: muted}}
  - caption: "What healthy looks like at each check: h1's bond with both links up, ethernet-segments detail on each leaf listing both VTEPs with one (DF), and spine1 holding a Route Type 4 from each leaf for one segment."
```

Start your investigation on `leaf1`, `leaf2`, and `spine1`:

```on:leaf1
show system network-instance ethernet-segments detail
```

```on:leaf2
show system network-instance ethernet-segments detail
```

```on:spine1
show network-instance default protocols bgp routes evpn route-type 4 summary
```

**Task 2.** Diagnose why `leaf1` and `leaf2` are not peering on the same EVPN Ethernet Segment for `h1` and restore all-active multihoming with a single elected DF.

### Verify your fix

Confirm `show system network-instance ethernet-segments detail` on `leaf1` lists both `10.255.0.11 (DF)` and `10.255.0.12` as candidates for `vlan10`, and explain how Route Type 4 scopes segment peering to the right leaves.

## Part 4 — Ticket 3: stretched `vlan10` unreachable between `h1` and `h2`

### Symptom

`h1` (`192.168.10.10`) and `h2` (`192.168.10.20`) belong to the same Layer 2 broadcast domain (`vlan10`, VNI `10010`), yet **Ticket 3 test: Ping h1 → h2 (vlan10 L2)** fails with 100% packet loss.

```mermaid
flowchart LR
  H1["h1 · .10.10"] --- L12["leaf1 / leaf2<br/>vlan10"]
  L12 -.-x|"no L2 reachability"| L3["leaf3<br/>vlan10"]
  L3 --- H2["h2 · .10.20"]
```

**Predict.** Before the first ARP broadcast from `h1` can reach `h2`, what must appear in `leaf3`'s VXLAN `multicast-destinations` table for `vlan10`?

```show
title: How a healthy vlan10 floods an ARP from h1 to h2
text: Simulated. What a healthy vlan10 looks like before and during the first broadcast that crosses the fabric, seen from leaf1.
tables:
  "leaf1: vlan10 (VNI 10010) flood list":
    columns: [VTEP, egress VNI, state]
    rows: []
simulate:
  - caption: "leaf2 and leaf3 each announce vlan10 with a Route Type 3 (IMET), and the spines reflect them to leaf1. Healthy: leaf1's flood list for vlan10 holds both remote VTEPs."
    send:
      - path: [leaf2, spine2, leaf1]
        label: "EVPN Type 3 · vlan10"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-3), Route type: 3 (IMET), Originator IP: 10.255.0.12, Next hop: 10.255.0.12, Tunnel: ingress replication, VNI: 10010}
      - path: [leaf3, spine1, leaf1]
        label: "EVPN Type 3 · vlan10"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-3), Route type: 3 (IMET), Originator IP: 10.255.0.13, Next hop: 10.255.0.13, Tunnel: ingress replication, VNI: 10010}
    tables: {"leaf1: vlan10 (VNI 10010) flood list": {set: [[10.255.0.12, "10010", up], [10.255.0.13, "10010", up]]}}
  - caption: "h1 wants h2's MAC address and broadcasts an ARP request. Its bond picks one link, here the one to leaf1."
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .10.20", color: "#e8590c", pdu: {proto: ARP request, Sender IP: 192.168.10.10, Target IP: 192.168.10.20}}
  - caption: "leaf1 replicates the broadcast, one VXLAN copy to every VTEP in its vlan10 flood list. leaf3 decapsulates its copy and floods it to h2."
    send:
      - path: [leaf1, spine1, leaf3, h2]
        label: "VXLAN 10010 · ARP"
        color: "#e8590c"
        pdu: {proto: VXLAN (UDP), Outer src IP: 10.255.0.11, Outer dst IP: 10.255.0.13, UDP dst port: 4789, VNI: 10010, Inner: ARP who-has 192.168.10.20}
  - caption: "h2 answers with a unicast ARP reply. leaf3 sends it toward h1's MAC address, which it learned from a Route Type 2."
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "ARP reply", color: "#c2255c", pdu: {proto: ARP reply, Sender IP: 192.168.10.20, Target IP: 192.168.10.10}}
  - caption: "Where each step shows: the Route Type 3 routes in spine1's and leaf3's EVPN tables (originated, reflected, received), leaf3's multicast-destinations (programmed for vlan10), and the vlan10 mac-table (evpn MACs from the other leaves)."
```

Start your investigation by comparing `vlan10`'s VXLAN flood list, MAC table, EVPN Route Type 3 table, and service configuration across `leaf1` and `leaf3`:

```on:leaf3
show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
show network-instance vlan10 bridge-table mac-table all
info network-instance vlan10
```

**Task 3.** Diagnose why `vlan10` is isolated between `leaf3` and `leaf1`/`leaf2`, and restore Layer 2 VXLAN reachability between `h1` and `h2`.

### Verify your fix

Run `ping -c 3 -W 1 192.168.10.20` on `h1` and verify `leaf3`'s `multicast-destinations` now includes both `10.255.0.11` and `10.255.0.12`. Explain why `leaf3` had an empty flood list for `vlan10` before your fix.

## Part 5 — Ticket 4: inter-subnet routing broken for `h3` (`vlan20`)

### Symptom

Server `h3` (`192.168.20.30/24`, in `vlan20` on `leaf3`) cannot ping its own default gateway `192.168.20.1` or reach `h1` (`192.168.10.10`) in `vlan10`. `h2` (`192.168.10.20`, `vlan10`), on the same leaf as `h3`, cannot reach `h3` either.

```mermaid
flowchart LR
  H3["h3 · .20.30"] -.-x|"gw .20.1 unreachable"| L3["leaf3<br/>vlan20 / irb0.20 / tenant-a"]
  L3 -.->|"L3 VNI 50000"| L1["leaf1<br/>vlan10"]
```

**Predict.** If `h3` cannot even ping its directly attached anycast gateway `192.168.20.1` on `leaf3`, should you inspect `leaf3`'s local IRB and VRF state first, or `spine1`'s EVPN table first?

```show
title: Healthy symmetric IRB, from h3's gateway to h1
text: Simulated. A healthy leaf3 routes h3's traffic at its own gateway, then over the L3 VNI 50000.
tables:
  "leaf1: tenant-a routes":
    columns: [prefix, type, next hop]
    rows:
      - [192.168.10.0/24, local, irb0.10]
  "leaf3: tenant-a routes from other leaves":
    columns: [prefix, type, next hop]
    rows: []
simulate:
  - caption: "h3 first resolves its default gateway 192.168.20.1. leaf3's anycast gateway answers with the anycast gateway MAC address, the same on every leaf."
    send:
      - {from: h3, to: leaf3, label: "ARP who-has .20.1", color: "#1c7ed6", pdu: {proto: ARP request, Sender IP: 192.168.20.30, Target IP: 192.168.20.1}}
      - {from: leaf3, to: h3, label: "ARP reply · gw MAC", color: "#1c7ed6", at: 0.8}
    ports: {leaf3:e1-4: {text: gw .20.1, tone: ok}}
  - caption: "leaf1 advertises h1's /32 host route, made from its ARP entry for h1, as a Route Type 5 over L3 VNI 50000 (the leaf that learned h1's ARP entry varies per run, leaf1 or leaf2; here leaf1). spine1 reflects it, and leaf3 installs it as a bgp-evpn route."
    send:
      - path: [leaf1, spine1, leaf3]
        label: "EVPN Type 5 · .10.10/32"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (EVPN RT-5), Route type: 5 (IP Prefix), Prefix: 192.168.10.10/32, Next hop: 10.255.0.11, VNI: 50000}
    tables: {"leaf3: tenant-a routes from other leaves": {set: [[192.168.10.10/32, bgp-evpn, 10.255.0.11]]}}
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

Start your investigation on `leaf3` by checking `irb0.20`, `vlan20`, and `ip-vrf tenant-a`:

```on:leaf3
show interface irb0.20
show network-instance tenant-a route-table ipv4-unicast summary
info network-instance tenant-a
```

**Task 4.** Diagnose why `h3` cannot reach its gateway or route to `vlan10`, and restore full symmetric IRB connectivity between `h3` (`192.168.20.30`) and `h1` (`192.168.10.10`), and routing between `h2` and `h3`.

### Verify your fix

Run **Ticket 4 test: Ping h3 → h1 (vlan20 → vlan10 L3)** and **Ticket 4 test: Ping h2 → h3 (vlan10 → vlan20 L3)** from **Tests**, and confirm `192.168.20.0/24` now appears in both `leaf3`'s and `leaf1`'s `tenant-a` route tables. Explain why `leaf1` learned zero Route Type 5 updates for `192.168.20.0/24` before your fix.

## Implementation notes

The same questions, asked of SR Linux 25.10. The rows follow no ticket order: use them as a menu.

| Diagnostic area | SR Linux 25.10 command | What it tells you |
|---|---|---|
| **Overlay sessions** | `show network-instance default protocols bgp neighbor` | Whether every underlay and EVPN session is `established`, and how many routes each one received and sent |
| **IRB and L3 VRF** | `show interface irb0.<id>` and `show network-instance tenant-a route-table ipv4-unicast summary` | The IRB's operational state, and the VRF's active local and `bgp-evpn` Type 5 routes |
| **EVPN routes on a route reflector** | `show network-instance default protocols bgp routes evpn route-type <1-5> summary` | Which leaves originated each route type, as the spine received it |
| **Underlay ECMP** | `show network-instance default route-table ipv4-unicast prefix <ip/32>` | Whether both spine uplinks (`ethernet-1/1.0`, `ethernet-1/2.0`) are active in the FIB |
| **Remote MAC learning** | `show network-instance <mac-vrf> bridge-table mac-table all` | `learnt` local MACs, and `evpn` remote MACs pointing at a VTEP or an Ethernet Segment |
| **L2 VXLAN flood list** | `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` | Whether Route Type 3 IMET routes from remote VTEPs were imported |
| **Multihoming / DF** | `show system network-instance ethernet-segments detail` | The operational redundancy mode, the DF algorithm, and which VTEPs are DF candidates |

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
labctl check dc-troubleshooting
```

## Further consideration

1. **Silent versus loud EVPN failures.** None of the four faults in this lab tore down a BGP session: every underlay and overlay session stayed `established` the whole time. Which counters or automated checks would catch silent control-plane mismatches before customers report them? Think of established sessions per leaf, flood-list size per VNI, received EVPN routes per peer, MAC count per `mac-vrf`, ECMP path count, Route Type 5 count per `ip-vrf`, or DF candidate count.
2. **Preventing configuration drift across leaves.** On a 100-leaf fabric with hundreds of tenant services, manual per-leaf edits drift apart. How does model-driven configuration as code (`auto-config-as-code`) keep every leaf consistent before a change reaches production?
3. **Control-plane versus data-plane verification.** A BGP route on a spine route reflector does not guarantee forwarding on a leaf. What sequence of checks proves a route moved all the way from the BGP RIB into the active VRF FIB or bridge table?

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
- [Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): the egress leaf routes on the VNI and ignores the inner Ethernet header (Concepts)
- [Nokia SR Linux 25.10 documentation](https://documentation.nokia.com/srlinux/): EVPN, VXLAN, Ethernet Segment and IRB operational show commands (all Parts, Implementation notes)
