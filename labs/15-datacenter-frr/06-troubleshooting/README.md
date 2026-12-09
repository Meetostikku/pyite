# Data center fabric troubleshooting

## Scenario

An Ethernet Virtual Private Network (EVPN) and Virtual Extensible LAN (VXLAN) leaf-spine fabric has just finished a maintenance window, and four incident tickets have landed in your queue. Every switch runs FRR on Linux. The fabric has two spines (`spine1`, `spine2`, which act as EVPN Route Reflectors (RRs) for overlay Autonomous System Number (ASN) `65500`, with underlay ASN `65000`), three leaves (`leaf1`, `leaf2`, `leaf3`), and three servers:

- `h1` (`192.168.10.10/24`, `vlan10`) is dual-homed with a Link Aggregation Control Protocol (LACP) bond, `bond0`, across `leaf1` and `leaf2`.
- `h2` (`192.168.10.20/24`, `vlan10`) is single-homed to `leaf3`.
- `h3` (`192.168.20.30/24`, `vlan20`) is single-homed to `leaf3`.

The four tickets are independent faults somewhere in the fabric. Diagnose each symptom from the live state tables, fix only what is broken, and verify with `labctl check`.

| Node | Role | Underlay ASN | Loopback / VTEP (VXLAN Tunnel Endpoint) | Tenant services |
|------|------|--------------|-----------------|-----------------|
| `spine1` | Spine / EVPN RR | `65000` | `10.255.0.1/32` | Underlay + EVPN RR |
| `spine2` | Spine / EVPN RR | `65000` | `10.255.0.2/32` | Underlay + EVPN RR |
| `leaf1` | Multihomed leaf 1 | `65101` | `10.255.0.11/32` | `br10` (L2 VNI (VXLAN Network Identifier) `10010`, gateway `192.168.10.1/24`), `bond1` to `h1`, VRF `tenant-a` (L3 VNI `50000`) |
| `leaf2` | Multihomed leaf 2 | `65102` | `10.255.0.12/32` | `br10` (L2 VNI `10010`, gateway `192.168.10.1/24`), `bond1` to `h1`, VRF `tenant-a` (L3 VNI `50000`) |
| `leaf3` | Compute leaf 3 | `65103` | `10.255.0.13/32` | `br10` (L2 VNI `10010`, gateway `192.168.10.1/24`), `br20` (L2 VNI `10020`, gateway `192.168.20.1/24`), VRF `tenant-a` (L3 VNI `50000`) |
| `h1` | Dual-homed server | — | — | `bond0` `192.168.10.10/24` (gateway `192.168.10.1`) |
| `h2` | Server (`vlan10`) | — | — | `eth1` `192.168.10.20/24` (gateway `192.168.10.1`) |
| `h3` | Server (`vlan20`) | — | — | `eth1` `192.168.20.30/24` (gateway `192.168.20.1`) |

On every leaf the pieces are the Linux devices you built in the FRR data center series: a bridge per Media Access Control Virtual Routing and Forwarding instance (MAC-VRF, `br10`, `br20`), a VXLAN device per VNI (`vxlan10010`, `vxlan10020`, `vxlan50000`), a bridge `br50000` for the L3 VNI, and a VRF device `tenant-a` bound to routing table `1001`. FRR (zebra) reads them over netlink, and `bgpd` advertises them in EVPN.

## Concepts for this lab

This troubleshooting lab spans every layer of an EVPN-VXLAN data center fabric. For deep dives on each layer, see `dc-reading-clos-underlay`, `dc-reading-vxlan-evpn-l2`, `dc-reading-evpn-irb-border`, and `dc-reading-evpn-multihoming`. Below is the diagnostic model and the FRR and Linux commands you need to isolate faults methodically.

### The four-layer EVPN-VXLAN dependency stack

Every overlay service rests on the layers beneath it, so troubleshoot from the bottom up. Fixing a symptom at layer 4 before checking layers 1 to 3 wastes time, because an upper-layer failure is often a side effect of a broken foundation.

