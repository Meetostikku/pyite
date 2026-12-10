# EVPN Route Type 5 and inter-subnet forwarding

## Scenario

Both `leaf1` and `leaf2` now have `vxlan1.500` (Layer 3 Virtual Extensible LAN (VXLAN) Network Identifier (L3 VNI) `50000`) attached to `ip-vrf tenant-a`, yet neither leaf has advertised its connected subnet into Ethernet Virtual Private Network (EVPN) yet. In this lab you wire `ip-vrf tenant-a` into Border Gateway Protocol (BGP) EVPN to exchange **Route Type 5** prefixes and watch `h1` route to `h2` over L3 VNI `50000`.

| Node | Local subnet | L3 VNI / EVI (Ethernet VPN Instance) | Route Target |
|------|--------------|--------------|--------------|
| `leaf1` | `192.168.10.0/24` (`h1` `.10`) | `50000` / `500` | `target:65500:50000` |
| `leaf2` | `192.168.20.0/24` (`h2` `.20`) | `50000` / `500` | `target:65500:50000` |

## Concepts for this lab

Your routed L3 VNI (`vxlan1.500`, VNI `50000`) is attached to `ip-vrf tenant-a` on both leaves (`dc-reading-evpn-irb-border` covers the full symmetric Integrated Routing and Bridging (IRB) architecture). Here you enable **EVPN Route Type 5** to exchange tenant subnets across the fabric.

### EVPN Route Type 5 and the Interface-less IP-VRF model

While Route Type 2 advertises individual host Media Access Control (MAC) and `/32` Internet Protocol (IP) addresses inside a stretched Layer 2 segment, **Request for Comments (RFC) 9136** defines **EVPN Route Type 5 — IP Prefix Route** to advertise entire IP prefixes (`/24` subnets, route summaries, default routes, or external prefixes learned at border leaves) directly between IP Virtual Routing and Forwarding (IP-VRF) instances.

When you attach `bgp-evpn` (`evi 500`, `vxlan-interface vxlan1.500`) and `bgp-vpn` (`target:65500:50000`) to `ip-vrf tenant-a`, SR Linux uses the RFC 9136 §4.4.1 **Interface-less IP-VRF-to-IP-VRF** model. Each leaf exports its connected `irb0` subnet as a Route Type 5 Network Layer Reachability Information (NLRI) carrying its auto-derived **Route Distinguisher (RD)** (`10.255.0.12:500` on `leaf2`), the **IP Prefix Length and IP Prefix** (`192.168.20.0/24`), and the 24-bit **L3 VNI `50000`** encoded in the **Multiprotocol Label Switching (MPLS) Label** field.

