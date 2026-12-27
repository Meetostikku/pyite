# Route Type 3 (IMET) and ingress replication

## Before you start

- `dc-evpn-vxlan-l2-vxlan-mac-vrf`: Virtual Extensible LAN (VXLAN) tunnel interfaces and the `tenant-a` Media Access Control Virtual Routing and Forwarding (MAC-VRF) instance.

## Scenario

Both `leaf1` and `leaf2` now have `mac-vrf tenant-a` and `vxlan1.10` up. Together they make a Local Area Network (LAN) stretched over VXLAN, with VXLAN Network Identifier (VNI) `10010`. Yet `leaf1` still has an empty flood list and cannot reach `leaf2`.

Before a server's Address Resolution Protocol (ARP) broadcast can cross the fabric, each VXLAN Tunnel Endpoint (VTEP) must discover which remote VTEPs share VNI `10010`. In this lab you wire `tenant-a` on `leaf1` into Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN), as Ethernet VPN Instance (EVI) `10`. Then you watch Route Type 3 advertise itself.

| Node | Role | VTEP address | EVI | Route Target (RT) |
|------|------|---------|-----|-------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `10` | `target:65500:10010` |
| `spine1` | Spine / EVPN Route Reflector (RR) | `10.255.0.1` | — | Reflects EVPN routes |

## Concepts for this lab

Both leaves have `mac-vrf tenant-a` and `vxlan1.10` ready (`dc-reading-vxlan-evpn-l2` explains the full VXLAN and EVPN Layer 2 stack). Here you connect the bridge domain to BGP EVPN so **Route Type 3** can build the **ingress-replication** flood list.

### BUM traffic and ingress replication

When `h1` (`192.168.10.10`) first tries to reach `h2` (`192.168.10.20`), it broadcasts an ARP request (`ff:ff:ff:ff:ff:ff`). **Broadcast, Unknown Unicast, and Multicast (BUM)** frames have no single destination VTEP. So how does `leaf1` deliver them?

This Layer 3 (L3) underlay runs no Protocol Independent Multicast (PIM) or other Internet Protocol (IP) multicast routing on the spines. So `leaf1` uses **ingress replication**, also called head-end replication. It looks up `tenant-a`'s flood list of remote VTEPs. Then it makes one unicast VXLAN copy for every remote VTEP in VNI `10010`. Here the one copy has outer destination `10.255.0.12`, User Datagram Protocol (UDP) port `4789` and VNI `10010`.

Ingress replication costs the sending leaf some bandwidth, but it keeps the underlay much simpler. Every spine forwards plain unicast IPv4 packets and holds no multicast state. And once leaves learn each other's hosts' MAC addresses through EVPN Route Type 2, almost all later traffic travels as single-copy unicast.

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

### EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT

You could type a static list of remote VTEPs on every leaf. BGP EVPN does it for you with **Route Type 3, Inclusive Multicast Ethernet Tag (IMET)** (Request for Comments (RFC) 7432 §7.3, RFC 8365 §5.1.3). As soon as `bgp-evpn` and `bgp-vpn` attach to `tenant-a`, `leaf1` originates a Type 3 route. It carries two key fields:

- the **Originating Router IP address**, `10.255.0.11`;
- the **Ethernet Tag ID**, `0` for a VLAN-based service.

Two BGP identifiers keep multi-tenant EVPN routes distinct and properly scoped:

- The **Route Distinguisher** is auto-derived here as `10.255.0.11:10`, that is `<vtep-ip>:<evi>` (RFC 7432 §7.9). It puts a unique 8-byte prefix in front of the Network Layer Reachability Information (NLRI). So `leaf1`'s and `leaf2`'s Type 3 routes never collide at the spine Route Reflector.
- The **Route Target** extended community, `target:65500:10010`, controls membership. Any remote MAC-VRF with a matching `import-rt` imports the route and adds `10.255.0.11` to its flood list.

Two more BGP attributes tell remote leaves *how* to encapsulate BUM frames:

