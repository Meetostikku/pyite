# Route Type 3 (IMET) and ingress replication

## Introduction

**The overlay in brief.** Virtual Extensible LAN (VXLAN) carries a tenant's Ethernet frames between
racks inside Internet Protocol (IP) packets, and Ethernet Virtual Private Network (EVPN), a kind of
Border Gateway Protocol (BGP) route, tells each leaf where every host is. The first lab of this
series, `dc-evpn-vxlan-l2-evpn-overlay`, tells where EVPN came from.

**The problem: a broadcast in a routed fabric.** A host's first frame is often a broadcast, such as
an Address Resolution Protocol (ARP) request. One switch simply sends it out of every port. Here the
other members of the Local Area Network (LAN) sit in other racks, behind routers that don't pass broadcasts on. So each
leaf must know which other leaves belong to this LAN, and get a copy to each. EVPN's Route Type 3
announces that membership.

**Where it came from.** The identifiers EVPN uses to keep tenants apart are older than EVPN itself. E. Rosen and Y. Rekhter described the Route Distinguisher and the Route Target for routed Virtual Private Networks (VPNs) in Request for Comments (RFC) 4364, in February 2006 ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)).

**Where this lab fits.** This is the third of four labs in the EVPN-VXLAN layer 2 series of the
data center module. The tunnel and the tenant bridge are built; here `leaf1` joins EVPN for the
tenant and advertises Route Type 3. Next, `dc-evpn-vxlan-l2-route-type-2-forwarding` brings in
`leaf2` and the host routes.

## Before you start

<!-- only: srl -->
- `dc-evpn-vxlan-l2-vxlan-mac-vrf`: Virtual Extensible LAN (VXLAN) tunnel interfaces and the `tenant-a` Media Access Control Virtual Routing and Forwarding (MAC-VRF) instance.
<!-- /only -->
<!-- only: frr -->
- `dc-evpn-vxlan-l2-vxlan-mac-vrf-frr`: the Virtual Extensible LAN (VXLAN) device and the `tenant-a` bridge, a Media Access Control Virtual Routing and Forwarding (MAC-VRF) instance.
<!-- /only -->
- From the same lab: what a flood list is, and why the ping failed while it was empty.
- From the overlay lab: Border Gateway Protocol (BGP) updates, extended communities, and Route Reflectors that leave the next hop unchanged.

## Scenario

<!-- only: srl -->
Both `leaf1` and `leaf2` now have `mac-vrf tenant-a` and `vxlan1.10` up. Together they make a Local Area Network (LAN) stretched over VXLAN, with VXLAN Network Identifier (VNI) `10010`. Yet `leaf1` still has an empty flood list and cannot reach `leaf2`.
<!-- /only -->
<!-- only: frr -->
Both `leaf1` and `leaf2` now have bridge `br10` (the `tenant-a` MAC-VRF) and `vxlan10010` up. Together they make a Local Area Network (LAN) stretched over VXLAN, with VXLAN Network Identifier (VNI) `10010`. Yet `leaf1` still has an empty flood list and cannot reach `leaf2`.
<!-- /only -->

<!-- only: srl -->
Before a server's Address Resolution Protocol (ARP) broadcast can cross the fabric, each VXLAN Tunnel Endpoint (VTEP) must discover which remote VTEPs share VNI `10010`. In this lab you wire `tenant-a` on `leaf1` into Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN), as Ethernet VPN Instance (EVI) `10`. Then you watch Route Type 3 advertise itself.
<!-- /only -->
<!-- only: frr -->
Before a server's Address Resolution Protocol (ARP) broadcast can cross the fabric, each VXLAN Tunnel Endpoint (VTEP) must discover which remote VTEPs share VNI `10010`. In this lab you turn on Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) for VNI `10010` on `leaf1`. Then you watch Route Type 3 advertise itself. The switches run FRRouting (FRR).
<!-- /only -->

<!-- only: srl -->
| Node | Role | VTEP address | EVI | Route Target (RT) |
<!-- /only -->
<!-- only: frr -->
| Node | Role | VTEP address | VNI | Route Target (RT) |
<!-- /only -->
|------|------|---------|-----|-------------------|
<!-- only: srl -->
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `10` | `target:65500:10010` |
<!-- /only -->
<!-- only: frr -->
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `10010` | `65500:10010` |
<!-- /only -->
| `spine1` | Spine / EVPN Route Reflector (RR) | `10.255.0.1` | — | Reflects EVPN routes |

## Concepts for this lab

<!-- only: srl -->
Both leaves have `mac-vrf tenant-a` and `vxlan1.10` ready (`dc-reading-vxlan-evpn-l2` explains the full VXLAN and EVPN Layer 2 stack). Here you connect the bridge domain to BGP EVPN so **Route Type 3** can build the **ingress-replication** flood list.
<!-- /only -->
<!-- only: frr -->
Both leaves have `br10` and `vxlan10010` ready (`dc-reading-vxlan-evpn-l2` explains the full VXLAN and EVPN Layer 2 stack). Here you connect the bridge domain to BGP EVPN so **Route Type 3** can build the **ingress-replication** flood list.
<!-- /only -->

### BUM traffic and ingress replication

When `h1` (`192.168.10.10`) first tries to reach `h2` (`192.168.10.20`), it broadcasts an ARP request (`ff:ff:ff:ff:ff:ff`). **Broadcast, Unknown Unicast, and Multicast (BUM)** frames have no single destination VTEP. So how does `leaf1` deliver them?

On a single switch the answer is easy: send the frame out of every other port. Here some of the listeners are in other racks, with a routed network in between, and routers don't pass a LAN broadcast on. So the leaf has to know which other leaves belong to this LAN, and get a copy to each one.

<!-- only: srl -->
This Layer 3 (L3) underlay runs no Protocol Independent Multicast (PIM) or other Internet Protocol (IP) multicast routing on the spines. So `leaf1` uses **ingress replication**, also called head-end replication. It looks up `tenant-a`'s flood list of remote VTEPs. Then it makes one unicast VXLAN copy for every remote VTEP in VNI `10010`. Here the one copy has outer destination `10.255.0.12`, User Datagram Protocol (UDP) port `4789` and VNI `10010`.
<!-- /only -->
<!-- only: frr -->
This Layer 3 (L3) underlay runs no Protocol Independent Multicast (PIM) or other Internet Protocol (IP) multicast routing on the spines. So `leaf1` uses **ingress replication**, also called head-end replication (FRR abbreviates it `HER`). It looks up VNI `10010`'s flood list of remote VTEPs. Then it makes one unicast VXLAN copy for every remote VTEP in VNI `10010`. Here the one copy has outer destination `10.255.0.12`, User Datagram Protocol (UDP) port `4789` and VNI `10010`.

On Linux the flood list lives in the VXLAN device's forwarding table, as entries for the all-zeros MAC. `00:00:00:00:00:00 dst 10.255.0.12` means "send a copy of every BUM frame to `10.255.0.12`". There is one such entry per remote VTEP. `zebra`, the FRR process that works with the kernel, adds and removes them as Type 3 routes come and go.
<!-- /only -->

Ingress replication costs the sending leaf some bandwidth, but it keeps the underlay much simpler. Every spine forwards plain unicast IPv4 packets and holds no multicast state. And once leaves learn each other's hosts' MAC addresses through EVPN Route Type 2, almost all later traffic travels as single-copy unicast.

**The alternative, and the trade.** VXLAN as first described mapped each VNI to an IP multicast group. The leaf sent one packet to the group, and the network made the copies ([Request for Comments (RFC) 7348 §4.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.2)). The two methods put the work in different places. With multicast the sender makes one copy, but every router in the fabric has to keep state for the group. With ingress replication the spines keep none, and the sender makes one copy per remote leaf ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)).

