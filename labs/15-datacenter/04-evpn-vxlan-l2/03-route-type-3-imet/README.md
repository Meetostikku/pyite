# Route Type 3 (IMET) and ingress replication

## Scenario

Both `leaf1` and `leaf2` now have `mac-vrf tenant-a` and `vxlan1.10` (a Local Area Network (LAN) stretched over Virtual Extensible LAN (VXLAN) with VXLAN Network Identifier (VNI) `10010`) up, yet `leaf1` still has an empty flood list and cannot reach `leaf2`.

Before any server can send an Address Resolution Protocol (ARP) broadcast across the fabric, each VXLAN Tunnel Endpoint (VTEP) must discover which remote VTEPs share VNI `10010`. In this lab you wire `tenant-a` on `leaf1` into Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) as Ethernet VPN Instance (EVI) `10` and watch Route Type 3 advertise automatically.

| Node | Role | VTEP address | EVI | Route Target (RT) |
|------|------|---------|-----|-------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `10` | `target:65500:10010` |
| `spine1` | Spine / EVPN Route Reflector (RR) | `10.255.0.1` | — | Reflects EVPN routes |

## Concepts for this lab

Both leaves have `mac-vrf tenant-a` and `vxlan1.10` ready (`dc-reading-vxlan-evpn-l2` explains the full VXLAN and EVPN Layer 2 stack). Here you connect the bridge domain to BGP EVPN so **Route Type 3** can build the **ingress-replication** flood list.

### BUM traffic and ingress replication

When `h1` (`192.168.10.10`) first tries to reach `h2` (`192.168.10.20`), it broadcasts an ARP request (`ff:ff:ff:ff:ff:ff`). **Broadcast, Unknown Unicast, and Multicast (BUM)** frames have no single destination VTEP. Because this Layer 3 (L3) underlay runs no Protocol Independent Multicast (PIM) or Internet Protocol (IP) multicast routing on the spines, `leaf1` uses **ingress replication** (head-end replication): it looks up `tenant-a`'s remote VTEP flood list and creates one unicast VXLAN copy (outer destination `10.255.0.12`, User Datagram Protocol (UDP) port `4789`, VNI `10010`) for every remote VTEP participating in VNI `10010`.

Ingress replication trades modest head-end bandwidth for a much simpler underlay. Every spine forwards plain unicast IPv4 packets with zero multicast state, and once hosts learn each other's Media Access Control (MAC) addresses via EVPN Route Type 2, almost all subsequent traffic travels as single-copy unicast.

### EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT

Instead of typing static remote VTEP lists on every leaf, BGP EVPN discovers flood-list peers automatically with **Route Type 3 — Inclusive Multicast Ethernet Tag (IMET)** (Request for Comments (RFC) 7432 §7.3, RFC 8365 §5.1). As soon as `bgp-evpn` and `bgp-vpn` attach to `tenant-a`, `leaf1` originates a Type 3 route carrying its **Originating Router IP address** (`10.255.0.11`) and an **Ethernet Tag ID** (`0` for a VLAN-based service).

Two BGP identifiers keep multi-tenant EVPN routes distinct and properly scoped. The **Route Distinguisher (RD)**—auto-derived here as `10.255.0.11:10` (`<vtep-ip>:<evi>`, RFC 7432 §7.9)—prepends a unique 8-byte prefix to the Network Layer Reachability Information (NLRI) so `leaf1`'s and `leaf2`'s Type 3 routes never collide at the spine Route Reflector. The **Route Target (RT)** extended community (`target:65500:10010`) controls membership: any remote MAC-VRF configured with a matching `import-rt` imports the route and adds `10.255.0.11` to its flood list.

Two additional BGP attributes tell remote leaves *how* to encapsulate BUM frames. The **Provider Multicast Service Interface (PMSI) Tunnel Attribute** carries tunnel type `6` (**Ingress Replication**) and encodes VNI `10010` in its Multiprotocol Label Switching (MPLS) label field (RFC 8365 §5.1), while the **BGP Encapsulation Extended Community** carries Tunnel Type `8` (`VXLAN`, RFC 8365 §5.1.1, RFC 9012).

Understanding how RD and RT fail is equally important for troubleshooting. If two leaves accidentally shared the same RD, the spine Route Reflector would treat both Type 3 advertisements as competing paths to one NLRI and reflect only a single best path—hiding the second leaf from every other VTEP's flood list. If `import-rt` on a remote leaf does not match `export-rt`, the Type 3 route arrives in the leaf's BGP table yet never enters `multicast-destinations`.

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

### Reading the `show` output in this lab

In `show network-instance default protocols bgp routes evpn route-type 3 summary` on `spine1`:

