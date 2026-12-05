# VXLAN encapsulation and EVPN Layer 2

A routed Clos underlay eliminates Spanning Tree Protocol (STP) and unlocks full Equal-Cost Multi-Path (ECMP) bandwidth, but it introduces a new constraint: every rack is now a separate Layer 3 (L3) subnet. Many data center workloads—clustered databases, live virtual machine migrations, and multi-rack tenant Local Area Networks (LANs)—still require two servers in different racks to share one Layer 2 (L2) broadcast domain. **Virtual Extensible LAN (VXLAN)** provides the data-plane tunnel, and **Ethernet Virtual Private Network (EVPN)** provides the control plane that tells switches where every host lives.

## Separating the overlay from the underlay

An **overlay** stretches virtual networks on top of an existing Internet Protocol (IP) fabric without asking the spines to learn a single server Media Access Control (MAC) address or tenant subnet.

Think of sending a sealed letter inside a courier pouch. The server writes an ordinary Ethernet frame addressed to another server. The ingress leaf—acting as a **VXLAN Tunnel Endpoint (VTEP)**—drops that entire frame inside an outer User Datagram Protocol (UDP) and IP packet addressed from its own loopback (`10.255.0.11`) to the remote leaf's loopback (`10.255.0.12`). The spines read only the outer IP addresses and route the pouch at line rate. The egress leaf opens the pouch and delivers the untouched Ethernet frame to the destination server.

Because the spines stay completely stateless with respect to tenants, you can add thousands of virtual networks without touching a single spine configuration.

## The VXLAN packet format

Classic Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) tags are 12 bits wide (at most 4,094 segments) and cannot cross Layer 3 boundaries. **VXLAN** (Request for Comments (RFC) 7348 §5) solves both limits by adding a 50-byte encapsulation wrapper around the original Ethernet frame:

```mermaid
block-beta
  columns 5
  OE["Outer Eth<br/>14 B"] OI["Outer IPv4<br/>20 B<br/>VTEP→VTEP"] OU["Outer UDP<br/>8 B<br/>dst 4789"] VX["VXLAN<br/>8 B<br/>I=1 · VNI"] IN["Inner L2 Frame<br/>src/dst MAC + payload"]
```

```figure
type: header
title: VXLAN header (RFC 7348 §5), carrying VNI 10010
fields:
  - {name: Reserved flags, short: R, bits: 4, about: "Reserved flag bits, sent as zero"}
  - {name: I flag, short: I, bits: 1, value: 1, about: "Set to 1 when the VNI field is valid"}
  - {name: Reserved flag bits, short: R, bits: 3, about: "Reserved flag bits, sent as zero"}
  - {name: Reserved, bits: 24, about: "Reserved, sent as zero"}
  - {name: VXLAN Network Identifier, short: VNI, bits: 24, value: 10010, highlight: true, about: "Which Layer 2 segment the inner frame belongs to"}
  - {name: Reserved bits, short: R, bits: 8, about: "Reserved, sent as zero"}
```

Every field in the wrapper has a specific job:

- **Outer Ethernet (14 bytes):** Hop-by-hop framing between the leaf and its directly attached spine, rewritten at every Layer 3 hop.
- **Outer IPv4 (20 bytes):** Source IP is the ingress VTEP loopback (`10.255.0.11`); destination IP is the egress VTEP loopback (`10.255.0.12`).
- **Outer UDP (8 bytes):** Destination port is always **4789** (IANA-assigned for VXLAN, RFC 7348 §5). The **source port** is *not* fixed: the ingress VTEP hashes the inner frame's headers (inner MACs, IPs, and ports) into an ephemeral port (typically `49152–65535`). Because spines hash the outer 5-tuple for ECMP, varying the outer UDP source port spreads different server flows inside the *same* VXLAN tunnel evenly across every spine.
- **VXLAN header (8 bytes):** One byte of flags where bit 4 (0-indexed from most significant bit, value `0x08`) is the **`I` flag**, always set to `1` to mark a valid VNI; three reserved zero bytes; the **24-bit VXLAN Network Identifier (VNI)** supporting up to 16,777,216 isolated segments (for example, VNI `10010`); and one trailing reserved zero byte.

### MTU overhead