Ingress replication is a good fit while there is little to flood. RFC 9574 names the conditions: ARP mostly answered locally, addresses learned through the control plane, and no multicast applications.

<!-- only: srl -->
When the last one doesn't hold, all that copying can badly slow a weak sender. That RFC defines two ways to cut the copies: a helper that replicates on the leaf's behalf, and leaves that opt out of some kinds of flooding. SR Linux 25.10 supports only ingress replication for VXLAN ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)).
<!-- /only -->
<!-- only: frr -->
When the last one doesn't hold, all that copying can badly slow a weak sender. That RFC defines two ways to cut the copies: a helper that replicates on the leaf's behalf, and leaves that opt out of some kinds of flooding. FRR 10.4 starts with head-end replication. It also recognizes routes that announce a multicast tree built with PIM sparse mode (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c), not tested).
<!-- /only -->

<!-- only: srl -->
```show
title: Ingress replication, one unicast copy per remote VTEP
text: Simulated, as it will work once both leaves are bound to EVPN (end of the next lab).
tables:
  "leaf1: tenant-a flood list":
    columns: [VTEP, VNI]
    rows:
      - [10.255.0.12, "10010"]
simulate:
  - caption: h1 broadcasts an ARP request for 192.168.10.20, destination MAC ff:ff:ff:ff:ff:ff.
    send: [{from: h1, to: leaf1, label: "ARP · ff:ff:ff:ff:ff:ff", color: "#e8590c"}]
  - caption: leaf1 looks up tenant-a's flood list and makes one unicast VXLAN copy per entry, here one, outer destination 10.255.0.12, UDP 4789, VNI 10010. With ten remote leaves it would make ten.
    send: [{path: [leaf1, spine1, leaf2], label: "copy · dst 10.255.0.12", color: "#e8590c"}]
  - caption: spine1 forwards it as plain unicast, no multicast state anywhere. leaf2 decapsulates and floods it to its local ports.
    send: [{from: leaf2, to: h2, label: "ARP request", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Ingress replication, one unicast copy per remote VTEP
text: Simulated, as it will work once both leaves run EVPN for VNI 10010 (end of the next lab).
tables:
  "leaf1: vxlan10010 flood list":
    columns: [VTEP, VNI]
    rows:
      - [10.255.0.12, "10010"]
simulate:
  - caption: h1 broadcasts an ARP request for 192.168.10.20, destination MAC ff:ff:ff:ff:ff:ff, and br10 floods it to vxlan10010.
    send: [{from: h1, to: leaf1, label: "ARP · ff:ff:ff:ff:ff:ff", color: "#e8590c"}]
  - caption: vxlan10010 makes one unicast VXLAN copy per flood-list entry, here one, outer destination 10.255.0.12, UDP 4789, VNI 10010. With ten remote leaves it would make ten.
    send: [{path: [leaf1, spine1, leaf2], label: "copy · dst 10.255.0.12", color: "#e8590c"}]
  - caption: spine1 forwards it as plain unicast with no multicast state. leaf2 decapsulates it and br10 floods it out eth3 to h2.
    send: [{from: leaf2, to: h2, label: "ARP request", color: "#e8590c"}]
```
<!-- /only -->

### EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT

<!-- only: srl -->
You could type a static list of remote VTEPs on every leaf. But then adding an eleventh leaf means editing the other ten, and one forgotten line means one leaf's broadcasts never reach another. BGP EVPN does it for you with **Route Type 3, Inclusive Multicast Ethernet Tag (IMET)** (RFC 7432 §7.3, RFC 8365 §5.1.3). As soon as `bgp-evpn` and `bgp-vpn` attach to `tenant-a`, `leaf1` originates a Type 3 route. It carries two key fields:
<!-- /only -->
<!-- only: frr -->
You could type a static list of remote VTEPs on every leaf. But then adding an eleventh leaf means editing the other ten, and one forgotten line means one leaf's broadcasts never reach another. BGP EVPN does it for you with **Route Type 3, Inclusive Multicast Ethernet Tag (IMET)** (RFC 7432 §7.3, RFC 8365 §5.1.3). As soon as EVPN is turned on for VNI `10010`, `leaf1` originates a Type 3 route. It carries two key fields:
<!-- /only -->

- the **Originating Router IP address**, `10.255.0.11`;
- the **Ethernet Tag ID**, `0` for a VLAN-based service.

RFC 7432 makes the route mandatory: every leaf in the instance must send one, so that the others can send it flooded traffic ([RFC 7432 §11](https://www.rfc-editor.org/rfc/rfc7432.html#section-11)). Notice what it leaves out. It names no host. It only says "I'm here, and I carry this LAN".

Two BGP identifiers keep multi-tenant EVPN routes distinct and properly scoped:

<!-- only: srl -->
- The **Route Distinguisher** is auto-derived here as `10.255.0.11:10`, that is `<vtep-ip>:<evi>` (RFC 7432 §7.9). It puts a unique 8-byte prefix in front of the Network Layer Reachability Information (NLRI), the part of the update that names the route. So `leaf1`'s and `leaf2`'s Type 3 routes never collide at the spine Route Reflector.
- The **Route Target** extended community, `target:65500:10010`, controls membership. Any remote MAC-VRF with a matching `import-rt` imports the route and adds `10.255.0.11` to its flood list.
<!-- /only -->
<!-- only: frr -->
- The **Route Distinguisher** puts a unique 8-byte prefix in front of the Network Layer Reachability Information (NLRI), the part of the update that names the route. So `leaf1`'s and `leaf2`'s Type 3 routes never collide at the spine Route Reflector. FRR derives it automatically as `<router-id>:<number>` (RFC 7432 §7.9 Type 1 format). Here it is `10.255.0.11:2`, where `2` is a local index FRR picks for this VNI.
- The **Route Target** extended community, `65500:10010`, controls membership. Any remote leaf that imports a matching RT for its VNI accepts the route and adds `10.255.0.11` to its flood list.
<!-- /only -->

Why two identifiers and not one? They answer different questions. Both come from the older BGP design for routed Virtual Private Networks (VPNs). There, two customers may use the same addresses. The RD exists only to keep their routes distinct, and says nothing about who should receive them ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)). That is the RT's job.

A route has one RD but can carry several RTs. So one route can serve several groups of importers, which scales better than repeating it for each ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)).

Two more BGP attributes tell remote leaves *how* to encapsulate BUM frames:

<!-- only: srl -->
- The **Provider Multicast Service Interface (PMSI) Tunnel Attribute** carries tunnel type `6` (**Ingress Replication**). It encodes VNI `10010` in its Multiprotocol Label Switching (MPLS) label field (RFC 8365 §5.1.3).
- The **BGP Encapsulation Extended Community** carries Tunnel Type `8`, `VXLAN` (RFC 8365 §5.1.3 and §12, RFC 9012 §3.2.1).
<!-- /only -->
<!-- only: frr -->
- The **Provider Multicast Service Interface (PMSI) Tunnel Attribute** carries tunnel type `6` (**Ingress Replication**). It encodes VNI `10010` in its Multiprotocol Label Switching (MPLS) label field (RFC 8365 §5.1.3). FRR prints it as `PMSI Tunnel Type: Ingress Replication, label: 10010`.
- The **BGP Encapsulation Extended Community** carries Tunnel Type `8`, `VXLAN` (RFC 8365 §5.1.3 and §12, RFC 9012 §3.2.1). FRR prints it as `ET:8`.
<!-- /only -->

