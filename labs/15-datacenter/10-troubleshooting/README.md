# Data center fabric troubleshooting

## Scenario

An Ethernet Virtual Private Network (EVPN)–Virtual Extensible LAN (VXLAN) leaf-spine fabric has just finished a maintenance window, and four incident tickets have landed in your queue. The fabric has two spines (`spine1`, `spine2` acting as EVPN Route Reflectors (RRs) in overlay Autonomous System Number (ASN) `65500`, underlay ASN `65000`), three leaves (`leaf1`, `leaf2`, `leaf3`), and three servers:

- `h1` (`192.168.10.10/24`, `vlan10`) is dual-homed via Link Aggregation Control Protocol (LACP) `bond0` across `leaf1` and `leaf2`.
- `h2` (`192.168.10.20/24`, `vlan10`) is single-homed to `leaf3`.
- `h3` (`192.168.20.30/24`, `vlan20`) is single-homed to `leaf3`.

All four tickets are independent faults somewhere in the fabric. Diagnose each symptom from the live state tables, fix only what is broken, and verify with `labctl check`.

| Node | Role | Underlay ASN | Loopback / VTEP (VXLAN Tunnel Endpoint) | Tenant Services |
|------|------|--------------|-----------------|-----------------|
| `spine1` | Spine / EVPN RR | `65000` | `10.255.0.1/32` | Underlay + EVPN RR |
| `spine2` | Spine / EVPN RR | `65000` | `10.255.0.2/32` | Underlay + EVPN RR |
| `leaf1` | Multihomed Leaf 1 | `65101` | `10.255.0.11/32` | `vlan10` (L2 VNI (VXLAN Network Identifier) `10010`), `irb0.10` (`192.168.10.1/24`), `tenant-a` (L3 VNI `50000`) |
| `leaf2` | Multihomed Leaf 2 | `65102` | `10.255.0.12/32` | `vlan10` (L2 VNI `10010`), `irb0.10` (`192.168.10.1/24`), `tenant-a` (L3 VNI `50000`) |
| `leaf3` | Compute Leaf 3 | `65103` | `10.255.0.13/32` | `vlan10` (L2 VNI `10010`), `vlan20` (L2 VNI `10020`), `irb0.10` (`192.168.10.1/24`), `irb0.20` (`192.168.20.1/24`), `tenant-a` (L3 VNI `50000`) |
| `h1` | Dual-homed Server | — | — | `bond0` `192.168.10.10/24` (gw `192.168.10.1`) |
| `h2` | Server (`vlan10`) | — | — | `eth1` `192.168.10.20/24` (gw `192.168.10.1`) |
| `h3` | Server (`vlan20`) | — | — | `eth1` `192.168.20.30/24` (gw `192.168.20.1`) |

## Concepts for this lab

This troubleshooting lab spans every layer of a modern EVPN-VXLAN data center fabric. For deep dives on each layer, see `dc-reading-clos-underlay`, `dc-reading-vxlan-evpn-l2`, `dc-reading-evpn-irb-border`, and `dc-reading-evpn-multihoming`. Below is the diagnostic model and protocol reference you need to isolate faults methodically.

### The four-layer EVPN-VXLAN dependency stack

Every overlay service in a data center fabric rests on the layers beneath it, so troubleshooting must proceed strictly from the bottom up. Fixing a symptom at Layer 4 before verifying Layers 1 through 3 wastes time because an upper-layer failure is often just a side effect of a broken foundation.

**Layer 1 — Underlay routing and Equal-Cost Multi-Path (ECMP):** Every leaf peers with every spine over `/31` External Border Gateway Protocol (eBGP) links (`ipv4-unicast`) to exchange `/32` VTEP loopbacks. A healthy leaf learns two valid paths in its Border Gateway Protocol (BGP) Routing Information Base (RIB) and installs both spine uplinks (`ethernet-1/1.0` and `ethernet-1/2.0`) in its `default` Forwarding Information Base (FIB) for every remote VTEP loopback, spreading flows across both spines.