Adding 14 + 20 + 8 + 8 = **50 bytes** (or 54 bytes if the outer link carries an 802.1Q tag, and 70 bytes over IPv6) means a standard 1,500-byte server frame becomes a 1,550-byte outer packet. RFC 7348 §4.3 states that VTEPs MUST NOT fragment VXLAN packets; spines drop oversized frames if the underlay Maximum Transmission Unit (MTU) is left at 1,500 bytes. Production fabrics therefore configure jumbo frames (9,000–9,216 bytes) on all leaf-spine underlay links.

## Why EVPN replaced flood-and-learn VXLAN

RFC 7348 originally described VXLAN with no control plane at all: leaves discovered remote MAC addresses by flooding unknown unicast and broadcast frames over underlay IP multicast groups and learning source MACs from the outer IP header of incoming VXLAN packets. That approach had three major drawbacks: it required running Protocol Independent Multicast (PIM) across the entire underlay, it flooded every unknown destination across the fabric, and it offered no loop-free active-active multihoming.

**Border Gateway Protocol (BGP) EVPN** (RFC 7432 and RFC 8365) replaces data-plane flood-and-learn with a **Multiprotocol BGP (MP-BGP)** control plane using **Address Family Identifier (AFI) 25 (Layer 2 Virtual Private Network (L2VPN))** and **Subsequent Address Family Identifier (SAFI) 70 (EVPN)**. Instead of flooding frames to find a host, each leaf learns local host MACs on its access ports and advertises them in BGP `UPDATE` messages. Every remote leaf installs the MAC-to-VTEP mapping before the first packet even leaves the remote server.

### Underlay vs overlay BGP sessions

In a Clos fabric, leaves commonly run **eBGP** on the `/31` links strictly for `ipv4-unicast` underlay loopbacks, and **Internal BGP (iBGP)** between `system0` loopbacks strictly for `evpn`, with the spines acting as **Route Reflectors (RRs)**.

Loopback iBGP with spine Route Reflectors has two advantages. First, a Route Reflector reflects EVPN routes **without rewriting the BGP next hop**, so `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`—the exact VTEP loopback needed for VXLAN encapsulation. Second, because loopbacks are reachable over both spines via ECMP, losing one spine link never drops the EVPN control-plane session.

## MAC-VRFs, EVIs, Route Distinguishers, and Route Targets

EVPN borrows the multi-tenant machinery of Multiprotocol Label Switching (MPLS) Layer 3 VPNs (RFC 4364) and applies it to Layer 2 bridge domains (RFC 7432 §6, §7.9):

- **MAC-VRF:** A per-tenant Layer 2 forwarding table (bridge domain) on a leaf, isolating one tenant's MAC addresses and broadcasts from every other tenant.
- **Ethernet VPN Instance (EVI):** The logical EVPN service spanning all leaves that participate in a tenant's Layer 2 segment (for example, `evi 10` for `tenant-a`).
- **Route Distinguisher (RD):** An 8-byte value prepended to every EVPN route to make identical MAC addresses or prefixes from different leaves unique in BGP (Type 1 format `<vtep-ip>:<evi>`, such as `10.255.0.11:10` on `leaf1` and `10.255.0.12:10` on `leaf2`). If two leaves accidentally shared the same RD, a spine Route Reflector would treat their announcements as competing paths for one route and hide one of them.
- **Route Target (RT):** An 8-byte BGP Extended Community (such as `target:65500:10010`) that controls **import and export**. A leaf tags its outgoing EVPN routes with its `export-rt`, and imports any incoming EVPN route whose RT matches a local MAC-VRF's `import-rt`.
- **BGP Encapsulation Extended Community:** Carries **Tunnel Type 8 (VXLAN)** (RFC 8365 §5.1.1, RFC 9012) so remote leaves know to encapsulate traffic in VXLAN rather than MPLS.

## Route Type 3 and ingress replication

Even with a control plane, some Layer 2 frames have no single destination MAC: **Broadcast, Unknown Unicast, and Multicast (BUM)** traffic, such as an initial Address Resolution Protocol (ARP) request (`ff:ff:ff:ff:ff:ff`). Without underlay multicast, a leaf uses **ingress replication** (head-end replication): it sends one unicast VXLAN copy of the BUM frame to each remote VTEP that hosts the same VNI.

Leaves discover that flood list automatically via **EVPN Route Type 3 — Inclusive Multicast Ethernet Tag (IMET)** (RFC 7432 §7.3, RFC 8365 §5.1). As soon as a MAC-VRF binds to BGP EVPN—even with zero hosts connected—the leaf originates a Type 3 route containing:

- **Route Distinguisher:** `10.255.0.11:10`
- **Ethernet Tag ID:** `0` (for VLAN-based service)
- **Originating Router's IP Address:** `10.255.0.11` (the VTEP loopback)
- **Provider Multicast Service Interface (PMSI) Tunnel Attribute:** Tunnel Type `6` (Ingress Replication), carrying VNI `10010` in the 24-bit label field and tunnel endpoint `10.255.0.11`.

```mermaid
sequenceDiagram
  participant L1 as leaf1 (10.255.0.11)
  participant S1 as spine1 (RR)
  participant L2 as leaf2 (10.255.0.12)
  L1->>S1: Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L2: Reflect Type 3 IMET (NH 10.255.0.11)
  L2->>S1: Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L1: Reflect Type 3 IMET (NH 10.255.0.12)
  Note over L1,L2: Both leaves add each other to VNI 10010 flood list
```

```figure
type: header
title: EVPN Route Type 3, Inclusive Multicast Ethernet Tag (RFC 7432 §7.3), from leaf1
fields:
  - {name: Route Type, bits: 8, value: 3, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 17, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:10", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Address Length, bytes: 1, value: 32, about: "Length in bits of the address that follows (32 for IPv4)"}
  - {name: Originating Router IP Address, short: Originating Router IP, bytes: 4, value: "10.255.0.11", highlight: true, about: "The leaf's VXLAN tunnel endpoint (VTEP) address; remote leaves add it to their flood list"}
```

When `leaf1` and `leaf2` both import `target:65500:10010`, each adds the other's VTEP address to its VXLAN multicast-destination (flood) list. Now `h1`'s ARP broadcast reaches `h2` across the routed fabric.

## Route Type 2 (MAC/IP) and unicast forwarding

When `h1` sends that ARP request on `leaf1`, `leaf1` learns `h1`'s MAC address locally (`type: learnt`, subject to normal local MAC ageing such as 300 seconds) and immediately originates an **EVPN Route Type 2 — MAC/IP Advertisement Route** (RFC 7432 §7.2):

- **Route Distinguisher:** `10.255.0.11:10`
- **Ethernet Segment Identifier (ESI):** `00:00:00:00:00:00:00:00:00:00` (all zeros for a single-homed host)
- **MAC Address:** `h1`'s 48-bit MAC
- **IP Address (optional):** `192.168.10.10` (included when ARP or Neighbor Discovery (ND) snooping is active)
- **MPLS Label1 field:** carries the 24-bit L2 VNI `10010` (RFC 8365 §5.1)
- **BGP Next Hop:** `10.255.0.11` (VTEP loopback)

```figure
type: header
title: EVPN Route Type 2, MAC/IP Advertisement (RFC 7432 §7.2), from leaf1 for h1
fields:
  - {name: Route Type, bits: 8, value: 2, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:10", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: MAC Address Length, bytes: 1, value: 48, about: "Length in bits of the MAC address that follows"}
  - {name: MAC Address, bytes: 6, highlight: true, about: "The host MAC address being advertised"}
  - {name: IP Address Length, bytes: 1, about: "Length in bits of the IP address that follows: 0, 32 (IPv4) or 128 (IPv6)"}
  - {name: IP Address, bytes: "0-16", value: "192.168.10.10", about: "Optional host IP address: absent, 4 bytes (IPv4) or 16 bytes (IPv6)"}
  - {name: MPLS Label1, bytes: 3, value: 10010, highlight: true, about: "Carries the Layer 2 VNI of the MAC-VRF in EVPN over VXLAN"}
  - {name: MPLS Label2, bytes: "0-3", about: "Optional second label, used for Layer 3 (routed) forwarding"}
```

`leaf2` imports this Route Type 2 into `tenant-a`'s MAC table with `type: evpn`, destination `vxlan1.10 → vtep 10.255.0.11, vni 10010`, and **`Aging: N/A`**. Remote EVPN MAC entries never age out locally; they stay installed until the owning leaf withdraws the BGP route. When `h2` answers the ARP, `leaf2` advertises `h2`'s MAC in Route Type 2 back to `leaf1`. Every subsequent frame between `h1` and `h2` travels as pure **unicast VXLAN** with zero flooding.

### MAC mobility, duplication detection, and ARP suppression

When a virtual machine live-migrates from `leaf1` to `leaf2` keeping the same MAC address, `leaf2` already holds `leaf1`'s Type 2 route. To break the tie cleanly, `leaf2` advertises a new Type 2 route with the **MAC Mobility Extended Community** (RFC 7432 §15) carrying a **sequence number incremented by 1** (from `0` to `1`). Every leaf prefers the higher sequence number, and `leaf1` withdraws its stale route.