**Layer 1: underlay routing and Equal-Cost Multi-Path (ECMP).** Every leaf peers with both spines over `/31` External Border Gateway Protocol (eBGP) links to exchange the `/32` Internet Protocol (IP) addresses of the VTEP loopbacks. A healthy leaf receives two valid paths for every remote loopback in its Border Gateway Protocol (BGP) table, one per spine, and installs *both* uplinks (`eth1`, `eth2`) in its routing table, so VXLAN flows spread across both spines. In FRR the BGP table (`show bgp ipv4 unicast`) and the routing table (`show ip route`) are separate views: zebra installs only what `bgpd` hands it as best path plus multipaths.

**Layer 2: the overlay EVPN control plane.** Each leaf peers from its loopback with `spine1` (`10.255.0.1`) and `spine2` (`10.255.0.2`) in overlay AS `65500` (Address Family Identifier (AFI) 25 / Subsequent Address Family Identifier (SAFI) 70, Request for Comments (RFC) 7432 §7). The spines reflect routes without changing their next hops, so every leaf sees each remote VTEP directly as the overlay next hop. Route targets decide which routes a leaf imports into which VNI or VRF.

**Layer 3: MAC-VRFs and EVPN multihoming.** Each stretched Virtual LAN (VLAN) is a bridge holding local ports (or bonds) and a VXLAN device. Leaves discover their flood-list peers through **Route Type 3 (Inclusive Multicast Ethernet Tag (IMET))** and exchange host MAC addresses through **Route Type 2 (MAC/IP)**. Two leaves sharing a server's bond coordinate through an **Ethernet Segment (ES)**, named by an Ethernet Segment Identifier (ESI): **Route Type 4 (Ethernet Segment)** lets them find each other and elect a Designated Forwarder (DF), and **Route Type 1 (Ethernet Auto-Discovery (A-D))** gives remote leaves aliasing and mass withdraw (RFC 7432 §8).

**Layer 4: the IP-VRF and symmetric Integrated Routing and Bridging (IRB).** A distributed anycast gateway is a bridge with the shared gateway MAC and address, placed in VRF `tenant-a` (RFC 9135 §3 to §5), so every host routes at its own leaf. Leaves exchange tenant subnets as **Route Type 5 (IP Prefix)** over the shared L3 VNI `50000` (RFC 9136 §4.4), carrying each leaf's Router's MAC (RMAC), so the egress leaf does a second lookup in the tenant VRF. On Linux, an interface joins the VRF by being enslaved to the VRF device; its connected subnet then lives in table `1001` and FRR's `redistribute connected` in `router bgp ... vrf tenant-a` picks it up.

`vlan10` has its gateway on all three leaves, so every leaf holds `192.168.10.0/24` as a connected subnet. To still route straight to the leaf where a `vlan10` server sits, FRR installs the Route Type 2 (MAC/IP) routes of remote `vlan10` servers as `/32` routes in `tenant-a`: `show ip route vrf tenant-a` on `leaf1` lists `192.168.10.20/32` via `10.255.0.13` (`leaf3`) on `br50000`.

### Comparing a working leaf against a failing leaf

In a symmetric Clos fabric, leaves serving the same tenant should show mirror-image state. Whenever a ticket affects one leaf or one service, compare three views side by side between a healthy leaf and the affected one instead of guessing at configuration lines:

1. **Control plane.** The BGP tables: the underlay route on each leaf, and the EVPN route types (`es`, `ead`, `multicast`, `macip`, `prefix`) on a spine and on the affected leaf. Was the route originated, reflected, received, and accepted?
2. **Service definitions and bindings.** `show running-config` in FRR and `ip -d link` in Linux, compared line by line between leaves that should match: segment identifiers, VNI parameters, which bridge or VRF each interface belongs to.
3. **Data plane.** The kernel tables FRR programs: `ip route`, `bridge fdb`, and the VXLAN flood entries. Did control-plane state actually land in forwarding?

A route in the spine's BGP table does not prove forwarding on a leaf, and an `Established` session does not prove ECMP or imported tenant routes. Finding the exact boundary where state stops (between BGP table and routing table, between spine and leaf, between local port and gateway) points straight at the root cause.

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

### Reading the diagnostic output

