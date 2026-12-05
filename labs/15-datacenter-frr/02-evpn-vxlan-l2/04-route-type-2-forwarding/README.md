# Route Type 2 (MAC/IP) and VXLAN forwarding

## Scenario

`leaf1` is now advertising its Route Type 3 Inclusive Multicast Ethernet Tag (IMET) route for VXLAN Network Identifier (VNI) `10010`, waiting for `leaf2` to turn on Ethernet Virtual Private Network (EVPN) for the same VNI.

Once `leaf2` joins with matching Route Target `65500:10010`, both Virtual Extensible LAN (VXLAN) nodes—each acting as a VXLAN Tunnel Endpoint (VTEP) for this stretched Local Area Network (LAN)—populate their flood lists and can advertise host Media Access Control (MAC) and Internet Protocol (IP) reachability in Border Gateway Protocol (BGP). In this lab you complete `leaf2` and watch EVPN Route Type 2 drive VXLAN unicast forwarding between `h1` and `h2`.

| Node | Role | VTEP address | Host | Subnet (VNI `10010`) |
|------|------|---------|------|----------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `h1` | `192.168.10.10/24` |
| `leaf2` | Leaf / VTEP | `10.255.0.12` | `h2` | `192.168.10.20/24` |

## Concepts for this lab

In the previous lab `leaf1` originated Route Type 3 (IMET) for VNI `10010` (`dc-reading-vxlan-evpn-l2` covers the full EVPN Layer 2 architecture). Here you complete `leaf2` and watch **EVPN Route Type 2 (MAC/IP Advertisement)** replace data-plane flooding with unicast VXLAN forwarding.

### EVPN Route Type 2 and control-plane MAC learning

When `leaf1` hears `h1`'s Address Resolution Protocol (ARP) frame on `eth3`, the bridge `br10` learns `h1`'s MAC locally via standard Ethernet data-plane source learning, subject to the normal 300-second ageing timer. `zebra` sees the new entry in the bridge's forwarding database (FDB) and reports it to `bgpd`, which immediately originates an **EVPN Route Type 2 (MAC/IP Advertisement)** (Request for Comments (RFC) 7432 §7.2) so every remote VTEP in VNI `10010` learns where `h1` lives without waiting for unknown-unicast flooding.

Each Route Type 2 Network Layer Reachability Information (NLRI) carries the leaf's **Route Distinguisher (RD)** (`10.255.0.11:2`), a 10-byte **Ethernet Segment Identifier (ESI)** (all zeros `00:00:...:00` for a single-homed server), the **Ethernet Tag ID** (`0`), the 48-bit **MAC Address**, an optional **IP Address** (filled in when the leaf knows an IP that belongs to that MAC), and a 24-bit **Multiprotocol Label Switching (MPLS) Label1** field carrying Layer 2 VNI `10010` (RFC 8365 §5.1). The route's BGP Next Hop is `10.255.0.11` (preserved by the spine Route Reflector) and it is tagged with `RT:65500:10010` plus the VXLAN encapsulation extended community (Tunnel Type `8`, `ET:8`).

```figure
type: header
title: EVPN Route Type 2, MAC/IP Advertisement (RFC 7432 §7.2), from leaf1 for h1
fields:
  - {name: Route Type, bits: 8, value: 2, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:2", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: MAC Address Length, bytes: 1, value: 48, about: "Length in bits of the MAC address that follows"}
  - {name: MAC Address, bytes: 6, highlight: true, about: "The host MAC address being advertised"}
  - {name: IP Address Length, bytes: 1, about: "Length in bits of the IP address that follows: 0, 32 (IPv4) or 128 (IPv6)"}
  - {name: IP Address, bytes: "0-16", about: "Optional host IP address: absent, 4 bytes (IPv4) or 16 bytes (IPv6)"}
  - {name: MPLS Label1, bytes: 3, value: 10010, highlight: true, about: "Carries the Layer 2 VNI of the MAC-VRF in EVPN over VXLAN"}
  - {name: MPLS Label2, bytes: "0-3", about: "Optional second label, used for Layer 3 (routed) forwarding"}
```

When `leaf2` imports this route for VNI `10010`, `zebra` installs `h1`'s MAC into the kernel twice over: in `br10`'s FDB pointing at the port `vxlan10010`, and in `vxlan10010`'s own table with `dst 10.255.0.11`. Both entries carry the `extern_learn` flag, which means "learned by a control plane, not by this bridge": the bridge never ages them out or overwrites them from traffic. They stay until `leaf1` withdraws the BGP route, after `h1` ages out locally or `eth3` goes down.