**Layer 2 — Overlay Internal BGP (iBGP) EVPN control plane:** Each leaf peers from `system0` to `spine1` (`10.255.0.1`) and `spine2` (`10.255.0.2`) in overlay AS `65500` (`Address Family Identifier (AFI) 25 / Subsequent Address Family Identifier (SAFI) 70`, Request for Comments (RFC) 7432 §7). Because the spines act as Route Reflectors (RRs) without rewriting BGP next hops, every leaf sees every remote VTEP loopback directly as the overlay next hop.

**Layer 3 — Layer 2 Media Access Control Virtual Routing and Forwarding (MAC-VRF) and EVPN multihoming:** Each stretched Virtual LAN (VLAN) binds local access ports (or LACP Link Aggregation Groups (LAGs)) and a `bridged` VXLAN interface into a `mac-vrf`. Leaves discover remote flood-list peers via **Route Type 3 (Inclusive Multicast Ethernet Tag (IMET))** and exchange host Media Access Control (MAC) addresses via **Route Type 2 (MAC/IP)**. Multihomed leaves coordinate a shared access segment using **Route Type 4 (Ethernet Segment)** for Designated Forwarder (DF) election and **Route Type 1 (Ethernet Auto-Discovery (A-D))** for Aliasing and Mass Withdraw (RFC 7432 §8).

**Layer 4 — Layer 3 Internet Protocol Virtual Routing and Forwarding (IP-VRF) and symmetric Integrated Routing and Bridging (IRB):** Distributed anycast gateways (`irb0.x`) bridge a `mac-vrf` to a tenant `ip-vrf` (RFC 9135 §3–§5), letting every host route at its directly attached leaf. Leaves exchange tenant subnets as **Route Type 5 (IP Prefix)** over a shared routed L3 VNI (`50000`, RFC 9136 §4.4), carrying each leaf's Router's MAC (RMAC) so the egress leaf performs a second IP lookup inside the tenant VRF.

`vlan10` has its gateway `irb0.10` on all three leaves, so every leaf holds `192.168.10.0/24` as a local subnet. To still route straight to the leaf where a `vlan10` server sits, each leaf turns the servers it has learned by Address Resolution Protocol (ARP) into `/32` host routes (`arp host-route populate dynamic` on `irb0.10`) and advertises them as Route Type 5 too: `leaf3`'s `tenant-a` table shows `192.168.10.10/32` as a `bgp-evpn` route from `leaf1` or `leaf2` (whichever learned `h1`'s ARP entry; this varies per run).

### Comparing a working leaf against a failing leaf

In a symmetric Clos fabric, leaves serving the same tenant should display mirror-image state tables. Whenever a ticket affects one leaf or one service, compare three views side by side between a healthy leaf and the affected leaf rather than guessing at configuration lines.

Start in the **control plane** by checking the BGP EVPN route tables (`route-type 1`, `2`, `3`, `4`, or `5`) on both the spine Route Reflector and the affected leaf to see whether the expected route was originated, reflected, and received. Next, inspect **service policy and bindings** (`info network-instance …` and `show system network-instance …`) to verify that every participating leaf aligns on the same virtual switch, tunnel, and segment definitions. Finally, check the **data plane** (`route-table`, `multicast-destinations`, `mac-table`, and `show interface`) to confirm that control-plane state was actually programmed into the active hardware or kernel forwarding tables.

A route sitting in the spine's BGP table does not guarantee end-to-end forwarding on a leaf, and a `session established` status does not guarantee active ECMP or imported tenant routes. Isolating the exact boundary where state stops—between RIB and FIB, between spine RR and leaf VRF, or between local port and gateway—pinpoints the root cause.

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

## Before you start

Finish the five data center series: `dc-leaf-spine-underlay-ebgp-underlay` through `dc-leaf-spine-underlay-fast-failover`, `dc-evpn-vxlan-l2-evpn-overlay` through `dc-evpn-vxlan-l2-route-type-2-forwarding`, `dc-evpn-irb-anycast-gateways` through `dc-evpn-irb-route-type-5-forwarding`, `dc-evpn-multihoming-mc-lag-no-peer-link` through `dc-evpn-multihoming-aliasing-mass-withdraw`, and `dc-border-leaf-vrf-lite-handoff` through `dc-border-leaf-default-route-injection`.

## Part 1 — Divide by layer before touching config