If a misconfiguration or spoofed MAC causes the same MAC to bounce between `leaf1` and `leaf2` repeatedly (typically 5 moves within 180 seconds, RFC 7432 §15.1), **MAC duplication detection** freezes the MAC and stops advertising it so control-plane churn cannot overwhelm the fabric.

Finally, when leaves advertise both MAC and IP in Route Type 2, **ARP suppression** (RFC 7432 §10) lets a leaf answer local ARP requests directly from its EVPN proxy-ARP cache without flooding the broadcast across the fabric at all.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Local host MAC is `learnt`, but remote host MAC never appears and pings fail | Route Target mismatch (`export-rt` / `import-rt`) or `bgp-evpn` not enabled on one leaf | VXLAN flood list (`multicast-destinations`) and EVPN Route Type 3 table |
| Flood list contains the remote VTEP, but VXLAN packets are dropped on the remote leaf | VNI mismatch (`10010` vs `10011`) between the two leaves | `vxlan-interface` ingress VNI vs egress VNI in Route Type 3 / Type 2 |
| Small pings work across VXLAN, but large Transmission Control Protocol (TCP) transfers stall | Underlay MTU left at 1,500 bytes (cannot fit 50-byte VXLAN wrapper) | Underlay interface MTU and `ping -M do -s 1472` |
| Same MAC bounces between `learnt` and `evpn` on two leaves | Spoofed MAC, Layer 2 loop outside the fabric, or missing ESI on a dual-homed host | MAC table entries and EVPN Route Type 2 sequence numbers |

## Check your understanding

1. A server sends a 1,500-byte IPv4 packet inside an Ethernet frame (1,514 bytes without Frame Check Sequence (FCS)). How big is the outer IPv4 packet on a leaf-spine link after VXLAN encapsulation, and why must the underlay MTU be higher than 1,500 bytes?

   <details class="deeper"><summary>Answer</summary>

   The VXLAN wrapper adds 50 bytes total (14 outer Ethernet + 20 outer IPv4 + 8 UDP + 8 VXLAN), making the outer IPv4 packet 1,550 bytes (1,564 bytes including the outer Ethernet header). Because VTEPs do not fragment VXLAN packets, a 1,500-byte underlay drops full-sized server frames.

   </details>

2. Why does the ingress VTEP hash the inner frame to choose a dynamic outer UDP source port while keeping the destination port fixed at `4789`?

   <details class="deeper"><summary>Answer</summary>

   Spines hash the outer 5-tuple (outer IPs, UDP protocol, outer source and destination ports) for ECMP. Since all traffic between `leaf1` and `leaf2` shares the same outer IPs and destination port `4789`, varying the outer source port per inner flow is what spreads traffic evenly across every spine.

   </details>

3. What happens on `leaf1` if `leaf1` and `leaf2` both configure `evi 10` and `vni 10010`, but `leaf1` uses `target:65500:10010` while `leaf2` uses `target:65500:10020`?

   <details class="deeper"><summary>Answer</summary>

   Neither leaf imports the other's Route Type 3 (IMET) or Route Type 2 (MAC/IP) routes. `leaf1`'s VXLAN flood list stays empty, ARP broadcasts never cross the fabric, and `h1` cannot reach `h2`.

   </details>

4. Why do remote EVPN MAC entries display `Aging: N/A` in a leaf's bridge table?

   <details class="deeper"><summary>Answer</summary>

   Because remote MACs are controlled by BGP EVPN, not data-plane timers. Only the locally attached leaf ages out a silent host; when it does, it sends a BGP Route Type 2 withdrawal to remove the entry everywhere else.

   </details>

## Where you'll see this

- `dc-evpn-vxlan-l2-evpn-overlay`: bringing up loopback iBGP EVPN (`AFI 25 / SAFI 70`) sessions to spine Route Reflectors.
- `dc-evpn-vxlan-l2-vxlan-mac-vrf`: building `vxlan1.10` (VNI `10010`) and `mac-vrf tenant-a`.
- `dc-evpn-vxlan-l2-route-type-3-imet`: originating EVPN Route Type 3 (IMET) and inspecting the RD and Route Target.
- `dc-evpn-vxlan-l2-route-type-2-forwarding`: populating the flood list, watching Route Type 2 MAC advertisements, and capturing VXLAN UDP/4789 packets.
- `dc-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