| Command | Where | Key fields |
|---|---|---|
| `show bgp summary` | FRR | Every session `Established` (an uptime, not a state name), `PfxRcd` and `PfxSnt` per address family |
| `show bgp ipv4 unicast <ip/32>` | FRR | `Paths: (N available, best #1)`; a second path marked `multipath` is used for ECMP, one without it is a backup only |
| `show ip route <ip/32>` | FRR | One `*` line per installed next hop: two lines (`eth1`, `eth2`) for ECMP across both spines |
| `show evpn es` and `show evpn es detail` | FRR | Each ESI with `Type` (`L` local, `R` remote, `N` non-DF), the interface, and the peer `VTEPs` sharing it |
| `show bgp l2vpn evpn route type es` | FRR (spine) | One Route Type 4 per leaf per ESI: two leaves on one segment show the *same* ESI twice |
| `show evpn vni` and `show evpn vni <VNI>` | FRR | `# Remote VTEPs` and `Remote VTEPs for this VNI` (the flood list), `Tenant VRF` |
| `show evpn mac vni <VNI>` | FRR | `local` MACs on a port or bond, `remote` MACs on a VTEP or an ESI |
| `show bgp l2vpn evpn route type multicast` | FRR | Route Type 3 from every leaf that has the VNI, with the route targets it carries |
| `show ip route vrf tenant-a` | FRR | `C>*` connected tenant subnets and `B>*` subnets from other leaves via `br50000` |
| `ip -br link show master tenant-a` | Linux | The interfaces that belong to the VRF |
| `bridge fdb show dev vxlan10010` | Linux | `00:00:00:00:00:00 dst <VTEP>` lines are the flood list in the kernel |

## Before you start

Finish the five FRR data center series: `dc-leaf-spine-underlay-ebgp-underlay-frr` through `dc-leaf-spine-underlay-fast-failover-frr`, `dc-evpn-vxlan-l2-evpn-overlay-frr` through `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`, `dc-evpn-irb-anycast-gateways-frr` through `dc-evpn-irb-route-type-5-forwarding-frr`, `dc-evpn-multihoming-mc-lag-no-peer-link-frr` through `dc-evpn-multihoming-aliasing-mass-withdraw-frr`, and `dc-border-leaf-vrf-lite-handoff-frr` through `dc-border-leaf-default-route-injection-frr`.

## Part 1: divide by layer before touching config

### Why layered isolation beats guessing

An EVPN-VXLAN fabric stacks underlay routing, overlay BGP, Layer 2 switching and multihoming, and Layer 3 IRB on top of each other. Verify from layer 1 upward and compare state across leaves before you change any configuration.

```mermaid
flowchart TD
  L1["1. Underlay eBGP & ECMP<br/>show bgp / show ip route"] --> L2["2. Overlay EVPN<br/>sessions & Route Types 1-5"]
  L2 --> L3["3. MAC-VRF & multihoming<br/>flood list, MAC table, ES/DF"]
  L3 --> L4["4. IP-VRF & IRB<br/>VRF members, tenant-a routes"]
```

**Predict.** If a leaf loses underlay reachability to a remote VTEP loopback, which of the four layers above break at the same time, and why does checking layer 1 first save you from chasing overlay symptoms?

## Part 2: Ticket 1, underlay load imbalance on `leaf3`

### Symptom

Fabric telemetry reports that `leaf3` sends 100% of its VXLAN traffic toward one spine (`spine1` or `spine2`; it can differ from run to run), leaving its link to the other spine idle even though both underlay eBGP sessions are up. Compare `leaf3`'s BGP table, routing table, and BGP configuration for `10.255.0.11/32` against `leaf1`'s view of `10.255.0.13/32`.

```mermaid
flowchart TD
  S1["spine1 · AS 65000"]
  S2["spine2 · AS 65000"]
  L3["leaf3 · AS 65103"]
  L3 -->|"all traffic (one spine)"| S1
  L3 -.->|"idle (the other)"| S2
```

**Predict.** With both spine sessions up, what is the difference between seeing one valid path in the BGP table, and seeing two valid paths in the BGP table while only one appears in the routing table?

Start your investigation on `leaf3`:

```on:leaf3
show bgp summary
show bgp ipv4 unicast 10.255.0.11/32
show ip route 10.255.0.11/32
```

And compare with `leaf1`:

```on:leaf1
show ip route 10.255.0.13/32
```

**Task 1.** Diagnose why `leaf3` uses only one spine in the underlay and restore active-active two-path ECMP on `leaf3` toward `leaf1` (`10.255.0.11/32`) and `leaf2` (`10.255.0.12/32`).

### Verify your fix

