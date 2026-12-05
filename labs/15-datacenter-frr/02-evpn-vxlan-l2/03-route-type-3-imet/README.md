# Route Type 3 (IMET) and ingress replication

## Scenario

Both `leaf1` and `leaf2` now have bridge `br10` (the `tenant-a` Media Access Control Virtual Routing and Forwarding (MAC-VRF) instance) and `vxlan10010` (a Local Area Network (LAN) stretched over Virtual Extensible LAN (VXLAN) with VXLAN Network Identifier (VNI) `10010`) up, yet `leaf1` still has an empty flood list and cannot reach `leaf2`.

Before any server can send an Address Resolution Protocol (ARP) broadcast across the fabric, each VXLAN Tunnel Endpoint (VTEP) must discover which remote VTEPs share VNI `10010`. In this lab you turn on Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) for VNI `10010` on `leaf1` and watch Route Type 3 advertise automatically.

| Node | Role | VTEP address | VNI | Route Target (RT) |
|------|------|---------|-----|-------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `10010` | `65500:10010` |
| `spine1` | Spine / EVPN Route Reflector (RR) | `10.255.0.1` | — | Reflects EVPN routes |

## Concepts for this lab

Both leaves have `br10` and `vxlan10010` ready (`dc-reading-vxlan-evpn-l2` explains the full VXLAN and EVPN Layer 2 stack). Here you connect the bridge domain to BGP EVPN so **Route Type 3** can build the **ingress-replication** flood list.

### BUM traffic and ingress replication

When `h1` (`192.168.10.10`) first tries to reach `h2` (`192.168.10.20`), it broadcasts an ARP request (`ff:ff:ff:ff:ff:ff`). **Broadcast, Unknown Unicast, and Multicast (BUM)** frames have no single destination VTEP. Because this Layer 3 (L3) underlay runs no Protocol Independent Multicast (PIM) or Internet Protocol (IP) multicast routing on the spines, `leaf1` uses **ingress replication** (head-end replication, which FRR abbreviates `HER`): it looks up VNI `10010`'s remote VTEP flood list and creates one unicast VXLAN copy (outer destination `10.255.0.12`, User Datagram Protocol (UDP) port `4789`, VNI `10010`) for every remote VTEP participating in VNI `10010`.

On Linux the flood list lives in the VXLAN device's forwarding table as entries for the all-zeros MAC: `00:00:00:00:00:00 dst 10.255.0.12` means "send a copy of every BUM frame to `10.255.0.12`". One such entry per remote VTEP; `zebra` adds and removes them as Type 3 routes come and go.

Ingress replication trades modest head-end bandwidth for a much simpler underlay. Every spine forwards plain unicast IPv4 packets with zero multicast state, and once hosts learn each other's MAC addresses via EVPN Route Type 2, almost all subsequent traffic travels as single-copy unicast.

### EVPN Route Type 3 (IMET), Route Distinguisher (RD), and RT

Instead of typing static remote VTEP lists on every leaf, BGP EVPN discovers flood-list peers automatically with **Route Type 3 — Inclusive Multicast Ethernet Tag (IMET)** (Request for Comments (RFC) 7432 §7.3, RFC 8365 §5.1). As soon as EVPN is turned on for VNI `10010`, `leaf1` originates a Type 3 route carrying its **Originating Router IP address** (`10.255.0.11`) and an **Ethernet Tag ID** (`0` for a VLAN-based service).

Two BGP identifiers keep multi-tenant EVPN routes distinct and properly scoped. The **Route Distinguisher (RD)** prepends a unique 8-byte prefix to the Network Layer Reachability Information (NLRI) so `leaf1`'s and `leaf2`'s Type 3 routes never collide at the spine Route Reflector. FRR derives it automatically as `<router-id>:<number>` (RFC 7432 §7.9 Type 1 format): here `10.255.0.11:2`, where `2` is a local index FRR picks for this VNI. The **Route Target (RT)** extended community (`65500:10010`) controls membership: any remote leaf that imports a matching RT for its VNI accepts the route and adds `10.255.0.11` to its flood list.

Two additional BGP attributes tell remote leaves *how* to encapsulate BUM frames. The **Provider Multicast Service Interface (PMSI) Tunnel Attribute** carries tunnel type `6` (**Ingress Replication**) and encodes VNI `10010` in its Multiprotocol Label Switching (MPLS) label field (RFC 8365 §5.1), while the **BGP Encapsulation Extended Community** carries Tunnel Type `8` (`VXLAN`, RFC 8365 §5.1.1, RFC 9012). FRR prints them as `PMSI Tunnel Type: Ingress Replication, label: 10010` and `ET:8`.

Understanding how RD and RT fail is equally important for troubleshooting. If two leaves accidentally shared the same RD, the spine Route Reflector would treat both Type 3 advertisements as competing paths to one NLRI and reflect only a single best path—hiding the second leaf from every other VTEP's flood list. If the import RT on a remote leaf does not match the export RT, the Type 3 route arrives in the leaf's BGP table yet never reaches its flood list.