- The **Provider Multicast Service Interface (PMSI) Tunnel Attribute** carries tunnel type `6` (**Ingress Replication**). It encodes VNI `10010` in its Multiprotocol Label Switching (MPLS) label field (RFC 8365 §5.1.3).
- The **BGP Encapsulation Extended Community** carries Tunnel Type `8`, `VXLAN` (RFC 8365 §5.1.3, RFC 9012).

For troubleshooting, it helps to know how RD and RT fail.

- **An RD collision** bites when two leaves advertise routes that are otherwise identical, such as the same MAC in a Type 2 route or the same prefix in a Type 5 route. With equal RDs, the spine Route Reflector sees one route with two paths. It reflects only the best one, which hides the other leaf. A Type 3 route is safer: the Originating Router IP is part of its key. So two leaves' Type 3 routes stay distinct even with equal RDs.
- **An RT mismatch** happens when `import-rt` on a remote leaf does not match `export-rt`. The Type 3 route still arrives at the leaf, but SR Linux does not store it. The BGP neighbor shows `Received routes : None` (measured below), so the route never enters `multicast-destinations`.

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

The RT mismatch, as it happened in a run of this lab with `leaf2`'s `import-rt` set to the wrong value, then fixed:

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

<details class="deeper"><summary>Going deeper: the life of a Type 3 route, and what ingress replication costs</summary>

**What makes a Type 3 route unique.** Its key is the RD, the Ethernet Tag and the Originating Router's IP address (RFC 7432 §7.3). So each leaf sends exactly one per EVPN instance, and because the originating address is in the key, the reflector keeps every leaf's route side by side.

**When it appears and disappears.** A leaf originates the route when the VNI comes up with EVPN enabled, whether or not any host is attached, and withdraws it when the VNI is removed or EVPN is turned off for it. The flood list on every other leaf follows: a withdrawal removes that VTEP from `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` within the time BGP takes to propagate one message.

**The PMSI Tunnel attribute** (RFC 6514 §5) travels with it and says how to send flooded traffic:

| Field | Size | In leaf1's route |
|---|---|---|
| Flags | 1 byte | 0 |
| Tunnel Type | 1 byte | 6, Ingress Replication |
| MPLS Label | 3 bytes | 10010, the VNI to stamp on the copies (RFC 8365 §5.1.3) |
| Tunnel Identifier | 4 bytes | `10.255.0.11`, the address to send the copies to |

The Originating Router's IP and the Tunnel Identifier are the same address here. They can differ: some designs advertise a shared "anycast" VTEP address for a pair of leaves, and the Tunnel Identifier then says where copies really go.

**The cost.** Ingress replication makes the *sending* leaf do all the copying. One ARP broadcast in a VNI stretched over *N* leaves costs *N − 1* packets on the sender's uplinks. A storm of 10,000 broadcasts a second in a VNI on 100 leaves becomes almost a million packets a second leaving one leaf, which is why leaves rate-limit BUM traffic on access ports (storm control) and why ARP suppression, which answers ARP locally from EVPN-learned addresses, matters more as fabrics grow.

</details>

### Reading the `show` output in this lab

In `show network-instance default protocols bgp routes evpn route-type 3 summary` on `spine1`:

| Column | Meaning |
|---|---|
| `Status` (`*>`) | `*` valid next hop; `>` best path selected for reflection |
| `Route-distinguisher` | `10.255.0.11:10` — auto-derived `<system0>:<evi>` uniquely identifying `leaf1`'s EVI `10` |
| `Tag-ID` | Ethernet Tag ID (`0` for VLAN-based service) |
| `Originator-IP` | VTEP loopback (`10.255.0.11`) that remote leaves will replicate BUM frames toward |
| `neighbor` / `Next-Hop` | The BGP peer that sent the route and the VTEP IP preserved by the Route Reflector |

## How Route Type 3 builds the flood list