Confirm `show ip route 10.255.0.11/32` on `leaf3` lists next hops through both `eth1` and `eth2`, and that `show bgp ipv4 unicast 10.255.0.11/32` now marks both paths `multipath`. Explain to yourself *why* the BGP table held two valid paths while the routing table used only one.

## Part 3: Ticket 2, multihoming split between `leaf1` and `leaf2`

### Symptom

Server `h1`'s LACP `bond0` shows both `eth1` and `eth2` up in one aggregator, yet `leaf1` and `leaf2` do not list each other as peers on `h1`'s Ethernet Segment, and `spine1`'s EVPN Route Type 4 table does not show both leaves sharing a single segment.

```mermaid
flowchart TD
  L1["leaf1 · bond1<br/>sees no segment peer"] --- H1["h1 · bond0"]
  L2["leaf2 · bond1<br/>sees no segment peer"] --- H1
```

**Predict.** If `h1`'s bond has both links active, which EVPN table on `spine1` proves whether `leaf1` and `leaf2` are advertising the same segment? And why can LACP look healthy while EVPN does not?

Start your investigation on `h1`, `leaf1`, `leaf2`, and `spine1`:

```bash on:h1
cat /proc/net/bonding/bond0
```

```on:leaf1
show evpn es detail
```

```on:leaf2
show evpn es detail
```

```on:spine1
show bgp l2vpn evpn route type es
```

**Task 2.** Diagnose why `leaf1` and `leaf2` are not peering on the same EVPN Ethernet Segment for `h1` and restore all-active multihoming with a single elected DF.

### Verify your fix

Confirm `show evpn es` on `leaf1` and on `leaf2` now shows the segment toward `h1` as both local and remote, each with the other leaf as its peer, and that exactly one of them is the DF (the other is marked `N`). Explain how Route Type 4 scopes segment peering to the right leaves.

## Part 4: Ticket 3, stretched `vlan10` unreachable between `h1` and `h2`

### Symptom

`h1` (`192.168.10.10`) and `h2` (`192.168.10.20`) belong to the same Layer 2 broadcast domain (`vlan10`, VNI `10010`), yet **Ticket 3 test: Ping h1 → h2 (vlan10 L2)** fails with 100% packet loss.

```mermaid
flowchart LR
  H1["h1 · .10.10"] --- L12["leaf1 / leaf2<br/>br10"]
  L12 -.-x|"no L2 reachability"| L3["leaf3<br/>br10"]
  L3 --- H2["h2 · .10.20"]
```

**Predict.** Before an Address Resolution Protocol (ARP) broadcast from `h1` can reach `h2`, what must appear in `leaf3`'s flood list for VNI `10010`, and which EVPN route type puts it there?

Start your investigation by comparing VNI `10010`'s flood list, MAC table, Route Type 3 routes, and service configuration across `leaf1` and `leaf3`:

```on:leaf3
show evpn vni 10010
show evpn mac vni 10010
show bgp l2vpn evpn route type multicast
```

```bash on:leaf3
bridge fdb show dev vxlan10010
```

```on:leaf1
show evpn vni 10010
```

**Task 3.** Diagnose why VNI `10010` is isolated between `leaf3` and `leaf1`/`leaf2`, and restore Layer 2 VXLAN reachability between `h1` and `h2`.

### Verify your fix

Run `ping -c 3 -W 1 192.168.10.20` on `h1`, and verify that `show evpn vni 10010` on `leaf3` lists both `10.255.0.11` and `10.255.0.12` under `Remote VTEPs for this VNI`, and that `show evpn mac vni 10010` shows `h1`'s MAC as `remote`. Explain why `leaf3` had an empty flood list for VNI `10010` even though every overlay session was up.

## Part 5: Ticket 4, inter-subnet routing broken for `h3` (`vlan20`)

### Symptom

Server `h3` (`192.168.20.30/24`, in `vlan20` on `leaf3`) answers pings to its own gateway `192.168.20.1`, but cannot reach `h1` (`192.168.10.10`) in `vlan10`. `h2` (`192.168.10.20`, `vlan10`), on the same leaf as `h3`, cannot reach `h3` either. The other leaves have no route to `192.168.20.0/24`.

```mermaid
flowchart LR
  H3["h3 · .20.30"] -->|"gw .20.1 answers"| L3["leaf3<br/>br20 / tenant-a"]
  L3 -.-x|"L3 VNI 50000"| L1["leaf1<br/>br10"]
```