```figure
type: header
title: EVPN Route Type 3, Inclusive Multicast Ethernet Tag (RFC 7432 §7.3), from leaf1
fields:
  - {name: Route Type, bits: 8, value: 3, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 17, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:2", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Address Length, bytes: 1, value: 32, about: "Length in bits of the address that follows (32 for IPv4)"}
  - {name: Originating Router IP Address, short: Originating Router IP, bytes: 4, value: "10.255.0.11", highlight: true, about: "The leaf's VXLAN tunnel endpoint (VTEP) address; remote leaves add it to their flood list"}
```

### Turning EVPN on in FRR: `advertise-all-vni` and per-VNI Route Targets

FRR has no separate EVPN instance object to create. Under `address-family l2vpn evpn`, one line does the binding:

- `advertise-all-vni` tells `zebra` to report every local VNI (every VXLAN device in a bridge, like `vxlan10010`) to `bgpd`, and tells `bgpd` to run EVPN for each of them. The VNI itself is the EVPN instance; FRR derives its RD and RTs automatically.
- `vni 10010` opens that VNI's settings, where you can override the automatic values.

The automatic RT is `<AS>:<VNI>`, built from the router's own Autonomous System (AS) number: `65101:10010` on `leaf1`, `65102:10010` on `leaf2`. In a fabric where every leaf has its own Autonomous System Number (ASN), those never match, so neither leaf would import the other's routes. That is why this lab sets `route-target import 65500:10010` and `route-target export 65500:10010` explicitly, using the shared overlay AS. (FRR also offers `autort rfc8365-compatible`, which builds automatic RTs that ignore the AS for exactly this case.)

### Reading the `show` output in this lab

`show bgp l2vpn evpn vni` on `leaf1` lists each VNI EVPN is running: `Type` (`L2`), `RD`, `Import RT`, `Export RT`. A `*` in front means the VNI is backed by a real kernel device.

`show bgp l2vpn evpn route type multicast` on `spine1` lists Type 3 routes, grouped by RD:

| Field | Meaning |
|---|---|
| `Route Distinguisher: 10.255.0.11:2` | The RD: which leaf (and which VNI on it) the routes below belong to |
| `*>` | `*` valid next hop; `>` best path, the one reflected to other clients |
| `[3]:[0]:[32]:[10.255.0.11]` | The NLRI: route type `3`, Ethernet Tag `0`, address length `32`, Originating Router IP `10.255.0.11` |
| `10.255.0.11` (under it) | The BGP next hop, preserved by the Route Reflector: the VTEP to send BUM copies to |
| `LocPrf 100` / `Path i` | iBGP `LOCAL_PREF` and an empty `AS_PATH` with origin `i` |
| `RT:65500:10010 ET:8` | The Route Target and the encapsulation (Tunnel Type `8`, VXLAN) |

Add the RD to see a single route in detail: `show bgp l2vpn evpn route rd 10.255.0.11:2 type multicast`.

## Before you start

- `dc-evpn-vxlan-l2-vxlan-mac-vrf-frr`: the VXLAN device and the `tenant-a` bridge (MAC-VRF).

## How Route Type 3 builds the flood list

Because Route Type 3 advertises VTEP membership in VNI `10010`, `leaf1` originates it the moment EVPN is turned on for the VNI—even before any host sends a single frame.

```mermaid
sequenceDiagram
  participant L1 as leaf1 (10.255.0.11)
  participant S1 as spine1 (EVPN RR)
  participant L2 as leaf2 (10.255.0.12)
  L1->>S1: EVPN Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L2: Reflect Type 3 IMET (next-hop 10.255.0.11)
  Note over L2: Wait until leaf2 runs EVPN for VNI 10010
```

```show
title: EVPN Route Type 3 (IMET) advertisement from leaf1
text: Simulate shows leaf1 advertising its Type 3 IMET route to spine1 and spine1 reflecting it toward leaf2.
simulate:
  - {from: leaf1, to: spine1, label: "Type 3 IMET (VNI 10010)", at: 0, color: "#1c7ed6"}
  - {from: spine1, to: leaf2, label: "Reflect Type 3 (NH 10.255.0.11)", at: 1.0, color: "#2b8a3e"}
```

**Predict.** Once you turn on EVPN for VNI `10010` on `leaf1` *only* (leaving `leaf2` unconfigured), will `spine1` hold `leaf1`'s Type 3 IMET route? Will `leaf1`'s VXLAN flood list already contain `10.255.0.12`?

**Task 1.** On `leaf1` only, turn on `advertise-all-vni` and give VNI `10010` the import and export Route Target `65500:10010`.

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

