# Route Type 2 (MAC/IP) and VXLAN forwarding

## Scenario

`leaf1` is now advertising its Route Type 3 Inclusive Multicast Ethernet Tag (IMET) route for `tenant-a`, waiting for `leaf2` to join Ethernet Virtual Private Network (EVPN) Instance (`evi`) `10` for VXLAN Network Identifier (VNI) `10010`.

Once `leaf2` joins with matching Route Target `target:65500:10010`, both Virtual Extensible LAN (VXLAN) nodes—each acting as a VXLAN Tunnel Endpoint (VTEP) for this stretched Local Area Network (LAN)—populate their flood lists and can advertise host Media Access Control (MAC) and Internet Protocol (IP) reachability in Border Gateway Protocol (BGP). In this lab you complete `leaf2` and watch EVPN Route Type 2 drive VXLAN unicast forwarding between `h1` and `h2`.

| Node | Role | VTEP address | Host | Subnet (VNI `10010`) |
|------|------|---------|------|----------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `h1` | `192.168.10.10/24` |
| `leaf2` | Leaf / VTEP | `10.255.0.12` | `h2` | `192.168.10.20/24` |

## Concepts for this lab

In the previous lab `leaf1` originated Route Type 3 (IMET) for `tenant-a` (`dc-reading-vxlan-evpn-l2` covers the full EVPN Layer 2 architecture). Here you complete `leaf2` and watch **EVPN Route Type 2 (MAC/IP Advertisement)** replace data-plane flooding with unicast VXLAN forwarding.

### EVPN Route Type 2 and control-plane MAC learning

When `leaf1` hears `h1`'s Address Resolution Protocol (ARP) frame on `ethernet-1/3.0`, it learns `h1`'s MAC locally via standard Ethernet data-plane source learning (`Type: learnt`, subject to the normal 300-second local MAC ageing timer). Immediately, `leaf1`'s BGP process originates an **EVPN Route Type 2 (MAC/IP Advertisement)** (Request for Comments (RFC) 7432 §7.2) so every remote VTEP in `tenant-a` learns where `h1` lives without waiting for unknown-unicast flooding.

Each Route Type 2 Network Layer Reachability Information (NLRI) carries the leaf's **Route Distinguisher (RD)** (`10.255.0.11:10`), a 10-byte **Ethernet Segment Identifier (ESI)** (all zeros `00:00:...:00` for a single-homed server), the **Ethernet Tag ID** (`0`), the 48-bit **MAC Address**, an optional **IP Address** (populated when ARP or Neighbor Discovery (ND) snooping is active), and a 24-bit **Multiprotocol Label Switching (MPLS) Label1** field carrying Layer 2 VNI `10010` (RFC 8365 §5.1). The route's BGP Next Hop is `10.255.0.11` (preserved by the spine Route Reflector) and it is tagged with `target:65500:10010` plus the VXLAN encapsulation extended community (Tunnel Type `8`).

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
  - {name: IP Address, bytes: "0-16", about: "Optional host IP address: absent, 4 bytes (IPv4) or 16 bytes (IPv6)"}
  - {name: MPLS Label1, bytes: 3, value: 10010, highlight: true, about: "Carries the Layer 2 VNI of the MAC-VRF in EVPN over VXLAN"}
  - {name: MPLS Label2, bytes: "0-3", about: "Optional second label, used for Layer 3 (routed) forwarding"}