Because Route Type 3 advertises VTEP membership in VNI `10010`, `leaf1` originates it the moment `bgp-evpn` is enabled—even before any host sends a single frame.

```mermaid
sequenceDiagram
  participant L1 as leaf1 (10.255.0.11)
  participant S1 as spine1 (EVPN RR)
  participant L2 as leaf2 (10.255.0.12)
  L1->>S1: EVPN Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L2: Reflect Type 3 IMET (next-hop 10.255.0.11)
  Note over L2: Wait until tenant-a imports RT 65500:10010
```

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

**Predict.** Once you bind `bgp-evpn` and `bgp-vpn` to `tenant-a` on `leaf1` *only* (leaving `leaf2` unconfigured), will `spine1` hold `leaf1`'s Type 3 IMET route? Will `leaf1`'s VXLAN flood list already contain `10.255.0.12`?

Before you commit Task 1, open this live card on `leaf1`'s uplink:

```show
title: BGP on leaf1's uplink to spine1
text: Live. Keep this card active while you commit Task 1 on leaf1, and count the EVPN UPDATEs from 10.255.0.11. The measured section below reads them byte by byte.
live: {link: "leaf1:e1-1", filter: "tcp port 179", label: "leaf1–spine1", color: "#1c7ed6"}
```

**Task 1.** On `leaf1` only, attach two protocols to `network-instance tenant-a`:

- `bgp-evpn`, with `evi 10` and `vxlan-interface vxlan1.10`;
- `bgp-vpn`, with `export-rt` and `import-rt` both set to `target:65500:10010`.

```on:leaf1
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.10
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 10
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:10010
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:10010
commit now
```

Inspect `spine1`'s EVPN Type 3 table—`leaf1` (`10.255.0.11`) advertised its IMET route right away, even with zero host traffic:

```on:spine1
show network-instance default protocols bgp routes evpn route-type 3 summary
```

```vendors
eos:
  cmd: show bgp evpn route-type imet
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
Type 3 Inclusive Multicast Ethernet Tag Routes
| Status | Route-distinguisher | Tag-ID | Originator-IP | neighbor    | Next-Hop    |
| *>     | 10.255.0.11:10      | 0      | 10.255.0.11   | 10.255.0.11 | 10.255.0.11 |
```

### Measured: the UPDATE on the wire

In this lab's run (Dec 2026), `leaf1` sent its routes to `spine1` 2.6 s after the commit, in two UPDATE messages. The first was a Type 2 route for `h1`'s MAC address `aa:c1:ab:20:71:dc`, which `leaf1` had already learned on `ethernet-1/3.0`. Type 2 is the subject of the next lab. The second UPDATE, 100 bytes, was the Type 3. It starts with Address Family Identifier (AFI) 25 (L2VPN, Layer 2 Virtual Private Network), Subsequent Address Family Identifier (SAFI) 70 (EVPN) and next hop `0aff000b`. After those come the route's bytes:

```text
03 11 | 0001 0aff000b 000a | 00000000 | 20 | 0aff000b
```

That is Route Type 3, length 17, an RD of type 1 (`10.255.0.11:10`), Ethernet Tag 0, an address length of 32 bits and the Originating Router's IP, field for field as in the figure above. The attributes that followed:

| Attribute | Bytes | Meaning |
|---|---|---|
| Extended Community | `0002 ffdc 0000271a` | Route Target `65500:10010` (`0xffdc` = 65500, `0x271a` = 10010) |
| Extended Community | `030c 0000 0000 0008` | Encapsulation, Tunnel Type 8, VXLAN (RFC 9012) |
| PMSI Tunnel (type 22) | `00 06 00271a 0aff000b` | Flags 0, Tunnel Type 6 Ingress Replication, VNI 10010, endpoint `10.255.0.11` |

tcpdump prints that PMSI label as `MPLS Label 625`. It reads the 3 bytes as an MPLS label, which is only the top 20 bits, and `0x00271` is 625. RFC 8365 §5.1.3 puts the whole 24-bit VNI in that field, so `0x00271a` is 10010.