### Why layered isolation beats guessing

Because an EVPN-VXLAN fabric stacks underlay routing, overlay BGP, Layer 2 switching/multihoming, and Layer 3 IRB on top of each other, fixing a top-layer symptom before verifying the layers underneath wastes time. Always verify from Layer 1 upward and compare state across leaves before making any configuration edit.

```mermaid
flowchart TD
  L1["1. Underlay eBGP & ECMP<br/>default route-table + BGP"] --> L2["2. Overlay iBGP EVPN<br/>EVPN sessions & RT-1/2/3/4/5"]
  L2 --> L3["3. L2 MAC-VRF & Multihoming<br/>flood list, MAC table, ES/DF"]
  L3 --> L4["4. L3 IP-VRF & IRB<br/>irb0 state, tenant-a routes"]
```

**Predict.** If a leaf loses underlay reachability to a remote VTEP loopback, which of the four layers above break at the same time—and why does checking Layer 1 first save you from chasing overlay symptoms?

## Part 2 — Ticket 1: Underlay load imbalance on `leaf3`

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

Start your investigation on `leaf3`:

```on:leaf3
show network-instance default protocols bgp neighbor
show network-instance default protocols bgp routes ipv4 prefix 10.255.0.11/32
show network-instance default route-table ipv4-unicast prefix 10.255.0.11/32
```

**Task 1.** Diagnose why `leaf3` uses only one spine in the underlay and restore active-active two-path ECMP on `leaf3` toward `leaf1` (`10.255.0.11/32`) and `leaf2` (`10.255.0.12/32`).

### Verify your fix

Confirm `show network-instance default route-table ipv4-unicast prefix 10.255.0.11/32` on `leaf3` lists both `ethernet-1/1.0` and `ethernet-1/2.0`. Explain to yourself *why* the BGP table held two valid paths while the FIB used only one.

## Part 3 — Ticket 2: Multihoming split between `leaf1` and `leaf2`

### Symptom

Server `h1`'s LACP `bond0` shows both `eth1` and `eth2` up, yet `leaf1` and `leaf2` do not appear as peers in each other's DF candidate list for `es-h1`, and `spine1`'s EVPN Route Type 4 table does not show both leaves sharing a single segment.

```mermaid
flowchart TD
  L1["leaf1 · es-h1<br/>sees only self"] --- H1["h1 · bond0"]
  L2["leaf2 · es-h1<br/>sees only self"] --- H1
```

**Predict.** If `h1`'s LACP `bond0` has both links active, which EVPN control-plane table on `spine1` proves whether `leaf1` and `leaf2` are advertising the same segment?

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

**Task 2.** Diagnose why `leaf1` and `leaf2` are not peering on the same EVPN Ethernet Segment for `h1` and restore All-Active multihoming with a single elected DF.

### Verify your fix

Confirm `show system network-instance ethernet-segments detail` on `leaf1` lists both `10.255.0.11 (DF)` and `10.255.0.12` as candidates for `vlan10`, and explain how Route Type 4 auto-discovery scopes peering to the right leaves.

## Part 4 — Ticket 3: Stretched Layer 2 (`vlan10`) unreachable between `h1` and `h2`

### Symptom

`h1` (`192.168.10.10`) and `h2` (`192.168.10.20`) belong to the same Layer 2 broadcast domain (`vlan10`, VNI `10010`), yet **Ticket 3 test: Ping h1 → h2 (vlan10 L2)** fails with 100% packet loss.

```mermaid
flowchart LR
  H1["h1 · .10.10"] --- L12["leaf1 / leaf2<br/>vlan10"]
  L12 -.-x|"no L2 reachability"| L3["leaf3<br/>vlan10"]
  L3 --- H2["h2 · .10.20"]
```

**Predict.** Before an initial Address Resolution Protocol (ARP) broadcast from `h1` can reach `h2`, what must appear in `leaf3`'s VXLAN `multicast-destinations` table for `vlan10`?

Start your investigation by comparing `vlan10`'s VXLAN flood list, MAC table, EVPN Route Type 3 table, and service configuration across `leaf1` and `leaf3`:

```on:leaf3
show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
show network-instance vlan10 bridge-table mac-table all
info network-instance vlan10
```

**Task 3.** Diagnose why `vlan10` is isolated between `leaf3` and `leaf1`/`leaf2`, and restore Layer 2 VXLAN reachability between `h1` and `h2`.

### Verify your fix

Run `ping -c 3 -W 1 192.168.10.20` on `h1` and verify `leaf3`'s `multicast-destinations` now includes both `10.255.0.11` and `10.255.0.12`. Explain why `leaf3` had an empty flood list for `vlan10` before your fix.

## Part 5 — Ticket 4: Inter-subnet routing broken for `h3` (`vlan20`)

### Symptom

Server `h3` (`192.168.20.30/24`, in `vlan20` on `leaf3`) cannot ping its own default gateway `192.168.20.1` or reach `h1` (`192.168.10.10`) in `vlan10`. `h2` (`192.168.10.20`, `vlan10`), on the same leaf as `h3`, cannot reach `h3` either.

```mermaid
flowchart LR
  H3["h3 · .20.30"] -.-x|"gw .20.1 unreachable"| L3["leaf3<br/>vlan20 / irb0.20 / tenant-a"]
  L3 -.->|"L3 VNI 50000"| L1["leaf1<br/>vlan10"]
```

**Predict.** If `h3` cannot even ping its directly attached anycast gateway `192.168.20.1` on `leaf3`, should you inspect `leaf3`'s local IRB and VRF state first, or `spine1`'s EVPN table first?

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

| Diagnostic area | SR Linux 25.10 command | What it tells you |
|---|---|---|
| **Underlay ECMP** | `show network-instance default route-table ipv4-unicast prefix <ip/32>` | Whether both spine uplinks (`ethernet-1/1.0`, `ethernet-1/2.0`) are active in the FIB |
| **Multihoming / DF** | `show system network-instance ethernet-segments detail` | Operational redundancy mode, DF algorithm, and which VTEPs are DF candidates |
| **L2 VXLAN flood list** | `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` | Whether Route Type 3 IMET routes were imported from remote VTEPs |
| **IRB & L3 VRF** | `show interface irb0.<id>` and `show network-instance tenant-a route-table ipv4-unicast summary` | Operational state of the IRB and active local plus `bgp-evpn` Type 5 routes |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-troubleshooting
```

## Further consideration

1. **Silent vs loud EVPN failures:** Notice that none of the four faults in this lab tore down a BGP session—every underlay and overlay BGP session stayed `established` the entire time. What telemetry counters or automated checks (such as expected ECMP path count, DF candidate count, or VXLAN flood-list size) catch silent control-plane mismatches before customers report them?
2. **Preventing configuration drift across leaves:** On a 100-leaf fabric hosting hundreds of tenant services, manual per-leaf edits inevitably introduce inconsistencies between peers. How does model-driven configuration as code (`auto-config-as-code`) enforce consistency across every leaf before changes hit production?
3. **Control-plane vs data-plane verification:** A BGP route present on a spine Route Reflector does not guarantee end-to-end forwarding on a leaf. What sequence of checks proves a route moved all the way from BGP RIB into the active VRF FIB or bridge table?

## Reference

- [RFC 7938 §5](https://www.rfc-editor.org/rfc/rfc7938#section-5): Underlay eBGP design and ECMP in Clos fabrics
- [RFC 7432 §7–§8](https://www.rfc-editor.org/rfc/rfc7432#section-7): BGP EVPN route types, MAC-VRFs, and All-Active multihoming
- [RFC 8365 §5 & §8](https://www.rfc-editor.org/rfc/rfc8365#section-5): VXLAN EVPN encapsulation, ingress replication, and multihoming
- [RFC 9135 §3–§5](https://www.rfc-editor.org/rfc/rfc9135#section-3): EVPN distributed anycast gateways and symmetric IRB
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 IP Prefix advertisements
- [Nokia SR Linux 25.10 EVPN Troubleshooting Reference](https://documentation.nokia.com/srlinux/): EVPN, VXLAN, Ethernet Segment, and IRB operational show commands
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): A Border Gateway Protocol 4 (BGP-4)
- [RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456#section-10): BGP Route Reflection