**Predict.** If `h3` reaches its gateway but nothing beyond it, and `leaf1` has never heard of `192.168.20.0/24`, should you start with `leaf3`'s local gateway and VRF state, or with `spine1`'s EVPN table? Where on `leaf3` does a packet from `h3` to `192.168.10.10` get looked up?

Start your investigation on `leaf3`, then compare with `leaf1`:

```on:leaf3
show evpn vni
show ip route vrf tenant-a
show ip route 192.168.10.10
```

```bash on:leaf3
ip -br link show master tenant-a
```

```on:leaf1
show evpn vni
show ip route vrf tenant-a
```

**Task 4.** Diagnose why `h3` cannot route to `vlan10`, and restore full symmetric IRB connectivity between `h3` (`192.168.20.30`) and `h1` (`192.168.10.10`), and routing between `h2` and `h3`.

### Verify your fix

Run **Ticket 4 test: Ping h3 → h1 (vlan20 → vlan10 L3)** and **Ticket 4 test: Ping h2 → h3 (vlan10 → vlan20 L3)** from **Tests**, and confirm that `192.168.20.0/24` now appears in both `leaf3`'s and `leaf1`'s `tenant-a` route tables. Explain why `leaf1` received no Route Type 5 route for `192.168.20.0/24` before your fix, and where `h3`'s packets to `h1` were going instead.

## Implementation notes

| Diagnostic area | FRR / Linux command | What it tells you |
|---|---|---|
| **Underlay ECMP** | `show bgp ipv4 unicast <ip/32>` and `show ip route <ip/32>` | How many valid paths BGP holds, how many it uses, and which uplinks zebra installed |
| **Multihoming / DF** | `show evpn es detail` | Each segment's ESI, DF status and preference, and the peer VTEPs that share it |
| **L2 VXLAN flood list** | `show evpn vni <VNI>` and `bridge fdb show dev vxlan<VNI>` | Whether Route Type 3 routes from the other leaves were imported for this VNI |
| **IRB and L3 VRF** | `ip -br link show master tenant-a` and `show ip route vrf tenant-a` | Which interfaces belong to the VRF, and its local and EVPN Type 5 routes |

Changes to FRR go through `configure terminal` in `vtysh`; changes to bridges, bonds, and VRF membership go through `ip` in the Linux shell, exactly as in the series.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-troubleshooting-frr
```

## Further consideration

1. **Silent versus loud EVPN failures.** None of the four faults in this lab tore down a BGP session: every underlay and overlay session stayed up the entire time. Which counters or automated checks (expected ECMP path count, ES peer count, flood-list size per VNI, VRF membership) would catch silent control-plane mismatches before customers report them?
2. **Preventing configuration drift across leaves.** On a 100-leaf fabric with hundreds of tenant services, manual per-leaf edits inevitably drift apart. How does configuration as code (`auto-config-as-code-frr`) keep every leaf consistent before a change reaches production, and which of this lab's tickets would a rendered-from-template configuration have prevented?
3. **Control-plane versus data-plane verification.** A BGP route on a spine route reflector does not guarantee forwarding on a leaf. What sequence of checks proves a route moved all the way from the BGP table into the kernel's VRF table or bridge forwarding database?

## Reference

- [RFC 7938 §5](https://www.rfc-editor.org/rfc/rfc7938#section-5): Underlay eBGP design and ECMP in Clos fabrics
- [RFC 7432 §7–§8](https://www.rfc-editor.org/rfc/rfc7432#section-7): BGP EVPN route types, MAC-VRFs, and all-active multihoming
- [RFC 8365 §5 & §8](https://www.rfc-editor.org/rfc/rfc8365#section-5): VXLAN EVPN encapsulation, ingress replication, and multihoming
- [RFC 9135 §3–§5](https://www.rfc-editor.org/rfc/rfc9135#section-3): EVPN distributed anycast gateways and symmetric IRB
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 IP Prefix advertisements
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): VNIs, multihoming, and EVPN show commands
- [Linux kernel documentation: VRF](https://docs.kernel.org/networking/vrf.html): VRF devices and enslaved interfaces
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): A Border Gateway Protocol 4 (BGP-4)
- [RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456#section-10): BGP Route Reflection