```

When `leaf2` imports this route into `tenant-a`'s bridge table, it installs `h1`'s MAC pointing at `vxlan1.10` (`vtep: 10.255.0.11`, `vni: 10010`) with `Type: evpn` and `Aging: N/A`. Remote EVPN MAC entries never age out on their own; they stay programmed until `leaf1` withdraws the BGP update after `h1` goes silent locally or `ethernet-1/3` goes down.

If `h1` later migrates live from `leaf1` to `leaf2` while keeping the same MAC address, EVPN resolves ownership deterministically using the **MAC Mobility Extended Community** (RFC 7432 §15). `leaf2` detects that a MAC it previously knew via EVPN has appeared on a local port, increments its mobility sequence number (from `0` to `1`), and advertises a new Route Type 2; `leaf1` sees the higher sequence number, withdraws its older route, and points its bridge table toward `leaf2` without transient loops.

Two optional RFC 7432 extensions build directly on Route Type 2 in production fabrics. **ARP suppression** (RFC 7432 §10) uses the optional IP address inside Route Type 2 to populate a proxy-ARP cache on every remote leaf, allowing `leaf1` to answer `h1`'s ARP request for `h2` locally instead of flooding it via Route Type 3. **MAC duplication detection** (RFC 7432 §15.1) watches for a MAC oscillating across leaves faster than a threshold (for example, 5 moves in 180 seconds) and freezes it to protect the control plane from bridging loops or spoofing attacks.

### Reading the `show` output in this lab

In `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination`:

| Column | Meaning |
|---|---|
| `VTEP Address` | Remote VTEP loopback (`10.255.0.12`) learned from Route Type 3 IMET |
| `Egress VNI` | VNI (`10010`) stamped into VXLAN headers replicated to that VTEP |
| `Multicast-forwarding` | `BUM` — used for Broadcast, Unknown Unicast, and Multicast ingress replication |
| `NextHop Oper-State` | `up` confirms the underlay has a valid route to `10.255.0.12/32` |

In `show network-instance tenant-a bridge-table mac-table all`:

| Column | Meaning |
|---|---|
| `Address` | 48-bit host MAC address |
| `Destination` | Local access port (`ethernet-1/3.0`) or remote VXLAN tunnel (`vxlan1.10 vtep:10.255.0.12 vni:10010`) |
| `Type` | `learnt` (data-plane source learning on a local port) vs `evpn` (control-plane BGP Route Type 2) |
| `Aging` | Seconds remaining before local ageing (`285`) vs `N/A` (BGP-controlled, withdrawn only by the remote leaf) |

## Before you start

- `dc-evpn-vxlan-l2-route-type-3-imet`: Route Type 3 IMET and ingress replication on `leaf1`.

## How control-plane MAC learning replaces blind flooding

Once `leaf2` joins `evi 10` with matching Route Target `target:65500:10010`, both leaves exchange Route Type 3 IMET updates and add each other to their ingress-replication flood list. Trace what happens the first time `h1` pings `h2`:

1. `h1` broadcasts an ARP request for `192.168.10.20` on `leaf1 e1-3`.
2. `leaf1` learns `h1`'s MAC locally (`type: learnt`), advertises it in a **BGP EVPN Route Type 2 (MAC/IP Advertisement)** (RFC 7432 §7.2) with VNI `10010` and next hop `10.255.0.11`, and replicates the ARP broadcast inside VXLAN to `10.255.0.12`.
3. `leaf2` strips the VXLAN header, forwards the ARP to `h2`, receives `h2`'s unicast ARP reply, learns `h2`'s MAC locally, and advertises `h2`'s **Route Type 2** back to `leaf1`.
4. Every Internet Control Message Protocol (ICMP) echo request and reply now travels as **unicast VXLAN (User Datagram Protocol (UDP) port 4789)** straight between `10.255.0.11` and `10.255.0.12`—zero flooding.

```show
title: EVPN Type 2 MAC learning and VXLAN unicast forwarding
text: After Task 1, run Ping h1 → h2 from Tests while Live mode animates real VXLAN UDP/4789 packets on leaf1–spine1.
live: {link: "leaf1:e1-1", filter: "udp port 4789", label: "VXLAN VNI 10010", color: "#e8590c"}
simulate:
  - {path: [leaf2, spine1, leaf1], label: "EVPN Type 3 IMET (10.255.0.12)", at: 0, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine1, leaf2, h2], label: "VXLAN ARP Broadcast", at: 1.4, color: "#2b8a3e"}
  - {path: [leaf1, spine1, leaf2], label: "EVPN Type 2 MAC (h1)", at: 2.2, color: "#1c7ed6"}
  - {path: [leaf2, spine1, leaf1], label: "EVPN Type 2 MAC (h2)", at: 3.0, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine2, leaf2, h2], label: "VXLAN ICMP Echo", at: 4.2, color: "#e8590c"}
  - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN ICMP Reply", at: 5.5, color: "#c2255c"}