Inspect `spine1`'s EVPN Type 3 table—`leaf1` (`10.255.0.11`) advertised its IMET route right away, even with zero host traffic:

```on:spine1
show bgp l2vpn evpn route type multicast
```

```vendors
eos:
  cmd: show bgp evpn route-type imet
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
   Network          Next Hop            Metric LocPrf Weight Path
                    Extended Community
Route Distinguisher: 10.255.0.11:2
 *>  [3]:[0]:[32]:[10.255.0.11]
                    10.255.0.11                   100      0 i
                    RT:65500:10010 ET:8

Displayed 1 prefixes (1 paths) (of requested type)
```

Look at the one route in detail:

```on:spine1
show bgp l2vpn evpn route rd 10.255.0.11:2 type multicast
```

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

`Received from a RR-client` and `Advertised to peers: ... 10.255.0.12`: `spine1` reflects the route to `leaf2` (and back to `leaf1`, which drops it on seeing its own router ID as `ORIGINATOR_ID`). `Local` means an empty `AS_PATH`: the overlay behaves as one AS even though FRR labels the session `external`. The PMSI line says "replicate BUM frames to me by ingress replication, using VNI `10010`".

`leaf2` already holds the route too (`show bgp l2vpn evpn route type multicast` on `leaf2` lists it twice, once from each spine). But `leaf2` doesn't run EVPN for VNI `10010` yet, so nothing imports it: BGP keeps the route, and `zebra` never hears about it.

### What happened

Turning on `advertise-all-vni` made `zebra` report VNI `10010` to `bgpd`, which derived the RD `10.255.0.11:2` from its router ID and immediately advertised a Route Type 3 IMET update tagged with `RT:65500:10010` to both spine Route Reflectors. Because `leaf2` has not turned on EVPN yet, `leaf1`'s flood list is still empty (`No remote VTEPs known for this VNI`)—we complete the pair in the next lab.

<details class="deeper"><summary>Going deeper: automatic Route Distinguishers and Route Targets on FRR</summary>

FRR builds each VNI's RD as `<router-id>:<index>`, where the index is a small number FRR allocates per VNI on that router, so the same VNI can carry different numbers on different leaves. That's fine: an RD only needs to be unique, not meaningful. You can set one with `rd 10.255.0.11:10010` under `vni 10010` if you prefer readable values.

The automatic RT is `<AS>:<VNI>` (RFC 8365 §5.1.2.1 describes the same idea with a 2-byte AS), which suits fabrics where every leaf shares one AS. With per-leaf ASNs, set the RT explicitly (as here) or use `autort rfc8365-compatible`. Other platforms make the same choice in their own words: Nokia SR Linux derives the RD from the system address and an EVI number and lets you set the RT under `bgp-vpn`; Arista switches set both under `router bgp` / `vlan 10`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-3-imet-frr
```

## Security lens

- Under ingress replication, a single broadcast storm from a compromised host on `leaf1` multiplies by the number of remote VTEPs in the Type 3 flood list, amplifying traffic across the underlay.
- A misconfigured Route Target (import or export) can accidentally merge two separate tenants' broadcast domains across the fabric.
- Notice it: `show evpn vni 10010` lists an unexpected remote VTEP, or `show bgp l2vpn evpn route type multicast` shows an unfamiliar originator.
- Stop it: apply storm-control rate limits on host access ports, enable EVPN ARP suppression (`neigh_suppress` on the VXLAN bridge port) so leaves answer known ARP requests locally, and generate Route Targets from automation templates rather than manual typing.

## Further consideration

1. At 10 leaves ingress replication makes 9 copies per broadcast; at 400 leaves in one shared Layer 2 segment it makes 399 copies on one uplink. When do operators switch to underlay multicast for BUM traffic, and why do most designs still stick with ingress replication plus ARP suppression?
2. Every VNI uses both a Route Distinguisher (`10.255.0.11:2`) and a Route Target (`65500:10010`). What breaks at the spine Route Reflector if `leaf1` and `leaf2` accidentally share the *same* RD?
3. If you had left the Route Targets automatic, which RT would `leaf1` export and `leaf2` import, and what would `show evpn vni 10010` on each leaf show after the next lab?

## Reference

- [RFC 7432 §7.3 & §7.9](https://www.rfc-editor.org/rfc/rfc7432#section-7.3): EVPN Route Type 3 (IMET) and Route Distinguisher / Route Target semantics
- [RFC 8365 §5.1](https://www.rfc-editor.org/rfc/rfc8365#section-5.1): VXLAN encapsulation extended community (Tunnel Type 8), ingress replication, and auto-derived RTs
- [RFC 9012 §3.1](https://www.rfc-editor.org/rfc/rfc9012#section-3.1): BGP Tunnel Encapsulation Attribute and Tunnel Type registry
- [FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html): `advertise-all-vni`, per-VNI `rd` and `route-target`, `autort rfc8365-compatible`