**Why does a VNI sit in a field named after MPLS?** EVPN was first written for MPLS networks. There, a label tells the receiving router which forwarding table to use, and on arrival a VNI does very similar work. RFC 8365 gives that likeness, and room for VNIs that each leaf assigns itself, as its reasons for carrying the VNI there ([RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3)).

The encapsulation community then removes the doubt: without it, a receiver assumes MPLS or whatever it was configured to use. The PMSI attribute is borrowed as well, from multicast in MPLS VPNs ([RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514.html#section-5)).

For troubleshooting, it helps to know how RD and RT fail.

- **An RD collision** bites when two leaves advertise routes that are otherwise identical, such as the same MAC in a Type 2 route or the same prefix in a Type 5 route. With equal RDs, the spine Route Reflector sees one route with two paths. It reflects only the best one, which hides the other leaf. A Type 3 route is safer: the Originating Router IP is part of its key. So two leaves' Type 3 routes stay distinct even with equal RDs.
<!-- only: srl -->
- **An RT mismatch** happens when `import-rt` on a remote leaf does not match `export-rt`. The Type 3 route still arrives at the leaf, but SR Linux does not store it. The BGP neighbor shows `Received routes : None` (measured below), so the route never enters `multicast-destinations`.
<!-- /only -->
<!-- only: frr -->
- **An RT mismatch** happens when the import RT on a remote leaf does not match the export RT. FRR keeps the Type 3 route in its global EVPN table, but does not import it into the VNI. So it never reaches the flood list.
<!-- /only -->

<!-- only: srl -->
```show
title: The two classic Route Type 3 failures
text: Simulated. First an RT mismatch on leaf2, then a shared RD.
tables:
  "leaf2: tenant-a flood list":
    columns: [VTEP]
    rows: []
simulate:
  - caption: leaf1 advertises its type 3 route with RD 10.255.0.11:10 and RT target:65500:10010, and spine1 reflects it.
    send: [{path: [leaf1, spine1, leaf2], label: "type 3 · RT 65500:10010", color: "#1c7ed6"}]
  - caption: If leaf2's import-rt were 65500:10011, nothing on leaf2 would import the route. SR Linux then doesn't even keep it in its BGP table (measured below), and the flood list stays empty.
    ports: {leaf2:e1-1: {text: "RT mismatch", tone: bad}}
  - caption: With matching RTs it is imported and 10.255.0.11 joins leaf2's flood list.
    ports: {leaf2:e1-1: {text: imported, tone: ok}}
    tables: {"leaf2: tenant-a flood list": {set: [["10.255.0.11"]]}}
  - caption: "Different failure. If leaf2 also used RD 10.255.0.11:10, its Type 3 route would still differ from leaf1's: the Originating Router IP is part of the key. Both survive. The same shared RD on Type 2 or Type 5 routes, with the same MAC or prefix, would collapse into one path at spine1. Auto-derived RDs avoid this."
    send:
      - {from: leaf1, to: spine1, label: "type 3 · RD .11:10 · orig .11", color: "#1c7ed6"}
      - {from: leaf2, to: spine1, label: "type 3 · RD .11:10 · orig .12", color: "#1c7ed6"}
```
<!-- /only -->
<!-- only: frr -->
We measured the RT mismatch in this lab (Dec 2026), with `leaf2` importing `65500:99999` instead:
<!-- /only -->

<!-- only: srl -->
The RT mismatch, as it happened in a run of this lab with `leaf2`'s `import-rt` set to the wrong value, then fixed:
<!-- /only -->
<!-- only: frr -->
- `show bgp l2vpn evpn route type multicast` on `leaf2` still listed `leaf1`'s `[3]:[0]:[32]:[10.255.0.11]` twice, once from each spine.
- But `show bgp vni 10010` held only `leaf2`'s own routes.
- And `show evpn vni 10010` said `No remote VTEPs known for this VNI`.
<!-- /only -->

<!-- only: srl -->
```show
title: An RT mismatch on leaf2, measured
text: leaf1 after Task 1, leaf2 configured with import-rt target:65500:10011, then corrected to 10010. Read from info from state, the route-type 3 summary and the flood list.
simplifies: The route-type 3 summaries are cut to RD, originator and status. Each leaf gets each route twice, once per spine; only the copy from spine1 is drawn.
scene:
  type: table
  from: "dc-evpn-vxlan-l2-route-type-3-imet, throwaway run with a wrong import-rt on leaf2"
tables:
  "route targets":
    columns: [leaf, RD (auto), export-rt, import-rt]
    rows:
      - [leaf1, "10.255.0.11:10", "target:65500:10010", "target:65500:10010"]
      - [leaf2, "10.255.0.12:10", "target:65500:10010", "target:65500:10011"]
  "Type 3 routes each leaf keeps":
    columns: [leaf, from, status]
    rows:
      - [leaf1, "10.255.0.12 (leaf2)", "u*> used"]
      - [leaf2, none, "table empty"]
  "flood lists (vxlan1.10)":
    columns: [leaf, VTEPs]
    rows:
      - [leaf1, 10.255.0.12]
      - [leaf2, "0 multicast-destinations"]
refs: {"Type 3 routes each leaf keeps": {leaf: "route targets"}}
simulate:
  - caption: "Both leaves export target:65500:10010, but leaf2 imports only 10011. spine1 holds both Type 3 routes, valid, and reflects both."
    mark: {"route targets": {leaf2: {import-rt: bad}}}
  - caption: "leaf1 imports leaf2's route (the RTs match), so leaf2 is on leaf1's flood list. One direction works."
    mark: {"Type 3 routes each leaf keeps": {leaf1: ok}, "flood lists (vxlan1.10)": {leaf1: ok}}
  - caption: "leaf2 doesn't keep leaf1's route at all: its route-type 3 summary prints only the header. Its flood list is empty, so its broadcasts reach no one."
    mark: {"Type 3 routes each leaf keeps": {leaf2: bad}, "flood lists (vxlan1.10)": {leaf2: bad}}
  - caption: "Set leaf2's import-rt back to target:65500:10010 and commit. Within 11 s leaf2 keeps leaf1's route and 10.255.0.11 is on its flood list: flooding works both ways."
    tables:
      "route targets": {set: [[leaf2, "10.255.0.12:10", "target:65500:10010", "target:65500:10010"]]}
      "Type 3 routes each leaf keeps": {set: [[leaf2, "10.255.0.11 (leaf1)", "u*> used"]]}
      "flood lists (vxlan1.10)": {set: [[leaf2, 10.255.0.11]]}
    mark: {"route targets": {leaf2: {import-rt: ok}}, "Type 3 routes each leaf keeps": {leaf2: ok}, "flood lists (vxlan1.10)": {leaf2: ok}}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: EVPN Route Type 3, Inclusive Multicast Ethernet Tag, from leaf1
note: "Layout from RFC 7432 §7.3."
fields:
  - {name: Route Type, bits: 8, value: 3, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 17, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:2", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Address Length, bytes: 1, value: 32, about: "Length in bits of the address that follows (32 for IPv4)"}
  - {name: Originating Router IP Address, short: Originating Router IP, bytes: 4, value: "10.255.0.11", highlight: true, about: "The leaf's VXLAN tunnel endpoint (VTEP) address; remote leaves add it to their flood list"}
```
<!-- /only -->

<!-- only: srl -->
```figure
type: header
title: EVPN Route Type 3, Inclusive Multicast Ethernet Tag, from leaf1
note: "Layout from RFC 7432 §7.3."
fields:
  - {name: Route Type, bits: 8, value: 3, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 17, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:10", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Address Length, bytes: 1, value: 32, about: "Length in bits of the address that follows (32 for IPv4)"}
  - {name: Originating Router IP Address, short: Originating Router IP, bytes: 4, value: "10.255.0.11", highlight: true, about: "The leaf's VXLAN tunnel endpoint (VTEP) address; remote leaves add it to their flood list"}
```
<!-- /only -->
<!-- only: frr -->
### Turning EVPN on in FRR: `advertise-all-vni` and per-VNI Route Targets

FRR has no separate EVPN instance object to create. Under `address-family l2vpn evpn`, one line does the binding:

- `advertise-all-vni` tells `zebra` to report every local VNI to `bgpd`, the FRR process that speaks BGP; a local VNI is any VXLAN device in a bridge, like `vxlan10010`. It also tells `bgpd` to run EVPN for each of them. The VNI itself is the EVPN instance, and FRR derives its RD and RTs automatically.
- `vni 10010` opens that VNI's settings, where you can override the automatic values.

The automatic RT is `<AS>:<VNI>`, built from the router's own Autonomous System (AS) number: `65101:10010` on `leaf1`, `65102:10010` on `leaf2`. In a fabric where every leaf has its own Autonomous System Number (ASN), the two values differ.

FRR copes with that on its own. When a VNI has no configured import RT, FRR compares only the VNI part of an incoming automatic RT and ignores the AS part. So two FRR leaves would still import each other's routes. Other platforms may compare the whole value. So this lab sets `route-target import 65500:10010` and `route-target export 65500:10010` explicitly, using the shared overlay AS. The value is then the same on every leaf and on every vendor.

(FRR's `autort rfc8365-compatible` changes only the format of the automatic RT. It sets the RFC 8365 §5.1.2.1 type field to VXLAN, so the value matches what RFC 8365-style platforms build.)

```show
title: Automatic Route Targets differ across per-leaf ASNs
text: Simulated. leaf1 is AS 65101 and leaf2 AS 65102 in the underlay.
tables:
  "leaf2: flood list for VNI 10010":
    columns: [VTEP]
    rows: []
simulate:
  - caption: With automatic values, leaf1 exports its Type 3 with RT 65101:10010, built from its own AS.
    send: [{path: [leaf1, spine1, leaf2], label: "type 3 · RT 65101:10010", color: "#1c7ed6"}]
  - caption: leaf2's automatic import RT is 65102:10010. FRR compares only the VNI part of automatic RTs, so two FRR leaves would still match; a platform that compares the whole value would leave the route unimported and the flood list empty.
    ports: {leaf2:eth1: {text: RTs differ, tone: warn}}
  - caption: With route-target import and export 65500:10010 set on both leaves, the RTs match and 10.255.0.11 joins leaf2's flood list.
    send: [{path: [leaf1, spine1, leaf2], label: "type 3 · RT 65500:10010", color: "#1c7ed6"}]
    ports: {leaf2:eth1: {text: imported, tone: ok}}
    tables: {"leaf2: flood list for VNI 10010": {set: [["10.255.0.11"]]}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: the life of a Type 3 route, and what ingress replication costs</summary>

**What makes a Type 3 route unique.** RFC 7432 §7.3 says that, for BGP route key processing, only the Ethernet Tag ID, the IP Address Length and the Originating Router's IP address count as part of the prefix. A leaf sends one route per EVPN instance, and because the originating address is in the key, the reflector keeps every leaf's route side by side.

<!-- only: srl -->
**When it appears and disappears.** Nokia's guide says the route is advertised as soon as EVPN is enabled in the MAC-VRF ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)), so no host has to be attached. It follows that turning EVPN off for the instance withdraws it; this lesson did not test that. The flood list on every other leaf follows: a withdrawal removes that VTEP from `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` once BGP has propagated the withdrawal.
<!-- /only -->
<!-- only: frr -->
**When it appears and disappears.** In this lab the leaf originated the route as soon as EVPN was turned on for the VNI, with no host attached. It follows that removing the VNI or turning EVPN off withdraws it; this lesson did not test that. The flood list on every other leaf follows: a withdrawal removes that VTEP from `bridge fdb show dev vxlan10010` (the all-zeros MAC entries) once BGP has propagated the withdrawal.
<!-- /only -->

**The PMSI Tunnel attribute** (RFC 6514 §5) travels with it and says how to send flooded traffic:

| Field | Size | In leaf1's route |
|---|---|---|
| Flags | 1 byte | 0 |
| Tunnel Type | 1 byte | 6, Ingress Replication |
| MPLS Label | 3 bytes | 10010, the VNI to stamp on the copies (RFC 8365 §5.1.3) |
| Tunnel Identifier | 4 bytes | `10.255.0.11`, the address to send the copies to |

<!-- only: srl -->
The Originating Router's IP, the Tunnel Identifier and the BGP next hop are the same address here. They are separate fields, so they could differ, and then it matters which one a leaf floods to. RFC 6514 defines the Tunnel Identifier as the address where the sender wants to receive the traffic. SR Linux, though, creates its VXLAN tunnel endpoints from the EVPN route next hops ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)). RFC 9574 describes the flood list the same way, built from the next hops of the received Type 3 routes ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)).
<!-- /only -->
<!-- only: frr -->
The Originating Router's IP, the Tunnel Identifier and the BGP next hop are the same address here. They are separate fields, so they could differ, and then it matters which one a leaf floods to. RFC 6514 defines the Tunnel Identifier as the address where the sender wants to receive the traffic. FRR 10.4 floods to the Originating Router's IP, taken from the route itself (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c), not tested). RFC 9574 describes the list as built from the next hops instead ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)).
<!-- /only -->

**The cost.** Ingress replication makes the *sending* leaf do all the copying. One ARP broadcast in a VNI stretched over *N* leaves costs *N − 1* packets on the sender's uplinks. A storm of 10,000 broadcasts a second in a VNI on 100 leaves becomes almost a million packets a second leaving one leaf.

<!-- only: srl -->
Two tools limit this. Storm control caps BUM traffic on bridged interfaces, on the SR Linux platforms that support it. Its default threshold is 100% of the interface bandwidth, so it limits nothing until you lower it ([Nokia Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/layer-2-services-infrastructure.html)). ARP suppression answers ARP locally from EVPN-learned addresses, and it saves more copies as the fabric grows.
<!-- /only -->
<!-- only: frr -->
Two tools limit this. Storm control caps BUM traffic on access ports. ARP suppression answers ARP locally from EVPN-learned addresses, and it saves more copies as the fabric grows.
<!-- /only -->

The other pieces came one by one. RFC 6514 defined the PMSI attribute in February 2012, for multicast in MPLS VPNs ([RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514.html#section-5)). RFC 9574, with its two ways to cut the copies of ingress replication, is from May 2024 ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)).

</details>

### Reading the `show` output in this lab

<!-- only: srl -->
In `show network-instance default protocols bgp routes evpn route-type 3 summary` on `spine1`:
<!-- /only -->
<!-- only: frr -->
`show bgp l2vpn evpn vni` on `leaf1` lists each VNI EVPN is running: `Type` (`L2`), `RD`, `Import RT`, `Export RT`. A `*` in front means the VNI is backed by a real kernel device.
<!-- /only -->

<!-- only: srl -->
| Column | Meaning |
<!-- /only -->
<!-- only: frr -->
`show bgp l2vpn evpn route type multicast` on `spine1` lists Type 3 routes, grouped by RD:

| Field | Meaning |
<!-- /only -->
|---|---|
<!-- only: srl -->
| `Status` (`*>`) | `*` valid next hop; `>` best path selected for reflection |
| `Route-distinguisher` | `10.255.0.11:10` — auto-derived `<system0>:<evi>` uniquely identifying `leaf1`'s EVI `10` |
| `Tag-ID` | Ethernet Tag ID (`0` for VLAN-based service) |
| `Originator-IP` | VTEP loopback (`10.255.0.11`) that remote leaves will replicate BUM frames toward |
| `neighbor` / `Next-Hop` | The BGP peer that sent the route and the VTEP IP preserved by the Route Reflector |
<!-- /only -->
<!-- only: frr -->
| `Route Distinguisher: 10.255.0.11:2` | The RD: which leaf (and which VNI on it) the routes below belong to |
| `*>` | `*` valid next hop; `>` best path, the one reflected to other clients |
| `[3]:[0]:[32]:[10.255.0.11]` | The NLRI: route type `3`, Ethernet Tag `0`, address length `32`, Originating Router IP `10.255.0.11` |
| `10.255.0.11` (under it) | The BGP next hop, preserved by the Route Reflector: the VTEP to send BUM copies to |
| `LocPrf 100` / `Path i` | iBGP `LOCAL_PREF` and an empty `AS_PATH` with origin `i` |
| `RT:65500:10010 ET:8` | The Route Target and the encapsulation (Tunnel Type `8`, VXLAN) |

Add the RD to see a single route in detail: `show bgp l2vpn evpn route rd 10.255.0.11:2 type multicast`.
<!-- /only -->

## How Route Type 3 builds the flood list

<!-- only: srl -->
Because Route Type 3 advertises VTEP membership in VNI `10010`, `leaf1` originates it the moment `bgp-evpn` is enabled—even before any host sends a single frame.
<!-- /only -->
<!-- only: frr -->
Because Route Type 3 advertises VTEP membership in VNI `10010`, `leaf1` originates it the moment EVPN is turned on for the VNI—even before any host sends a single frame.
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant L1 as leaf1 (10.255.0.11)
  participant S1 as spine1 (EVPN RR)
  participant L2 as leaf2 (10.255.0.12)
  L1->>S1: EVPN Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L2: Reflect Type 3 IMET (next-hop 10.255.0.11)
  Note over L2: Wait until tenant-a imports RT 65500:10010
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant L1 as leaf1 (10.255.0.11)
  participant S1 as spine1 (EVPN RR)
  participant L2 as leaf2 (10.255.0.12)
  L1->>S1: EVPN Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L2: Reflect Type 3 IMET (next-hop 10.255.0.11)
  Note over L2: Wait until leaf2 runs EVPN for VNI 10010
```
<!-- /only -->

<!-- only: srl -->
```show
title: EVPN Route Type 3 (IMET) advertisement from leaf1
text: Step through leaf1 advertising its Type 3 IMET route to spine1 and spine1 reflecting it toward leaf2.
simulate:
  - caption: As soon as bgp-evpn is enabled in tenant-a, leaf1 advertises a Type 3 route that says "I am a VTEP for VNI 10010, send me flooded traffic". No host has to send anything first.
    send:
      - {from: leaf1, to: spine1, label: "Type 3 IMET (VNI 10010)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 3 (IMET), RD: "10.255.0.11:10", Originator IP: 10.255.0.11, RT: "target:65500:10010", Next hop: 10.255.0.11, Tunnel: ingress replication}, tag: [Route type, RT]}
  - caption: spine1, the route reflector, passes it on to leaf2 without changing the next hop, so 10.255.0.11 is still the VTEP to flood toward. leaf2 only uses it once its own tenant-a imports target:65500:10010.
    send:
      - {from: spine1, to: leaf2, label: "Reflect Type 3 (NH 10.255.0.11)", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 3 (IMET), RD: "10.255.0.11:10", RT: "target:65500:10010", Next hop: 10.255.0.11, Originator ID: 10.255.0.11}, tag: [Route type, Next hop]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: EVPN Route Type 3 (IMET) advertisement from leaf1
text: Step through leaf1 advertising its Type 3 IMET route to spine1 and spine1 reflecting it toward leaf2.
simulate:
  - caption: As soon as EVPN is on for VNI 10010, leaf1 advertises a Type 3 route that says "I am a VTEP for VNI 10010, send me flooded traffic". No host has to send anything first.
    send:
      - {from: leaf1, to: spine1, label: "Type 3 IMET (VNI 10010)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 3 (IMET), RD: "10.255.0.11:2", Originator IP: 10.255.0.11, RT: "65500:10010", Next hop: 10.255.0.11, Tunnel: ingress replication}, tag: [Route type, RT]}
  - caption: spine1, the route reflector, passes it on to leaf2 without changing the next hop, so 10.255.0.11 is still the VTEP to flood toward. leaf2 only uses it once it runs EVPN for VNI 10010 itself.
    send:
      - {from: spine1, to: leaf2, label: "Reflect Type 3 (NH 10.255.0.11)", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 3 (IMET), RD: "10.255.0.11:2", RT: "65500:10010", Next hop: 10.255.0.11, Originator ID: 10.255.0.11}, tag: [Route type, Next hop]}
```
<!-- /only -->

<!-- only: srl -->
**Predict.** Once you bind `bgp-evpn` and `bgp-vpn` to `tenant-a` on `leaf1` *only* (leaving `leaf2` unconfigured), will `spine1` hold `leaf1`'s Type 3 IMET route? Will `leaf1`'s VXLAN flood list already contain `10.255.0.12`?
<!-- /only -->
<!-- only: frr -->
**Predict.** Once you turn on EVPN for VNI `10010` on `leaf1` *only* (leaving `leaf2` unconfigured), will `spine1` hold `leaf1`'s Type 3 IMET route? Will `leaf1`'s VXLAN flood list already contain `10.255.0.12`?
<!-- /only -->

Before you commit Task 1, open this live card on `leaf1`'s uplink:

<!-- only: srl -->
```show
title: BGP on leaf1's uplink to spine1
text: Live. Keep this card active while you commit Task 1 on leaf1, and count the EVPN UPDATEs from 10.255.0.11. The measured section below reads them byte by byte.
live: {link: "leaf1:e1-1", filter: "tcp port 179", label: "leaf1–spine1", color: "#1c7ed6"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: BGP on leaf1's uplink to spine1
text: Live. Keep this card active while you apply Task 1 on leaf1 to watch its EVPN UPDATEs to spine1.
live: {link: "leaf1:eth1", filter: "tcp port 179", label: "leaf1–spine1", color: "#1c7ed6"}
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `leaf1` only, attach two protocols to `network-instance tenant-a`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `leaf1` only, turn on `advertise-all-vni` and give VNI `10010` the import and export Route Target `65500:10010`.
<!-- /only -->

<!-- only: srl -->
- `bgp-evpn`, with `evi 10` and `vxlan-interface vxlan1.10`;
- `bgp-vpn`, with `export-rt` and `import-rt` both set to `target:65500:10010`.
<!-- /only -->
<!-- only: frr -->
```on:leaf1
configure terminal
router bgp 65101
 address-family l2vpn evpn
  advertise-all-vni
  vni 10010
   route-target import 65500:10010
   route-target export 65500:10010
  exit-vni
 exit-address-family
end
show bgp l2vpn evpn vni
show evpn vni 10010
```
<!-- /only -->

<!-- only: srl -->
```on:leaf1
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.10
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 10
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:10010
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:10010
commit now
```
<!-- /only -->
<!-- only: frr -->
```text
Advertise All VNI flag: Enabled
BUM flooding: Head-end replication
Number of L2 VNIs: 1
Flags: * - Kernel
  VNI        Type RD                    Import RT                 Export RT                 ...
* 10010      L2   10.255.0.11:2         65500:10010               65500:10010               ...

VNI: 10010
 Type: L2
 Bridge: br10
 VxLAN interface: vxlan10010
 Local VTEP IP: 10.255.0.11
 No remote VTEPs known for this VNI
```

`zebra` now uses VNI `10010` (it found `vxlan10010` and its bridge `br10`), and `bgpd` built an RD and took your RTs. No remote VTEPs yet.
<!-- /only -->

Inspect `spine1`'s EVPN Type 3 table—`leaf1` (`10.255.0.11`) advertised its IMET route right away, even with zero host traffic:

<!-- only: srl -->
```on:spine1
show network-instance default protocols bgp routes evpn route-type 3 summary
```
<!-- /only -->
<!-- only: frr -->
```on:spine1
show bgp l2vpn evpn route type multicast
```
<!-- /only -->

```vendors
eos:
  cmd: show bgp evpn route-type imet
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
ios-xe:
  cmd: |
    # per EVPN instance
    show bgp l2vpn evpn evi 10 route-type 3
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/vxlan/b_1716_bgp_evpn_vxlan_9300_cg/configuring_evpn_vxlan_layer_2_overlay_network.html
sros:
  cmd: show router bgp routes evpn incl-mcast
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```

<!-- only: srl -->
```text
Type 3 Inclusive Multicast Ethernet Tag Routes
| Status | Route-distinguisher | Tag-ID | Originator-IP | neighbor    | Next-Hop    |
| *>     | 10.255.0.11:10      | 0      | 10.255.0.11   | 10.255.0.11 | 10.255.0.11 |
```
<!-- /only -->
<!-- only: frr -->
```text
   Network          Next Hop            Metric LocPrf Weight Path
                    Extended Community
Route Distinguisher: 10.255.0.11:2
 *>  [3]:[0]:[32]:[10.255.0.11]
                    10.255.0.11                   100      0 i
                    RT:65500:10010 ET:8

Displayed 1 prefixes (1 paths) (of requested type)
```
<!-- /only -->

<!-- only: srl -->
### Measured: the UPDATE on the wire
<!-- /only -->
<!-- only: frr -->
Look at the one route in detail:
<!-- /only -->

<!-- only: srl -->
In this lab's run (Dec 2026), `leaf1` sent its routes to `spine1` 2.6 s after the commit, in two UPDATE messages. The first was a Type 2 route for `h1`'s MAC address `aa:c1:ab:20:71:dc`, which `leaf1` had already learned on `ethernet-1/3.0`. Type 2 is the subject of the next lab. The second UPDATE, 100 bytes, was the Type 3. It starts with Address Family Identifier (AFI) 25 (L2VPN, Layer 2 Virtual Private Network), Subsequent Address Family Identifier (SAFI) 70 (EVPN) and next hop `0aff000b`. After those come the route's bytes:
<!-- /only -->
<!-- only: frr -->
```on:spine1
show bgp l2vpn evpn route rd 10.255.0.11:2 type multicast
```
<!-- /only -->

<!-- only: srl -->
```text
03 11 | 0001 0aff000b 000a | 00000000 | 20 | 0aff000b
```
<!-- /only -->
<!-- only: frr -->
```text
BGP routing table entry for 10.255.0.11:2:[3]:[0]:[32]:[10.255.0.11]
Paths: (1 available, best #1)
  Advertised to peers:
  10.255.0.11 10.255.0.12
  Route [3]:[0]:[32]:[10.255.0.11]
  Local, (Received from a RR-client)
    10.255.0.11 from 10.255.0.11 (10.255.0.11)
      Origin IGP, localpref 100, valid, external, best (First path received)
      Extended Community: RT:65500:10010 ET:8
      PMSI Tunnel Type: Ingress Replication, label: 10010
```
<!-- /only -->

<!-- only: srl -->
That is Route Type 3, length 17, an RD of type 1 (`10.255.0.11:10`), Ethernet Tag 0, an address length of 32 bits and the Originating Router's IP, field for field as in the figure above. The attributes that followed:
<!-- /only -->
<!-- only: frr -->
Read it line by line:
<!-- /only -->

<!-- only: srl -->
| Attribute | Bytes | Meaning |
|---|---|---|
| Extended Community | `0002 ffdc 0000271a` | Route Target `65500:10010` (`0xffdc` = 65500, `0x271a` = 10010) |
| Extended Community | `030c 0000 0000 0008` | Encapsulation, Tunnel Type 8, VXLAN (RFC 9012) |
| PMSI Tunnel (type 22) | `00 06 00271a 0aff000b` | Flags 0, Tunnel Type 6 Ingress Replication, VNI 10010, endpoint `10.255.0.11` |
<!-- /only -->
<!-- only: frr -->
- `Received from a RR-client` and `Advertised to peers: ... 10.255.0.12`: `spine1` reflects the route to `leaf2`. It also sends it back to `leaf1`, which drops it on seeing its own router ID as `ORIGINATOR_ID`.
- `Local` means an empty `AS_PATH`. The overlay behaves as one AS, even though FRR labels the session `external`.
- The PMSI line says "replicate BUM frames to me by ingress replication, using VNI `10010`".
<!-- /only -->

<!-- only: srl -->
tcpdump prints that PMSI label as `MPLS Label 625`. It reads the 3 bytes as an MPLS label, which is only the top 20 bits, and `0x00271` is 625. RFC 8365 §5.1.3 puts the whole 24-bit VNI in that field, so `0x00271a` is 10010.

`spine1` passed it to `leaf2` 4.6 s later. It added two attributes for reflection: `Originator ID 10.255.0.11` and `Cluster List 10.255.0.1` (RFC 4456 §8). The next hop was still `10.255.0.11`.

A capture on `leaf2:e1-1` shows it arriving, yet `leaf2` keeps nothing. Its Type 3 table is empty. `show network-instance default protocols bgp neighbor 10.255.0.1 detail` on `leaf2` counts `Updates` received, but `Received routes : None`. With no network-instance importing `target:65500:10010`, `leaf2` does not store the route. On `leaf1`, `show tunnel-interface vxlan1 vxlan-interface 10 bridge-table multicast-destinations destination` reports `0 multicast-destinations`.
<!-- /only -->
<!-- only: frr -->
`leaf2` already holds the route too: `show bgp l2vpn evpn route type multicast` on `leaf2` lists it twice, once from each spine. But `leaf2` doesn't run EVPN for VNI `10010` yet, so nothing imports it. BGP keeps the route, and `zebra` never hears about it.
<!-- /only -->

### What happened

<!-- only: srl -->
Enabling `bgp-evpn` made `leaf1` derive its RD `10.255.0.11:10` from its loopback and `evi 10`. It then advertised a Route Type 3 IMET update, tagged with `target:65500:10010`, to both spine Route Reflectors at once. `leaf2` has not enabled `bgp-evpn` yet, so `leaf1`'s flood list is still empty. The next lab completes the pair.
<!-- /only -->
<!-- only: frr -->
Turning on `advertise-all-vni` made `zebra` report VNI `10010` to `bgpd`. `bgpd` derived the RD `10.255.0.11:2` from its router ID. It then advertised a Route Type 3 IMET update, tagged with `RT:65500:10010`, to both spine Route Reflectors at once. `leaf2` has not turned on EVPN yet, so `leaf1`'s flood list is still empty (`No remote VTEPs known for this VNI`). The next lab completes the pair.
<!-- /only -->

<!-- only: srl -->
```show
title: Task 1 on leaf1 only, a one-sided flood list
text: Simulated. What changed when bgp-evpn and bgp-vpn were bound to tenant-a on leaf1.
tables:
  "Flood lists for VNI 10010":
    columns: [leaf, remote VTEPs]
    rows:
      - [leaf1, "(empty)"]
      - [leaf2, "(empty)"]
simulate:
  - caption: leaf1 derives RD 10.255.0.11:10 and sends its type 3 route to both route reflectors at once, with no host traffic needed.
    send:
      - {from: leaf1, to: spine1, label: "type 3 · 10.255.0.11", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "type 3 · 10.255.0.11", color: "#1c7ed6"}
  - caption: The spines reflect it to leaf2. leaf2's tenant-a has no bgp-vpn import-rt yet, so nothing imports it and leaf2 drops the route on arrival.
    send: [{from: spine1, to: leaf2, label: "type 3 · NH .11", color: "#1c7ed6"}]
    ports: {leaf2:e1-1: {text: not imported, tone: warn}}
  - caption: leaf2 has sent no type 3 route of its own, so leaf1's list stays empty too. Each leaf's flood list holds only the VTEPs it heard from.
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 1 on leaf1 only, a one-sided flood list
text: Simulated. What changed when advertise-all-vni went on, on leaf1 only.
tables:
  "Flood lists for VNI 10010":
    columns: [leaf, remote VTEPs]
    rows:
      - [leaf1, "(none known)"]
      - [leaf2, "(EVPN off)"]
simulate:
  - caption: zebra reports VNI 10010 to bgpd, which derives RD 10.255.0.11:2 and sends a Type 3 route to both route reflectors at once, with no host traffic needed.
    send:
      - {from: leaf1, to: spine1, label: "type 3 · 10.255.0.11", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "type 3 · 10.255.0.11", color: "#1c7ed6"}
  - caption: The spines reflect it to leaf2, which isn't running EVPN for the VNI yet and does nothing with it.
    send: [{from: spine1, to: leaf2, label: "type 3 · NH .11", color: "#1c7ed6"}]
    ports: {leaf2:eth1: {text: not imported, tone: warn}}
  - caption: leaf2 has sent no Type 3 of its own, so leaf1 still has no remote VTEPs. Each flood list holds only the VTEPs it heard from.
```
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: auto-derived Route Distinguisher vs explicit Route Target</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: automatic Route Distinguishers and Route Targets on FRR</summary>
<!-- /only -->

<!-- only: srl -->
When `route-distinguisher` is omitted under `bgp-vpn`, SR Linux derives `<system0-ipv4>:<evi>` (`10.255.0.11:10`). That matches the RFC 7432 §7.9 Type 1 RD format, so every leaf produces a unique RD automatically. An explicit `route-target` (`target:65500:10010`) guarantees both leaves match, even when their underlay Autonomous System Numbers (ASNs) differ.
<!-- /only -->
<!-- only: frr -->
FRR builds each VNI's RD as `<router-id>:<index>`. The index is a small number FRR allocates per VNI on that router, so the same VNI can carry different numbers on different leaves. That's fine: an RD only needs to be unique, not meaningful. If you prefer readable values, set one with `rd 10.255.0.11:10010` under `vni 10010`.
<!-- /only -->

<!-- only: srl -->
That matters here. Left out, the RT is derived as the ASN of the default network instance plus the EVI ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). Each leaf in this fabric has its own ASN. By that rule one leaf would export 65101:10 while the other imported 65102:10, and the two values don't match.
<!-- /only -->
<!-- only: frr -->
The automatic RT is `<AS>:<VNI>`; RFC 8365 §5.1.2.1 describes the same idea with a 2-byte AS. It adds a limit: with a 4-byte AS number the RT must be set by hand, because the 3-byte VNI no longer fits beside it. FRR keeps only the low 16 bits of the AS number. Automatic RTs suit fabrics where every leaf shares one AS.

With per-leaf ASNs, FRR still matches automatic RTs, because it ignores the AS part on import. For mixed vendors, set the RT explicitly, as here.

Nokia SR Linux derives the RD from the system address and an EVPN Instance (EVI) number, and lets you set the RT under `bgp-vpn` ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). Arista EOS configures both under `router bgp` / `vlan 10` in its own syntax (this lesson did not check Arista's documentation for that).
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "After Task 1 (leaf1 only), does spine1 hold leaf1's type 3 route, and does leaf1's flood list contain 10.255.0.12?"
choices:
  - text: "spine1 holds the route, but leaf1's flood list is empty"
    correct: true
    why: "leaf1 advertises its type 3 straight away; its flood list fills only from other leaves' type 3 routes, and leaf2 hasn't sent one."
  - text: "Both: binding EVPN on leaf1 fills its flood list with every leaf"
    why: "A leaf learns flood-list entries from received type 3 routes, never from its own configuration."
  - text: "Neither: type 3 waits until a host sends traffic"
    why: "Type 3 announces VNI membership and is sent as soon as the MAC-VRF binds to EVPN, even with no hosts."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1 (leaf1 only), does spine1 hold leaf1's Type 3 route, and does leaf1's flood list contain 10.255.0.12?"
choices:
  - text: "spine1 holds the route, but leaf1's flood list is empty"
    correct: true
    why: "leaf1 advertises its Type 3 straight away; its flood list fills only from other leaves' Type 3 routes."
  - text: "Both, because advertise-all-vni learns every VTEP"
    why: "advertise-all-vni announces leaf1's own VNIs; it learns nothing until other leaves advertise theirs."
  - text: "Neither, because Type 3 waits for host traffic"
    why: "Type 3 announces VNI membership as soon as EVPN runs for the VNI."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "A fabric has 20 leaves in VNI 10010. h1 sends one ARP broadcast on leaf1. How many copies leave leaf1 toward the spines?"
choices:
  - text: "19, one unicast copy for each remote VTEP on the flood list"
    correct: true
    why: "Ingress replication makes one copy per remote VTEP that advertised a type 3 route for the VNI."
  - text: "1, and the spines replicate it"
    why: "That's underlay multicast; with ingress replication the spines only forward unicast."
  - text: "2, one to each spine route reflector"
    why: "Route reflectors handle BGP routes, not data traffic; the copies are addressed to the remote VTEPs."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Without the explicit route-target lines, what RT would leaf1 export, and would an FRR leaf2 still import it?"
choices:
  - text: "leaf1 exports 65101:10010; FRR on leaf2 still imports it, because it matches automatic RTs on the VNI part only"
    correct: true
    why: "The values differ, but FRR ignores the AS part of automatic RTs on import. The lab sets 65500:10010 so every vendor matches."
  - text: "The automatic RDs collide"
    why: "RDs use each leaf's router ID, so they're unique; import is decided by the RT, not the RD."
  - text: "The spines filter Type 3 routes by default"
    why: "Route reflectors pass EVPN routes on without filtering on RTs."
```
<!-- /only -->

## Summary

- A stretched LAN has to deliver broadcasts to every leaf that belongs to it, and routers in between don't pass a broadcast on.
- With ingress replication the sending leaf makes one unicast copy per remote leaf. The spines keep no multicast state, but the sender pays for every copy.
- Route Type 3 builds the flood list by itself. It names no host; it only says that a leaf is there and carries this LAN.
- The Route Distinguisher keeps routes from different leaves distinct. The Route Target decides who imports them.
- The route also says how to send flooded frames: by ingress replication, over VXLAN, with the VNI in a field named after MPLS.
<!-- only: frr -->
- FRR builds automatic Route Targets from each leaf's own AS number, so they differ from leaf to leaf. This lab sets one shared value, which matches on every platform.
<!-- /only -->
- You enabled EVPN on one leaf only. It advertised its Type 3 route at once, and the spine held it with the leaf's VTEP address as next hop.
<!-- only: srl -->
- The other leaf has not enabled EVPN yet, so the first leaf's flood list stays empty. A leaf whose import Route Target doesn't match would not store the route either.
<!-- /only -->
<!-- only: frr -->
- The other leaf held the route in BGP but didn't import it, because it doesn't run EVPN for the VNI yet. So the first leaf's flood list stayed empty too.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| BUM traffic | Broadcast, unknown unicast and multicast frames, which have no single destination VTEP | BUM traffic and ingress replication |
<!-- only: srl -->
| Ingress replication | The sending leaf makes one unicast copy for every remote VTEP | BUM traffic and ingress replication |
| Route Type 3 (Inclusive Multicast Ethernet Tag, IMET) | The route with which a leaf says it takes part in a LAN and wants its flooded frames | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- /only -->
<!-- only: frr -->
| Ingress replication | The sending leaf makes one unicast copy for every remote VTEP; FRR calls it head-end replication | BUM traffic and ingress replication |
| Route Type 3 (IMET) | The route with which a leaf says it takes part in a LAN and wants its flooded frames | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- /only -->
| Route Distinguisher (RD) | An 8-byte prefix that keeps routes from different leaves distinct | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- only: srl -->
| Route Target (RT) | A community that controls which instances import a route | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
| Provider Multicast Service Interface (PMSI) Tunnel Attribute | The attribute that says how to send flooded traffic, and with which VNI | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- /only -->
<!-- only: frr -->
| Route Target (RT) | A community that controls which leaves import a route | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
| PMSI Tunnel Attribute | The attribute that says how to send flooded traffic, and with which VNI | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- /only -->
| Encapsulation community | The community that tells the receiver to use VXLAN | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- only: srl -->
| Originating Router IP | The address of the leaf that sent the Type 3 route, and part of the route's key | EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT |
<!-- /only -->
<!-- only: frr -->
| Automatic Route Target | The value FRR builds from the router's own AS number and the VNI | Turning EVPN on in FRR: advertise-all-vni and per-VNI Route Targets |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-evpn-vxlan-l2-route-type-3-imet
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-evpn-vxlan-l2-route-type-3-imet-frr
```
<!-- /only -->

## Security lens

- Under ingress replication, a broadcast storm from a compromised host on `leaf1` is multiplied by the number of remote VTEPs in the Type 3 flood list. That amplifies the traffic across the underlay.
<!-- only: srl -->
- A misconfigured Route Target (`import-rt` / `export-rt`) can accidentally merge two separate tenants' broadcast domains across the fabric.
- Notice it: `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` lists an unexpected remote VTEP, or `show network-instance default protocols bgp routes evpn route-type 3 summary` shows an unfamiliar originator.
- Stop it: apply storm-control rate limits on host access ports, enable EVPN ARP suppression so leaves answer known ARP requests locally, and generate Route Targets from automation templates rather than manual typing.
<!-- /only -->
<!-- only: frr -->
- A misconfigured Route Target (import or export) can accidentally merge two separate tenants' broadcast domains across the fabric.
- Notice it: `show evpn vni 10010` lists an unexpected remote VTEP, or `show bgp l2vpn evpn route type multicast` shows an unfamiliar originator.
- Stop it: apply storm-control rate limits on host access ports. Enable EVPN ARP suppression (`neigh_suppress` on the VXLAN bridge port), so leaves answer known ARP requests locally. Generate Route Targets from automation templates rather than typing them by hand.
<!-- /only -->

## Further consideration

1. At 10 leaves ingress replication makes 9 copies per broadcast; at 400 leaves in one shared Layer 2 segment it makes 399 copies on one uplink. When would you switch to underlay multicast for BUM traffic, and what makes ingress replication plus ARP suppression good enough until then?
<!-- only: srl -->
2. Every `mac-vrf` uses both a Route Distinguisher (`10.255.0.11:10`) and a Route Target (`target:65500:10010`). What breaks at the spine Route Reflector if `leaf1` and `leaf2` accidentally share the *same* RD?
<!-- /only -->
<!-- only: frr -->
2. Every VNI uses both a Route Distinguisher (`10.255.0.11:2`) and a Route Target (`65500:10010`). What breaks at the spine Route Reflector if `leaf1` and `leaf2` accidentally share the *same* RD?
3. If you had left the Route Targets automatic, which RT would `leaf1` export and `leaf2` import, and what would `show evpn vni 10010` on each leaf show after the next lab?
<!-- /only -->

## Reference

- [RFC 7432 §7.3 & §7.9](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.3): EVPN Route Type 3 (IMET) and Route Distinguisher / Route Target semantics
<!-- only: srl -->
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): VXLAN encapsulation extended community (Tunnel Type 8) and ingress replication
<!-- /only -->
<!-- only: frr -->
- [RFC 8365](https://www.rfc-editor.org/rfc/rfc8365.html): A Network Virtualization Overlay Solution Using Ethernet VPN (EVPN). §5.1.3: VXLAN encapsulation extended community (Tunnel Type 8) and ingress replication; §5.1.2.1: auto-derived RT format (2-octet AS only)
<!-- /only -->
- [RFC 9012 §4.1](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.1): the BGP Encapsulation Extended Community; [§3.2.1](https://www.rfc-editor.org/rfc/rfc9012.html#section-3.2.1): VXLAN as Tunnel Type 8
<!-- only: srl -->
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): `bgp-evpn` and `bgp-vpn` syntax
- [RFC 4456 §8](https://www.rfc-editor.org/rfc/rfc4456.html#section-8): ORIGINATOR_ID and CLUSTER_LIST added by a route reflector
<!-- /only -->
<!-- only: frr -->
- [FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html): `advertise-all-vni`
<!-- /only -->
- [RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514.html#section-5): BGP Encodings and Procedures for Multicast in MPLS/BGP IP VPNs (the PMSI Tunnel attribute layout, Going deeper fold)
- [RFC 7348 §4.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.2): VXLAN broadcast over an IP multicast group per VNI
- [RFC 7432 §11](https://www.rfc-editor.org/rfc/rfc7432.html#section-11): every leaf must advertise the Type 3 route
- [RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1): Optimized Ingress Replication Solution for EVPN (May 2024): ingress replication against multicast trees, when each fits, and a flood list built from next hops
- [RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1) and [§4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): BGP/MPLS IP Virtual Private Networks (VPNs) (E. Rosen and Y. Rekhter, February 2006): the separate jobs of the RD and the RT
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): why the VNI travels in the MPLS label field, and why the encapsulation community is needed
- [RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514.html#section-5): the meaning of the Tunnel Identifier for ingress replication
<!-- only: srl -->
- [Nokia SR Linux 25.10, VPN Services Guide, "VXLAN v4"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html): ingress replication is the only method for VXLAN, and tunnel endpoints come from the EVPN route next hops
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): the Type 3 route is advertised once EVPN is enabled, and the derived RD and RT
- [Nokia SR Linux 25.10, VPN Services Guide, "Layer 2 services infrastructure"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/layer-2-services-infrastructure.html): storm control and its default threshold
- Live output from this lab (Dec 2026): captures on `spine1:e1-1` and `leaf2:e1-1`, `show` output on `spine1`, `leaf1` and `leaf2`
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): SR Linux derives its RD from the system address and EVI
- Live output from this lab (Dec 2026): `leaf2` with import RT `65500:99999`, `show bgp l2vpn evpn route type multicast`, `show bgp vni 10010` and `show evpn vni 10010`
- [FRR 10.4 source, bgpd/bgp_evpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c): `form_auto_rt` builds `<AS>:<VNI>`; `map_vni_to_rt` and `mask_ecom_global_admin` match automatic RTs on the local-admin (VNI) part only; the flooding method and the flood address taken from a Type 3 route
- [FRR 10.4 source, bgpd/bgp_evpn_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn_vty.c): the `autort rfc8365-compatible` command, and the per-VNI `rd` and `route-target` commands
<!-- /only -->
