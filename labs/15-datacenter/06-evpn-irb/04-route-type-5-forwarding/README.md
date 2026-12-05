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

```figure
type: header
title: EVPN Route Type 5, IP Prefix (RFC 9136 §3.1), IPv4 variant, from leaf2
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
text: After Task 1, run Ping h1 → h2 from Tests while Live mode animates VXLAN L3 VNI 50000 packets on leaf1–spine1.
live: {link: "leaf1:e1-1", filter: "udp port 4789", label: "VXLAN L3 VNI 50000", color: "#e8590c"}
simulate:
  - {path: [leaf1, spine1, leaf2], label: "EVPN Type 5: 192.168.10.0/24", at: 0, color: "#1c7ed6"}
  - {path: [leaf2, spine1, leaf1], label: "EVPN Type 5: 192.168.20.0/24", at: 0.9, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine2, leaf2, h2], label: "VXLAN L3 VNI 50000 Echo", at: 2.2, color: "#e8590c"}
  - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN L3 VNI 50000 Reply", at: 3.6, color: "#c2255c"}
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

Open **Capture** on `leaf1–spine1` with the **VXLAN** preset (`udp port 4789`) while pinging `h2`. Confirm the VXLAN header carries **`vni 50000`** and the inner Ethernet source and destination MACs are `leaf1` and `leaf2`'s Router's MACs (`1a:05:... > 1a:0d:...`), with inner Time to Live (`ttl`) `63`:

```text
10.255.0.11.49210 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
1a:05:02:ff:00:00 > 1a:0d:03:ff:00:00, ethertype IPv4, ttl 63:
    192.168.10.10 > 192.168.20.20: ICMP echo request
```

### What happened

Enabling `bgp-evpn` on `ip-vrf tenant-a` exported `192.168.10.0/24` and `192.168.20.0/24` as EVPN Route Type 5 prefixes tagged with `target:65500:50000`, L3 VNI `50000`, and each leaf's Router's MAC. `traceroute` showed only **two** hops (`192.168.10.1` → `192.168.20.20`): the spines decrement only the *outer* IP Time to Live (TTL), and SR Linux decrements the *inner* TTL once at ingress, making the symmetric IRB fabric look like one distributed Layer 3 (L3) router—even though `vlan20` does not exist on `leaf1` and `vlan10` does not exist on `leaf2`.

<details class="deeper"><summary>Going deeper: SR Linux Type 5 export and inner TTL behavior</summary>

Attaching `bgp-evpn` and `bgp-vpn` to an SR Linux `ip-vrf` automatically exports connected `irb0` subnets as EVPN Route Type 5 (`evpn-ifl` interface-less model, RFC 9136 §4.4.1); FRRouting requires explicit `advertise ipv4 unicast` under `address-family l2vpn evpn` inside the tenant BGP VRF. SR Linux decrements the inner IP TTL once at ingress, whereas some other vendors decrement it at both ingress and egress leaves.

</details>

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