`spine1` passed it to `leaf2` 4.6 s later. It added two attributes for reflection: `Originator ID 10.255.0.11` and `Cluster List 10.255.0.1` (RFC 4456 §8). The next hop was still `10.255.0.11`.

A capture on `leaf2:e1-1` shows it arriving, yet `leaf2` keeps nothing. Its Type 3 table is empty. `show network-instance default protocols bgp neighbor 10.255.0.1 detail` on `leaf2` counts `Updates` received, but `Received routes : None`. With no network-instance importing `target:65500:10010`, `leaf2` does not store the route. On `leaf1`, `show tunnel-interface vxlan1 vxlan-interface 10 bridge-table multicast-destinations destination` reports `0 multicast-destinations`.

### What happened

Enabling `bgp-evpn` made `leaf1` derive its RD `10.255.0.11:10` from its loopback and `evi 10`. It then advertised a Route Type 3 IMET update, tagged with `target:65500:10010`, to both spine Route Reflectors at once. `leaf2` has not enabled `bgp-evpn` yet, so `leaf1`'s flood list is still empty. The next lab completes the pair.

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

<details class="deeper"><summary>Going deeper: auto-derived Route Distinguisher vs explicit Route Target</summary>

When `route-distinguisher` is omitted under `bgp-vpn`, SR Linux derives `<system0-ipv4>:<evi>` (`10.255.0.11:10`). That matches the RFC 7432 §7.9 Type 1 RD format, so every leaf produces a unique RD automatically. An explicit `route-target` (`target:65500:10010`) guarantees both leaves match, even when their underlay Autonomous System Numbers (ASNs) differ.

</details>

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-3-imet
```

## Security lens

- Under ingress replication, a broadcast storm from a compromised host on `leaf1` is multiplied by the number of remote VTEPs in the Type 3 flood list. That amplifies the traffic across the underlay.
- A misconfigured Route Target (`import-rt` / `export-rt`) can accidentally merge two separate tenants' broadcast domains across the fabric.
- Notice it: `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` lists an unexpected remote VTEP, or `show network-instance default protocols bgp routes evpn route-type 3 summary` shows an unfamiliar originator.
- Stop it: apply storm-control rate limits on host access ports, enable EVPN ARP suppression so leaves answer known ARP requests locally, and generate Route Targets from automation templates rather than manual typing.

## Further consideration

1. At 10 leaves ingress replication makes 9 copies per broadcast; at 400 leaves in one shared Layer 2 segment it makes 399 copies on one uplink. When do operators switch to underlay multicast for BUM traffic, and why do most designs still stick with ingress replication plus ARP suppression?
2. Every `mac-vrf` uses both a Route Distinguisher (`10.255.0.11:10`) and a Route Target (`target:65500:10010`). What breaks at the spine Route Reflector if `leaf1` and `leaf2` accidentally share the *same* RD?

## Reference

- [RFC 7432 §7.3 & §7.9](https://www.rfc-editor.org/rfc/rfc7432#section-7.3): EVPN Route Type 3 (IMET) and Route Distinguisher / Route Target semantics
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365#section-5.1.3): VXLAN encapsulation extended community (Tunnel Type 8) and ingress replication
- [RFC 9012 §3.1](https://www.rfc-editor.org/rfc/rfc9012#section-3.1): BGP Tunnel Encapsulation Attribute and Tunnel Type registry
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): `bgp-evpn` and `bgp-vpn` syntax
- [RFC 4456 §8](https://www.rfc-editor.org/rfc/rfc4456#section-8): ORIGINATOR_ID and CLUSTER_LIST added by a route reflector
- [RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514#section-5): BGP Encodings and Procedures for Multicast in MPLS/BGP IP VPNs (the PMSI Tunnel attribute layout, Going deeper fold)
- Live output from this lab (Dec 2026): captures on `spine1:e1-1` and `leaf2:e1-1`, `show` output on `spine1`, `leaf1` and `leaf2`