```

**Predict.** After `leaf2` joins `evi 10` and `h1` pings `h2`, what MAC entry `type` will `leaf1` show for `h1` vs `h2`, and what will `h1`'s ARP table (`ip neigh`) show for `192.168.10.20`?

**Task 1.** On `leaf2`, bind `bgp-evpn` (`evi 10`, `vxlan-interface vxlan1.10`) and `bgp-vpn` (`export-rt` and `import-rt` `target:65500:10010`) to `tenant-a`.

```on:leaf2
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.10
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 10
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:10010
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:10010
commit now
```

Run **Ping h1 → h2 across VXLAN VNI 10010** from **Tests** (or below), then inspect the flood list, MAC table, and EVPN Type 2 routes on `leaf1`:

```bash on:h1
ping -c 4 -W 1 192.168.10.20
ip neigh show dev eth1
```

```on:leaf1
show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
show network-instance tenant-a bridge-table mac-table all
show network-instance default protocols bgp routes evpn route-type 2 summary
```

```vendors
eos:
  cmd: |
    show mac address-table dynamic
    show bgp evpn route-type mac-ip
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Look at the flood list and MAC table (notice remote `evpn` MACs have `Aging: N/A`, because they remain until the remote leaf withdraws them):

```text
| VTEP Address | Egress VNI | Multicast-forwarding | NextHop Oper-State |
| 10.255.0.12  | 10010      | BUM                  | up                 |

| Address           | Destination                                       | Type   | Aging |
| AA:C1:AB:6F:30:AA | vxlan-interface:vxlan1.10 vtep:10.255.0.12 vni:10010 | evpn | N/A |
| AA:C1:AB:D7:75:B9 | ethernet-1/3.0                                    | learnt | 285   |
```

Open **Capture** on `leaf1–spine1` or `leaf1–spine2` with the **VXLAN** preset (`udp port 4789`) while running **Ping h1 → h2** to see the outer IP header (`10.255.0.11 → 10.255.0.12`), UDP port `4789`, `VNI: 10010`, and the untouched inner Ethernet + ICMP frame inside.

### What happened

When `leaf2` committed `bgp-evpn`, both leaves imported each other's Route Type 3 IMET routes into `multicast-destinations`, enabling ingress replication for `h1`'s ARP broadcast. As soon as `h1` and `h2` spoke, each leaf learned its local host via data-plane source MAC learning (`learnt`) and learned the remote host via BGP EVPN Route Type 2 (`evpn`) pointing at `vxlan1.10` with VTEP `10.255.0.12` / `10.255.0.11`. From `h1` and `h2`'s perspective, `ip neigh` shows they sit on the same Layer 2 (L2) wire—unaware of the routed Layer 3 (L3) fabric underneath.

> **Think about it:** Suppose `h1` disconnects from `leaf1` and migrates live to a new port on `leaf2` while keeping the same MAC address. How does EVPN stop `leaf1` and `leaf2` from fighting over who owns that MAC (hint: RFC 7432 MAC Mobility extended community)?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-2-forwarding
```

## Security lens

- A compromised host that spoofs another server's MAC address on `leaf2` triggers a Route Type 2 update that pulls traffic for that MAC away from `leaf1` (MAC hijacking) or causes rapid MAC-move churn across the control plane.
- Flooding the access port with thousands of random source MAC addresses generates thousands of EVPN Type 2 BGP updates, threatening control-plane memory on every leaf in the tenant.
- Notice it: `show network-instance tenant-a bridge-table mac-table all` shows a MAC flapping between `learnt` and `evpn`, or an unusually high MAC count.
- Stop it: enable EVPN MAC duplication detection (RFC 7432 §15.1) to freeze flapping MACs, set per-port MAC limits on host interfaces, and enable ARP inspection / static bindings for sensitive servers.

## Further consideration

1. Even with EVPN Route Type 2 advertising every MAC, why did `h1`'s first ARP request still have to flood across VXLAN via Route Type 3, and how does EVPN ARP suppression reduce that flooding?
2. Why do remote `evpn` MAC entries show `Aging: N/A` instead of ageing out locally after 300 seconds?

## Reference

- [RFC 7432 §7.2 & §15](https://www.rfc-editor.org/rfc/rfc7432#section-7.2): EVPN Route Type 2 (MAC/IP Advertisement) and MAC mobility / duplication detection
- [RFC 8365 §5.1](https://www.rfc-editor.org/rfc/rfc8365#section-5.1): VNI encoding in EVPN Route Type 2 for VXLAN
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): `bridge-table mac-table` and EVPN Route Type 2 inspection