| Column | Meaning |
|---|---|
| `Status` (`*>`) | `*` valid next hop; `>` best path selected for reflection |
| `Route-distinguisher` | `10.255.0.11:10` — auto-derived `<system0>:<evi>` uniquely identifying `leaf1`'s EVI `10` |
| `Tag-ID` | Ethernet Tag ID (`0` for VLAN-based service) |
| `Originator-IP` | VTEP loopback (`10.255.0.11`) that remote leaves will replicate BUM frames toward |
| `neighbor` / `Next-Hop` | The BGP peer that sent the route and the VTEP IP preserved by the Route Reflector |

## Before you start

- `dc-evpn-vxlan-l2-vxlan-mac-vrf`: VXLAN tunnel interfaces and the `tenant-a` Media Access Control Virtual Routing and Forwarding (MAC-VRF).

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
text: Simulate shows leaf1 advertising its Type 3 IMET route to spine1 and spine1 reflecting it toward leaf2.
simulate:
  - {from: leaf1, to: spine1, label: "Type 3 IMET (VNI 10010)", at: 0, color: "#1c7ed6"}
  - {from: spine1, to: leaf2, label: "Reflect Type 3 (NH 10.255.0.11)", at: 1.0, color: "#2b8a3e"}
```

**Predict.** Once you bind `bgp-evpn` and `bgp-vpn` to `tenant-a` on `leaf1` *only* (leaving `leaf2` unconfigured), will `spine1` hold `leaf1`'s Type 3 IMET route? Will `leaf1`'s VXLAN flood list already contain `10.255.0.12`?

**Task 1.** On `leaf1` only, attach `bgp-evpn` (Ethernet VPN Instance (`evi`) `10`, `vxlan-interface vxlan1.10`) and `bgp-vpn` (`export-rt` and `import-rt` set to `target:65500:10010`) to `network-instance tenant-a`.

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

### What happened

Enabling `bgp-evpn` caused `leaf1` to derive its RD `10.255.0.11:10` from its loopback and `evi 10`, and immediately advertise a Route Type 3 IMET update tagged with `target:65500:10010` to both spine Route Reflectors. Because `leaf2` has not enabled `bgp-evpn` yet, `leaf1`'s flood list is still empty—we complete the pair in the next lab.

<details class="deeper"><summary>Going deeper: auto-derived Route Distinguisher vs explicit Route Target</summary>

When `route-distinguisher` is omitted under `bgp-vpn`, SR Linux derives `<system0-ipv4>:<evi>` (`10.255.0.11:10`), matching RFC 7432 §7.9 Type 1 RD format so every leaf produces a unique RD automatically. Setting an explicit `route-target` (`target:65500:10010`) guarantees both leaves match even when their underlay Autonomous System Numbers (ASNs) differ.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-3-imet
```

## Security lens

- Under ingress replication, a single broadcast storm from a compromised host on `leaf1` multiplies by the number of remote VTEPs in the Type 3 flood list, amplifying traffic across the underlay.
- A misconfigured Route Target (`import-rt` / `export-rt`) can accidentally merge two separate tenants' broadcast domains across the fabric.
- Notice it: `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` lists an unexpected remote VTEP, or `show network-instance default protocols bgp routes evpn route-type 3 summary` shows an unfamiliar originator.
- Stop it: apply storm-control rate limits on host access ports, enable EVPN ARP suppression so leaves answer known ARP requests locally, and generate Route Targets from automation templates rather than manual typing.

## Further consideration

1. At 10 leaves ingress replication makes 9 copies per broadcast; at 400 leaves in one shared Layer 2 segment it makes 399 copies on one uplink. When do operators switch to underlay multicast for BUM traffic, and why do most designs still stick with ingress replication plus ARP suppression?
2. Every `mac-vrf` uses both a Route Distinguisher (`10.255.0.11:10`) and a Route Target (`target:65500:10010`). What breaks at the spine Route Reflector if `leaf1` and `leaf2` accidentally share the *same* RD?

## Reference

- [RFC 7432 §7.3 & §7.9](https://www.rfc-editor.org/rfc/rfc7432#section-7.3): EVPN Route Type 3 (IMET) and Route Distinguisher / Route Target semantics
- [RFC 8365 §5.1](https://www.rfc-editor.org/rfc/rfc8365#section-5.1): VXLAN encapsulation extended community (Tunnel Type 8) and ingress replication
- [RFC 9012 §3.1](https://www.rfc-editor.org/rfc/rfc9012#section-3.1): BGP Tunnel Encapsulation Attribute and Tunnel Type registry
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): `bgp-evpn` and `bgp-vpn` syntax