If `h1` later migrates live from `leaf1` to `leaf2` while keeping the same MAC address, EVPN resolves ownership deterministically using the **MAC Mobility Extended Community** (RFC 7432 §15). `leaf2` detects that a MAC it previously knew via EVPN has appeared on a local port, increments its mobility sequence number (from `0` to `1`), and advertises a new Route Type 2; `leaf1` sees the higher sequence number, withdraws its older route, and points its bridge table toward `leaf2` without transient loops. FRR shows those numbers in the `Seq #'s` column of `show evpn mac vni 10010`.

Two optional RFC 7432 extensions build directly on Route Type 2 in production fabrics. **ARP suppression** (RFC 7432 §10) uses the optional IP address inside Route Type 2 to populate a proxy-ARP cache on every remote leaf, allowing `leaf1` to answer `h1`'s ARP request for `h2` locally instead of flooding it via Route Type 3 (on Linux, `neigh_suppress on` on the VXLAN bridge port). **MAC duplication detection** (RFC 7432 §15.1) watches for a MAC oscillating across leaves faster than a threshold (for example, 5 moves in 180 seconds) and freezes it to protect the control plane from bridging loops or spoofing attacks (`dup-addr-detection` under `address-family l2vpn evpn` on FRR).

### Reading the `show` output in this lab

`show evpn vni 10010` on `leaf1` ends with the flood list:

| Line | Meaning |
|---|---|
| `Remote VTEPs for this VNI:` | Every remote VTEP learned from a Route Type 3 IMET route |
| `10.255.0.12 flood: HER` | Send a copy of every broadcast, unknown-unicast and multicast (BUM) frame to `10.255.0.12` by head-end (ingress) replication |

`show evpn mac vni 10010` is `zebra`'s MAC table for the VNI:

| Column | Meaning |
|---|---|
| `MAC` | 48-bit host MAC address |
| `Type` | `local` (learned by the bridge on a local port) vs `remote` (installed from a BGP Route Type 2) |
| `Intf/Remote ES/VTEP` | Local access port (`eth3`) or the remote VTEP (`10.255.0.12`) |
| `Seq #'s` | MAC Mobility sequence numbers, local/remote (`0/0` until the MAC moves) |

`bridge fdb show dev vxlan10010` is what the kernel actually forwards with: `00:00:00:00:00:00 dst 10.255.0.12 self permanent` is the flood-list entry, and `<h2 MAC> dst 10.255.0.12 self extern_learn` is the unicast entry from Route Type 2.

## Before you start

- `dc-evpn-vxlan-l2-route-type-3-imet-frr`: Route Type 3 IMET and ingress replication on `leaf1`.

## How control-plane MAC learning replaces blind flooding

Once `leaf2` turns on EVPN for VNI `10010` with matching Route Target `65500:10010`, both leaves exchange Route Type 3 IMET updates and add each other to their ingress-replication flood list. Trace what happens the first time `h1` pings `h2`:

1. `h1` broadcasts an ARP request for `192.168.10.20` on `leaf1 eth3`.
2. `leaf1` learns `h1`'s MAC locally (`local`), advertises it in a **BGP EVPN Route Type 2 (MAC/IP Advertisement)** (RFC 7432 §7.2) with VNI `10010` and next hop `10.255.0.11`, and replicates the ARP broadcast inside VXLAN to `10.255.0.12`.
3. `leaf2` strips the VXLAN header, forwards the ARP to `h2`, receives `h2`'s unicast ARP reply, learns `h2`'s MAC locally, and advertises `h2`'s **Route Type 2** back to `leaf1`.
4. Every Internet Control Message Protocol (ICMP) echo request and reply now travels as **unicast VXLAN (User Datagram Protocol (UDP) port 4789)** straight between `10.255.0.11` and `10.255.0.12`—zero flooding.

```show
title: EVPN Type 2 MAC learning and VXLAN unicast forwarding
text: After Task 1, run Ping h1 → h2 from Tests while Live mode animates real VXLAN UDP/4789 packets on leaf1–spine1.
live: {link: "leaf1:eth1", filter: "udp port 4789", label: "VXLAN VNI 10010", color: "#e8590c"}
simulate:
  - {path: [leaf2, spine1, leaf1], label: "EVPN Type 3 IMET (10.255.0.12)", at: 0, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine1, leaf2, h2], label: "VXLAN ARP Broadcast", at: 1.4, color: "#2b8a3e"}
  - {path: [leaf1, spine1, leaf2], label: "EVPN Type 2 MAC (h1)", at: 2.2, color: "#1c7ed6"}
  - {path: [leaf2, spine1, leaf1], label: "EVPN Type 2 MAC (h2)", at: 3.0, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine1, leaf2, h2], label: "VXLAN ICMP Echo", at: 4.2, color: "#e8590c"}
  - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN ICMP Reply", at: 5.5, color: "#c2255c"}
```