In the Interface-less model, the NLRI's Ethernet Segment Identifier (ESI) and Gateway IP Address fields are left as all zeros because the receiving leaf needs no extra recursive overlay lookup: the BGP Next Hop (`10.255.0.12`) gives the egress VXLAN Tunnel Endpoint (VTEP) loopback, while three attached extended communities supply everything else—Route Target `target:65500:50000` (selecting `ip-vrf tenant-a`), the **Router's MAC (RMAC)** Extended Community (RFC 9135 §8.1, supplying `leaf2`'s inner destination MAC), and VXLAN Encapsulation (Tunnel Type `8`).

```show
title: One Type 5 route, everything leaf1 needs to reach a subnet
text: Simulated. leaf2 exports its connected subnet 192.168.20.0/24 from ip-vrf tenant-a.
tables:
  "leaf1: tenant-a route table":
    columns: [prefix, type, next hop]
    rows:
      - [192.168.10.0/24, local, irb0.10]
simulate:
  - caption: leaf2 sends a Type 5 route, RD 10.255.0.12:500, prefix 192.168.20.0/24, label VNI 50000, ESI and gateway IP all zeros, next hop 10.255.0.12, with RT target:65500:50000, its RMAC and the VXLAN encapsulation community.
    send: [{from: leaf2, to: spine1, label: "type 5 · 192.168.20.0/24", color: "#1c7ed6"}]
  - caption: spine1 reflects it unchanged, next hop still leaf2's VTEP.
    send: [{from: spine1, to: leaf1, label: "type 5 · NH 10.255.0.12", color: "#1c7ed6"}]
  - caption: The RT selects tenant-a, the next hop gives the outer destination address, the label gives VNI 50000, and the RMAC gives the inner destination MAC. leaf1 installs a bgp-evpn route with no further lookup.
    tables: {"leaf1: tenant-a route table": {set: [[192.168.20.0/24, bgp-evpn, "10.255.0.12 · VNI 50000"]]}}
```

```figure
type: header
title: EVPN Route Type 5, IP Prefix, IPv4 variant, from leaf2
note: "Layout from RFC 9136 §3.1."
fields:
  - {name: Route Type, bits: 8, value: 5, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 34, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:500", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Prefix Length, bytes: 1, value: 24, about: "Prefix length in bits"}
  - {name: IP Prefix, bytes: 4, value: "192.168.20.0", highlight: true, about: "The IPv4 subnet being advertised"}
  - {name: Gateway IP Address, short: Gateway IP, bytes: 4, value: "0.0.0.0", about: "Overlay next hop; all zeros in the interface-less model"}
  - {name: MPLS Label, bytes: 3, value: 50000, highlight: true, about: "Carries the Layer 3 VNI of the IP-VRF"}
```

Route Type 5 also complements Route Type 2 in larger fabrics where a subnet is stretched across multiple leaves: Type 2 `/32` host routes direct traffic straight to the exact leaf owning a known host, while the Type 5 `/24` prefix provides fallback reachability for silent hosts and summarizes non-stretched or external subnets cleanly.

Pay attention to how Time to Live (TTL) behaves across symmetric IRB when you run `traceroute` from `h1` to `h2`. `leaf1` decrements the **inner** IP TTL once during ingress routing (from `64` to `63`) and stamps a fresh **outer** IP TTL on the VXLAN header. As the packet crosses `spine1` or `spine2`, the spines decrement only the outer IP TTL and never inspect the inner packet—so the entire spine tier stays invisible to tenant `traceroute`.

```show
title: Two TTLs, one visible hop
text: Simulated. A traceroute probe from h1 to h2 with inner TTL 1, then 2.
simplifies: The outer TTL value is shown only as "fresh"; the spines decrement it like any IP packet.
simulate:
  - caption: Probe 1 has TTL 1. leaf1 routes it, the inner TTL reaches 0, and leaf1 answers with ICMP Time Exceeded from its gateway address 192.168.10.1, the first hop.
    send:
      - {from: h1, to: leaf1, label: "probe · TTL 1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "Time Exceeded · .10.1", color: "#c92a2a", at: 0.8}
  - caption: Probe 2 has TTL 2. leaf1 decrements the inner TTL to 1 and wraps it in VXLAN with a fresh outer TTL.
    send: [{from: h1, to: leaf1, label: "probe · TTL 2", color: "#e8590c"}]
  - caption: The spine decrements only the outer TTL. The inner TTL is still 1 when leaf2 decapsulates it, and SR Linux doesn't decrement it again, so the probe reaches h2, the second and last hop.
    send: [{path: [leaf1, spine1, leaf2, h2], label: "inner TTL 1", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: the Type 5 route field by field, and how it meets Type 2</summary>

A Type 5 route is a small, fixed record: enough to name a prefix, say which VRF it belongs to, and tell the receiver how to tunnel to it. RFC 9136 §3.1 lays it out for IPv4 as 34 bytes (58 for IPv6):

| Field | Bytes | In this lab |
|---|---|---|
| Route Distinguisher | 8 | `leaf2`'s auto RD, router ID plus a per-VRF number |
| Ethernet Segment Identifier (ESI) | 10 | all zeros (no overlay index) |
| Ethernet Tag ID | 4 | `0` |
| IP Prefix Length | 1 | `24` (0–32 for IPv4) |
| IP Prefix | 4 (16 for IPv6) | `192.168.20.0` |
| Gateway IP Address | 4 (16 for IPv6) | `0.0.0.0` (no overlay index) |
| MPLS Label | 3 | the L3 VNI `50000`, as RFC 8365 §5.1.3 puts a VNI in the label field |

Only the RD, Ethernet Tag, prefix length and prefix form the BGP key (RFC 9136 §3.1). So when two leaves advertise the same `/24`, their different RDs keep both routes alive at every receiver; whether the receiver installs one or both as equal-cost paths depends on the VRF's multipath setting. ESI and Gateway IP are the "overlay index" fields: in the use cases of RFC 9136 §4.1–§4.3 and the interface-ful models of §4.4.2–§4.4.3 they point the receiver at another route that resolves the next hop. The interface-less model in this lab (§4.4.1) sets both to zero, puts the VRF's VNI in the label field, and sends the RMAC community because VXLAN carries Ethernet frames.

**Type 2 and Type 5 side by side.** A MAC+IP Type 2 route that carries the VRF's route target installs a `/32` (or `/128`) host route; a Type 5 route installs the whole prefix. Ordinary longest-prefix match chooses between them per packet, so the two never conflict:

- A known host is reached through its `/32`, which follows the host when it moves (the Type 2 route carries the MAC Mobility sequence number, RFC 7432 §7.7).
- A silent host matches the `/24`. The packet reaches a leaf that owns the subnet, which resolves the host with Address Resolution Protocol (ARP) and then advertises its `/32`.

**Failure behaviour.** The route is only usable while the next hop is reachable in the underlay. If `leaf2`'s loopback `10.255.0.12` disappears from the underlay table, the route fails BGP's route resolvability condition: RFC 4271 §9.1.2.1 excludes it from best-path selection and §9.1.2 removes it from the routing table, while keeping it in case the next hop comes back. That can happen before any withdrawal arrives. If `leaf2` loses the subnet itself (its gateway interface goes down), it withdraws the Type 5 route and the route reflectors pass the withdrawal on.

</details>

### Reading the `show` output in this lab

In `show network-instance default protocols bgp routes evpn route-type 5 summary` on `leaf1`:

| Column | Meaning |
|---|---|
| `Status` (`u*>`) | `u` = used in a VRF Forwarding Information Base (FIB), `*` = valid next hop, `>` = best path |
| `Route-distinguisher` | `10.255.0.12:500` — identifies `leaf2`'s `evi 500` |
| `IP-address` | Advertised tenant subnet (`192.168.20.0/24`) |
| `neighbor` / `Next-Hop` | Received from Route Reflector `10.255.0.1`, preserving `leaf2`'s VTEP `10.255.0.12` |
| `Label` | L3 VNI `50000` stamped into VXLAN packets routed to `leaf2` |

In `show network-instance tenant-a route-table ipv4-unicast summary`, `Route Type: bgp-evpn` with `Next-hop (Type): 10.255.0.12/32 (indirect/vxlan)` confirms `leaf1` routes `192.168.20.0/24` over VXLAN L3 VNI `50000`.

## Before you start

- `dc-evpn-irb-symmetric-irb-l3vni`: symmetric IRB, routed `vxlan1.500`, and the RMAC.

## How EVPN Route Type 5 advertises subnets

Once both leaves enable `bgp-evpn` inside `ip-vrf tenant-a`, they exchange Route Type 5 updates through the spine Route Reflectors and immediately begin routing inter-subnet packets over VXLAN L3 VNI `50000`.

```show
title: EVPN Route Type 5 exchange and L3 VNI 50000 forwarding
text: Step through the two Type 5 routes and one routed ping across L3 VNI 50000. After Task 1, run Ping h1 → h2 from Tests while Live animates VXLAN L3 VNI 50000 packets on leaf1–spine1.
live: {link: "leaf1:e1-1", filter: "udp port 4789", label: "VXLAN L3 VNI 50000", color: "#e8590c"}
simplifies: Routes are drawn through spine1 only; spine2 reflects the same routes. Which spine each VXLAN packet crosses depends on the underlay ECMP hash.
simulate:
  - caption: leaf1 advertises its whole subnet, 192.168.10.0/24, as one Type 5 route, with label VNI 50000, its RMAC and next hop 10.255.0.11. spine1 reflects it to leaf2.
    send:
      - {path: [leaf1, spine1, leaf2], label: "EVPN Type 5: 192.168.10.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 5 (IP Prefix), Prefix: 192.168.10.0/24, VNI: "50000", RT: "target:65500:50000", Router's MAC: leaf1's RMAC, Next hop: 10.255.0.11}, tag: [Route type, Prefix]}
  - caption: leaf2 does the same for 192.168.20.0/24. Each leaf's ip-vrf tenant-a now has a route to the other subnet via the other leaf's VTEP.
    send:
      - {path: [leaf2, spine1, leaf1], label: "EVPN Type 5: 192.168.20.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 5 (IP Prefix), Prefix: 192.168.20.0/24, VNI: "50000", RT: "target:65500:50000", Router's MAC: leaf2's RMAC, Next hop: 10.255.0.12}, tag: [Route type, Prefix]}
  - caption: h1's echo request reaches its gateway on leaf1. leaf1 routes it in tenant-a, rewrites the inner destination MAC to leaf2's RMAC and sends it in VXLAN with VNI 50000. The spines only see the outer header.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "VXLAN L3 VNI 50000 Echo", color: "#e8590c", pdu: {proto: VXLAN + IPv4, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, VNI: "50000", Inner dst MAC: leaf2's RMAC, Inner: "192.168.10.10 > 192.168.20.20"}, tag: [Outer dst, VNI]}
  - caption: leaf2 sees VNI 50000, routes the inner packet in tenant-a again and delivers it to h2. The reply makes the same trip in the other direction.
    send:
      - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN L3 VNI 50000 Reply", color: "#c2255c", pdu: {proto: VXLAN + IPv4, Outer src: 10.255.0.12, Outer dst: 10.255.0.11, VNI: "50000", Inner dst MAC: leaf1's RMAC, Inner: "192.168.20.20 > 192.168.10.10"}, tag: [Outer dst, VNI]}
```

**Predict.** When `h1` runs `traceroute` to `h2` (`192.168.20.20`), will `spine1` or `spine2` appear as hops? What VNI number will appear in a VXLAN capture on `leaf1–spine1`?

**Task 1.** On both `leaf1` and `leaf2`, enable `bgp-evpn` (`evi 500`, `vxlan-interface vxlan1.500`) and `bgp-vpn` (`export-rt` and `import-rt` set to `target:65500:50000`) inside `ip-vrf tenant-a`.

```on:leaf1
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.500
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 500
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:50000
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:50000
commit now
```

```on:leaf2
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.500
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 500
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:50000
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:50000
commit now
```

Inspect the EVPN Route Type 5 table and `tenant-a`'s IP-VRF route table on `leaf1`, then test reachability and traceroute from `h1`:

```on:leaf1
show network-instance default protocols bgp routes evpn route-type 5 summary
show network-instance tenant-a route-table ipv4-unicast summary
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ip-prefix ipv4
    show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
Type 5 IP Prefix Routes
| Status | Route-distinguisher | IP-address      | neighbor   | Next-Hop    | Label |
| u*>    | 10.255.0.12:500     | 192.168.20.0/24 | 10.255.0.1 | 10.255.0.12 | 50000 |

IPv4 unicast route table of network instance tenant-a
| Prefix          | Route Type | Active | Pref | Next-hop (Type)                | Next-hop Interface |
| 192.168.10.0/24 | local      | True   | 0    | 192.168.10.1 (direct)          | irb0.10            |
| 192.168.20.0/24 | bgp-evpn   | True   | 170  | 10.255.0.12/32 (indirect/vxlan)|                    |
```

```bash on:h1
ping -c 4 -W 1 192.168.20.20
traceroute -n -q1 -w1 192.168.20.20
```

Open **Capture** on `leaf1–spine1` with the **VXLAN** preset (`udp port 4789`) while pinging `h2`. Confirm the VXLAN header carries **`vni 50000`** and the inner Ethernet source and destination MACs are `leaf1` and `leaf2`'s Router's MACs (`1a:05:... > 1a:0d:...` in one run; they change with every deploy), with inner Time to Live (`ttl`) `63`:

```text
10.255.0.11.49210 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
1a:05:02:ff:00:00 > 1a:0d:03:ff:00:00, ethertype IPv4, ttl 63:
    192.168.10.10 > 192.168.20.20: ICMP echo request
```

### What happened

Enabling `bgp-evpn` on `ip-vrf tenant-a` exported `192.168.10.0/24` and `192.168.20.0/24` as EVPN Route Type 5 prefixes tagged with `target:65500:50000`, L3 VNI `50000`, and each leaf's Router's MAC. `traceroute` showed only **two** hops (`192.168.10.1` → `192.168.20.20`): the spines decrement only the *outer* IP Time to Live (TTL), and SR Linux decrements the *inner* TTL once at ingress, making the symmetric IRB fabric look like one distributed Layer 3 (L3) router—even though `vlan20` does not exist on `leaf1` and `vlan10` does not exist on `leaf2`.

<details class="deeper"><summary>Going deeper: SR Linux Type 5 export and inner TTL behavior</summary>

Attaching `bgp-evpn` and `bgp-vpn` to an SR Linux `ip-vrf` automatically exports connected `irb0` subnets as EVPN Route Type 5 (`evpn-ifl` interface-less model, RFC 9136 §4.4.1); FRRouting requires explicit `advertise ipv4 unicast` under `address-family l2vpn evpn` inside the tenant BGP VRF. SR Linux decrements the inner IP TTL once at ingress. RFC 9135 §4 and §5.5 say the egress leaf should decrement it too, and FRR on Linux does, so the FRR version of this lab shows a third traceroute line from `leaf2`. A difference like this is harmless until a monitoring tool counts hops, or an application sends packets with a small TTL on purpose.

</details>

```quiz
question: "h1 runs traceroute to 192.168.20.20 after Task 1. Which hops appear?"
choices:
  - text: "192.168.10.1, then 192.168.20.20"
    correct: true
    why: "Only the inner TTL counts for traceroute; leaf1 decrements it once and the spines touch only the outer header."
  - text: "192.168.10.1, a spine, then 192.168.20.20"
    why: "The spines decrement the outer TTL only, so they never send a Time Exceeded for the tenant's probe."
  - text: "Only 192.168.20.20, because VXLAN hides every router"
    why: "leaf1 routes the packet and decrements the inner TTL, so the ingress gateway shows up."
```

```quiz
question: "leaf1 installs 192.168.20.0/24 from a Type 5 route. Where does it get the inner destination MAC for packets to that subnet?"
choices:
  - text: "From leaf2's Router's MAC extended community on the route"
    correct: true
    why: "In the interface-less model the RMAC community supplies the inner destination MAC; no ARP or gateway lookup is needed."
  - text: "By ARPing for h2 across the fabric"
    why: "leaf1 has no vlan20 and doesn't ARP for remote hosts; leaf2 does that on its side."
  - text: "From the Gateway IP field in the route"
    why: "In the interface-less model the Gateway IP is all zeros; the RMAC community does the job."
```

```quiz
question: "A VXLAN capture on leaf1–spine1 during the ping shows which VNI?"
choices:
  - text: "50000, the tenant's L3 VNI, because the traffic is routed between subnets"
    correct: true
    why: "Inter-subnet traffic in symmetric IRB always rides the tenant's routed L3 VNI."
  - text: "10010, h1's subnet"
    why: "VNI 10010 carries bridged traffic within vlan10; routed traffic uses 50000."
  - text: "10020, h2's subnet"
    why: "That would be asymmetric IRB; leaf1 has no vlan20 here."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-route-type-5-forwarding
```

## Security lens

- A Route Target typo (`import-rt` matching another tenant's `export-rt`) leaks Layer 3 subnets straight across tenant IP-VRFs with zero firewall inspection between them.
- Notice it: `show network-instance tenant-a route-table ipv4-unicast summary` shows unfamiliar prefixes from another tenant's address space, or `show network-instance default protocols bgp routes evpn route-type 5 summary` lists an unexpected Route Distinguisher.
- Stop it: enforce per-tenant Route Target conventions through automation, apply route-target import policies on border and leaf nodes, and steer inter-tenant traffic through a firewall rather than cross-importing Route Targets.

## Further consideration

1. Suppose `vlan10` (`192.168.10.0/24`) *were* stretched across both `leaf1` and `leaf2` while `leaf2` also hosted `vlan20`. Why must leaves also advertise `/32` host routes in EVPN Route Type 2 (with both L2 VNI and L3 VNI) alongside the `/24` Type 5 route?
2. In a stretched subnet with symmetric IRB, a silent host has no Type 2 `/32` route. How does a remote leaf still reach that host using the `/24` Type 5 route?

## Reference

- [RFC 9136 §3 & §4.4.1](https://www.rfc-editor.org/rfc/rfc9136#section-3): IP Prefix Advertisement in EVPN — Route Type 5 format and Interface-less IP-VRF-to-IP-VRF forwarding
- [RFC 9135 §5 & §8.1](https://www.rfc-editor.org/rfc/rfc9135#section-5): Symmetric IRB and Router's MAC Extended Community
- [Nokia SR Linux 25.10 EVPN IRB Configuration Guide](https://documentation.nokia.com/srlinux/): `ip-vrf` `bgp-evpn` Type 5 configuration
- [RFC 4271 §9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.1): A Border Gateway Protocol 4 (BGP-4)
- [RFC 7432 §7.7](https://www.rfc-editor.org/rfc/rfc7432#section-7.7): BGP MPLS-Based Ethernet VPN
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365#section-5.1.3): A Network Virtualization Overlay Solution Using Ethernet VPN (EVPN)
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4): Integrated Routing and Bridging in Ethernet VPN (EVPN)
- [RFC 9135 §5.5](https://www.rfc-editor.org/rfc/rfc9135#section-5.5): Integrated Routing and Bridging in Ethernet VPN (EVPN)
- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136#section-3.1): IP Prefix Advertisement in Ethernet VPN (EVPN)
- [RFC 9136 §4.1](https://www.rfc-editor.org/rfc/rfc9136#section-4.1): IP Prefix Advertisement in Ethernet VPN (EVPN)
- [RFC 9136 §4.3](https://www.rfc-editor.org/rfc/rfc9136#section-4.3): IP Prefix Advertisement in Ethernet VPN (EVPN)