**Predict.** After `leaf2` turns on EVPN for VNI `10010` and `h1` pings `h2`, what MAC `Type` will `leaf1` show for `h1` vs `h2`, and what will `h1`'s ARP table (`ip neigh`) show for `192.168.10.20`?

**Task 1.** On `leaf2`, turn on `advertise-all-vni` and give VNI `10010` the import and export Route Target `65500:10010`.

```on:leaf2
configure terminal
router bgp 65102
 address-family l2vpn evpn
  advertise-all-vni
  vni 10010
   route-target import 65500:10010
   route-target export 65500:10010
  exit-vni
 exit-address-family
end
```

Run **Ping h1 → h2 across VXLAN VNI 10010** from **Tests** (or below), then inspect the flood list, MAC table, and EVPN Type 2 routes on `leaf1`:

```bash on:h1
ping -c 3 -W 1 192.168.10.20
ip neigh show dev eth1
```

```text
64 bytes from 192.168.10.20: icmp_seq=1 ttl=64 time=0.088 ms
...
3 packets transmitted, 3 received, 0% packet loss, time 2064ms
192.168.10.20 lladdr aa:c1:ab:e4:2b:c4 REACHABLE
```

`ttl=64`: the reply crossed no router as far as `h1` can tell, and `h1` holds `h2`'s own MAC in its ARP table.

```on:leaf1
show evpn vni 10010
show evpn mac vni 10010
show bgp l2vpn evpn route type macip
```

```vendors
eos:
  cmd: |
    show mac address-table dynamic
    show bgp evpn route-type mac-ip
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

The flood list now names `leaf2`, and the MAC table holds one local and one remote host:

```text
 Remote VTEPs for this VNI:
  10.255.0.12 flood: HER

MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
aa:c1:ab:b1:8f:ff local        eth3                                 0/0
aa:c1:ab:e4:2b:c4 remote       10.255.0.12                          0/0
```

The Type 2 routes (trimmed to the MAC-only ones):

```text
Route Distinguisher: 10.255.0.11:2
 *>  [2]:[0]:[48]:[aa:c1:ab:b1:8f:ff]
                    10.255.0.11                        32768 i
                    ET:8 RT:65500:10010
Route Distinguisher: 10.255.0.12:2
 *>  [2]:[0]:[48]:[aa:c1:ab:e4:2b:c4]
                    10.255.0.12              0    100      0 i
                    RT:65500:10010 ET:8
 *=  [2]:[0]:[48]:[aa:c1:ab:e4:2b:c4]
                    10.255.0.12              0    100      0 i
                    RT:65500:10010 ET:8
```

`h1`'s MAC under `leaf1`'s own RD has weight `32768`, FRR's mark for a locally originated route. `h2`'s MAC arrived twice, once through each spine Route Reflector, with the next hop still `10.255.0.12`. The NLRI reads `[2]:[EthTag]:[MAC length]:[MAC]`.

The full output also shows a second Type 2 route per host whose NLRI ends in `[128]:[fe80::…]`: the same MAC paired with the host's IPv6 link-local address. Those are MAC+IP routes (the optional IP Address field filled in). `zebra` takes MAC+IP bindings from the kernel's neighbor table on the bridge: the hosts' IPv6 Neighbor Discovery messages leave entries for their link-local addresses on `br10` (`ip neigh show dev br10`; FRR's view is `show evpn arp-cache vni 10010`), while no IPv4 binding shows up there: `br10` has no IPv4 address in this lab, so the leaf takes no part in ARP and keeps no IPv4 neighbors. Integrated Routing and Bridging (IRB) and ARP suppression, in the next series, rely on them.

Finally, look at what the kernel forwards with:

```bash on:leaf1
bridge fdb show dev vxlan10010
```

```text
aa:c1:ab:e4:2b:c4 vlan 1 extern_learn master br10
aa:c1:ab:e4:2b:c4 extern_learn master br10
00:00:00:00:00:00 dst 10.255.0.12 self permanent
aa:c1:ab:e4:2b:c4 dst 10.255.0.12 self extern_learn
```

The first two lines are `br10`'s entries ("`h2`'s MAC is behind port `vxlan10010`"); the last two are the VXLAN device's own table: the all-zeros flood entry from Route Type 3 and `h2`'s unicast entry from Route Type 2, both pointing at `10.255.0.12`.

Open **Capture** on `leaf1–spine1` with the **VXLAN** preset (`udp port 4789`) while running **Ping h1 → h2** to see the outer IP header (`10.255.0.11 → 10.255.0.12`), UDP port `4789`, `VNI: 10010`, and the untouched inner Ethernet + ICMP frame inside:

```text
IP 10.255.0.11.48201 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 10010
IP 192.168.10.10 > 192.168.10.20: ICMP echo request, id 2690, seq 1, length 64
IP 10.255.0.12.48201 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 10010
IP 192.168.10.20 > 192.168.10.10: ICMP echo reply, id 2690, seq 1, length 64
```

`flags [I]` is the VXLAN `I` flag; `48201` is the outer source port, a hash of the inner flow.

**Optional: entropy and ECMP.** Run **Multi-flow VXLAN test h1 → h2 (4 flows, 5 s)** while capturing on `leaf1–spine1`: each of the four Transmission Control Protocol (TCP) flows gets its own outer source port, the entropy that spines and hardware VTEPs hash on. You'll also notice that all four flows leave `leaf1` through `eth1`, even though `leaf1` has two equal-cost multi-path (ECMP) routes to `10.255.0.12`. The Linux VXLAN driver looks up the route to each remote VTEP once and caches it, so all of `leaf1`'s tunnel traffic toward one VTEP takes one uplink. Hardware VTEPs hash every packet; a Linux VTEP spreads load only across different remote VTEPs.

### What happened

When `leaf2` turned on EVPN, both leaves imported each other's Route Type 3 IMET routes into their flood lists, enabling ingress replication for `h1`'s ARP broadcast. As soon as `h1` and `h2` spoke, each leaf learned its local host via data-plane source MAC learning (`local`) and learned the remote host via BGP EVPN Route Type 2 (`remote`), installed in the kernel as `extern_learn` entries pointing at VTEP `10.255.0.12` / `10.255.0.11`. From `h1` and `h2`'s perspective, `ip neigh` shows they sit on the same Layer 2 (L2) wire—unaware of the routed Layer 3 (L3) fabric underneath.

> **Think about it:** Suppose `h1` disconnects from `leaf1` and migrates live to a new port on `leaf2` while keeping the same MAC address. How does EVPN stop `leaf1` and `leaf2` from fighting over who owns that MAC (hint: RFC 7432 MAC Mobility extended community, and the `Seq #'s` column)?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-2-forwarding-frr
```

## Security lens

- A compromised host that spoofs another server's MAC address on `leaf2` triggers a Route Type 2 update that pulls traffic for that MAC away from `leaf1` (MAC hijacking) or causes rapid MAC-move churn across the control plane.
- Flooding the access port with thousands of random source MAC addresses generates thousands of EVPN Type 2 BGP updates, threatening control-plane memory on every leaf in the tenant.
- Notice it: `show evpn mac vni 10010` shows a MAC flipping between `local` and `remote` (with rising `Seq #'s`), or an unusually high MAC count; `show evpn mac vni 10010 duplicate` lists MACs FRR has frozen.
- Stop it: enable EVPN MAC duplication detection (RFC 7432 §15.1, `dup-addr-detection` on FRR) to freeze flapping MACs, set per-port MAC limits on host interfaces, and enable ARP inspection / static bindings for sensitive servers.

## Further consideration

1. Even with EVPN Route Type 2 advertising every MAC, why did `h1`'s first ARP request still have to flood across VXLAN via Route Type 3, and how does EVPN ARP suppression reduce that flooding?
2. Why do remote MAC entries carry `extern_learn` and never age out locally after 300 seconds, while local ones do?
3. All of `leaf1`'s VXLAN traffic to `leaf2` used one uplink. Would that still be true with a third leaf, and what would change if the spines were hardware switches hashing on the outer UDP source port?

## Reference

- [RFC 7432 §7.2 & §15](https://www.rfc-editor.org/rfc/rfc7432#section-7.2): EVPN Route Type 2 (MAC/IP Advertisement) and MAC mobility / duplication detection
- [RFC 8365 §5.1](https://www.rfc-editor.org/rfc/rfc8365#section-5.1): VNI encoding in EVPN Route Type 2 for VXLAN
- [FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html): `show evpn mac`, `extern_learn` entries, and duplicate address detection
