# L3VPN topologies and RT policy

## Before you start

Finish `mpls-l3vpn`; you should be comfortable with Linux Virtual Routing and Forwarding (VRF) tables on FRRouting (FRR), Route Distinguishers (RDs) versus Route Targets (RTs), Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4), and the two-label Multiprotocol Label Switching (MPLS) stack.

## Scenario

The service provider (SP) backbone (**Autonomous System (AS) 65000**) now spans three Provider Edge (PE) routers (**pe1**, **pe2**, **pe3**) connected through the BGP-free core Label Switching Router (LSR) **p1**. Level 2 Intermediate System to Intermediate System (IS-IS), Label Distribution Protocol (LDP) (`ordered-control` + `host-routes`), full-mesh MP-BGP VPNv4 between `pe1`–`pe2`–`pe3`, all Linux VRF devices, and the PE–Customer Edge (CE) external BGP (eBGP) sessions between `pe3` and `ce-hub` are already up.

Your job is to engineer **three real-world Layer 3 Virtual Private Network (L3VPN) topologies at once** on the same backbone using only **RD and RT import/export policy**:

1. **Overlapping customer Internet Protocol (IP) space:** Tenant **corp** (`h1` on `pe1 eth2`) and tenant **cust-b** (`h3` on `pe1 eth3`) both use the exact same `192.168.1.0/24` subnet and `192.168.1.10` host address on `pe1`.
2. **Hub-and-Spoke L3VPN (`corp`):** Spoke 1 (`h1` on `pe1`) and Spoke 2 (`h2` on `pe2`) must **never** talk directly; every spoke-to-spoke packet must hairpin through central security router **ce-hub** behind `pe3` via two VRFs (`hub-in` and `hub-out`).
3. **Multi-tenant Shared Services / Extranet (`shared`):** A managed services host **srv** (`172.16.100.10/24` in VRF `shared` on `pe3`) must be reachable by both `corp` spokes *and* `cust-b`'s non-overlapping Site 2 (`h4`, `192.168.20.0/24`) — without letting `corp` and `cust-b` reach each other, and without colliding overlapping `192.168.1.0/24` routes inside `vrf shared`.

| Node | Role | Loopback (`lo`) | Interfaces (VRF) |
|------|------|-----------------|------------------|
| h1 | Corp Spoke 1 | — | `eth1` 192.168.1.10/24 → pe1 (`corp`) |
| h3 | Cust-B Site 1 (overlap) | — | `eth1` 192.168.1.10/24 → pe1 (`cust-b`) |
| pe1 | Provider Edge 1 | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → p1, `eth2` 192.168.1.1/24 (`corp`), `eth3` 192.168.1.1/24 (`cust-b`) |
| p1 | Core LSR (BGP-free) | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → pe1, `eth2` 10.0.2.0/31 → pe2, `eth3` 10.0.3.0/31 → pe3 |
| pe2 | Provider Edge 2 | 10.255.0.3/32 | `eth1` 10.0.2.1/31 → p1, `eth2` 192.168.2.1/24 (`corp`), `eth3` 192.168.20.1/24 (`cust-b`) |
| pe3 | Hub & Shared PE | 10.255.0.4/32 | `eth1` 10.0.3.1/31 → p1, `eth2` 10.0.13.0/31 (`hub-in`), `eth3` 10.0.14.0/31 (`hub-out`), `eth4` 172.16.100.1/24 (`shared`) |
| ce-hub | Corp Hub CE (AS 65200) | 192.168.10.1/32 | `eth1` 10.0.13.1/31 → pe3 (`hub-in`), `eth2` 10.0.14.1/31 → pe3 (`hub-out`) |
| srv | Shared Services host | — | `eth1` 172.16.100.10/24 → pe3 (`shared`) |
| h2 | Corp Spoke 2 | — | `eth1` 192.168.2.10/24 → pe2 (`corp`) |
| h4 | Cust-B Site 2 | — | `eth1` 192.168.20.10/24 → pe2 (`cust-b`) |

Connect with `labctl connect mpls-l3vpn-topologies pe1`, or click any node in the topology.

## Concepts for this lab

If you want the full background on Route Target policy design and L3VPN topologies before touching the routers, read `mpls-reading-vpn-topologies-and-ops`. Everything you need to run and understand this lab is taught here.

### Separating overlapping prefixes with VRFs, RDs, and VPN labels

When two tenants on the same Provider Edge (PE) router (`pe1`) both assign `192.168.1.0/24`, isolation requires three layers working together (Request for Comments (RFC) 4364 §3–§4):

1. **Local data-plane isolation (VRFs):** Each customer interface belongs to its own Linux Virtual Routing and Forwarding (VRF) master device and routing table (`corp` = table `100`, `cust-b` = table `200`), each guarded by a high-metric `unreachable default` fallback route so misses never leak into the global table.
2. **Control-plane uniqueness (Route Distinguishers):** Both VRFs export into the same global Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4) Routing Information Base (RIB). Prepending distinct 8-byte **Route Distinguishers (RDs)** (`10.255.0.1:100` vs `10.255.0.1:200`) creates two separate 12-byte VPN-IPv4 prefixes so BGP keeps both paths intact.
3. **Egress demultiplexing (per-VRF VPN labels):** FRRouting (FRR)'s `label vpn export auto` allocates a distinct 20-bit Multiprotocol Label Switching (MPLS) service label per VRF (`80` for `corp`, `81` for `cust-b`), so returning packets always enter the exact right VRF at `pe1`.

### Asymmetric Route Targets and VPN re-export split-horizon

A **Route Target (RT)** (RFC 4360 §4, RFC 4364 §4.3) is an 8-byte BGP Extended Community (`0x0002`) that controls which VRFs import a route. A symmetric RT (`rt vpn both`) builds an any-to-any mesh. Separating **export** and **import** RTs — and attaching multiple RTs to a single route — builds directed topologies (RFC 4364 §4.3.5):

- **Hub-and-Spoke (two VRFs on the Hub PE):** Spokes export a Spoke RT (`65000:101`) and import only a Hub RT (`65000:100`), so spokes never learn each other's `/24`s directly. On `pe3`, **`hub-in`** imports `65000:101` and advertises spoke `/24`s to `ce-hub`, while **`hub-out`** learns the summary `192.168.0.0/16` from `ce-hub` and exports it with `65000:100`. Two VRFs are mandatory: in a single VRF, `pe3` would match Spoke 2's `/24` directly and bounce packets back into the core, bypassing `ce-hub`.
- **Shared Services / Extranet:** `vrf shared` exports `65000:900` and imports `65000:901`; subscribers add `export 65000:901` and `import 65000:900`. Subscribers never import each other's `65000:901` routes, and RFC 4364's **VPN re-export split-horizon rule** forbids `vrf shared` from re-exporting imported VPN routes back into MP-BGP, preventing tenant-to-tenant transit.

### The overlapping-prefix boundary in a shared VRF

An RD keeps overlapping prefixes separate **only inside MP-BGP**. The moment a route is imported into a single Internet Protocol version 4 (IPv4) VRF (`vrf shared`, table `300`), its RD is stripped. If two tenants export the same `192.168.1.0/24` into `vrf shared`, BGP runs best-path selection and installs only one winner, breaking return traffic for the other tenant. Every prefix imported into a shared VRF must therefore be unique inside that VRF (achieved by scoping extranet RT export to non-overlapping sites or applying Network Address Translation (NAT) at the extranet edge).

### Reading the `show` output in this lab

- **`show bgp ipv4 vpn 192.168.1.0/24`:** Lists every VPNv4 entry for `192.168.1.0/24` grouped by its 8-byte RD (`10.255.0.1:100` vs `10.255.0.1:200`), along with each entry's `Extended Community` RT list (`RT:65000:101 RT:65000:901`) and `Remote label` (`80` vs `81`).
- **`show ip route vrf shared`:** Each imported subscriber route prints a recursive BGP line (`via 10.255.0.3 (vrf default) (recursive), label 81`) and a resolved Forwarding Information Base (FIB) line (`via 10.0.3.0, eth1 (vrf default), label 17/81`), where `17` is the outer LDP transport label to `pe2` and `81` is `pe2`'s inner VPN label for `cust-b` (vs `80` for `corp`).
- **`traceroute -n -q1 -w1 192.168.2.10` from `h1`:** Hops `2` and `5` print `*` because Linux's `mpls_router` silently drops expired MPLS frames on `p1` (crossed twice!); hops `3` (`10.0.13.1`, `ce-hub`) and `4` (`10.0.13.0`, `pe3` `hub-in`) prove the physical hairpin through the hub.

## Part 1 — Overlapping customer prefixes on a shared PE

### The idea

In a single-tenant Virtual Private Network (VPN), uniqueness rarely feels urgent. Multi-tenancy shows why Request for Comments (RFC) 4364 §4.1 invented the **12-byte VPN-IPv4 prefix (`RD:IPv4`)**: two unrelated customers (`corp` and `cust-b`) both assign `192.168.1.0/24` on the exact same PE (`pe1`), on `eth2` (table `100`) and `eth3` (table `200`).

Inside `pe1`, separate kernel VRF tables let both interfaces hold `192.168.1.1/24` at once. Across the backbone, however, both VRFs export into the **same** global `ipv4 vpn` BGP Routing Information Base (RIB). Giving each VRF its own RD (`10.255.0.1:100` for `corp`, `10.255.0.1:200` for `cust-b`) turns `192.168.1.0/24` into two separate BGP prefixes with separate MPLS labels (`80` vs `81`) and separate RTs.

```mermaid
flowchart LR
  c1["pe1 VRF corp<br/>192.168.1.0/24"] -->|"RD 10.255.0.1:100<br/>RT 65000:101 · L80"| bgp["Global MP-BGP<br/>VPNv4 RIB"]
  c2["pe1 VRF cust-b<br/>192.168.1.0/24"] -->|"RD 10.255.0.1:200<br/>RT 65000:200 · L81"| bgp
```

```show
title: Overlapping 192.168.1.0/24 isolated by RD and RT
text: pe1 exports cust-b's 192.168.1.0/24 with RD 10.255.0.1:200 and RT 65000:200 so only pe2's cust-b imports it.
simulate:
  - {path: [pe1, p1, pe2], label: "VPNv4 10.255.0.1:200:192.168.1.0/24 RT:65000:200", at: 0, color: "#1c7ed6"}
  - {path: [pe2, p1, pe1], label: "VPNv4 10.255.0.3:200:192.168.20.0/24 RT:65000:200", at: 1.2, color: "#1c7ed6"}
  - {path: [h3, pe1, p1, pe2, h4], label: "Cust-B ICMP 192.168.1.10 → 192.168.20.10", at: 2.5, color: "#e8590c"}
```

**Predict:** On `pe1`, check `ip -br addr` (`eth2` and `eth3` both have `192.168.1.1/24`). After Task 1 enables `cust-b` with `RT 65000:200`, will `h1` (`192.168.1.10` in `corp`) be able to ping `h4` (`192.168.20.10` in `cust-b`), or only `h3`?

**Task 1.** Configure any-to-any L3VPN export/import for **cust-b** (`RT 65000:200`) on `pe1` (RD `10.255.0.1:200`) and `pe2` (RD `10.255.0.3:200`):

```on:pe1
configure terminal
router bgp 65000 vrf cust-b
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.1:200
  rt vpn both 65000:200
  export vpn
  import vpn
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition cust-b
     rd 10.255.0.1:200
     address-family ipv4
      route-target export 65000:200
      route-target import 65000:200
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-b
 bgp router-id 10.255.0.3
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.3:200
  rt vpn both 65000:200
  export vpn
  import vpn
 exit-address-family
exit
end
```

Verify `cust-b`'s VPNv4 route and test reachability from `h3` to `h4` (or run **Ping Cust-B S1 → S2** in **Tests**):

```on:pe1
show bgp ipv4 vpn 192.168.1.0/24
show ip route vrf cust-b
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all 192.168.1.0/24
    show ip route vrf cust-b
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 192.168.1.0/24
    show router 200 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```bash on:h3
ping -c 3 192.168.20.10
```

### What happened

`pe1` exported `192.168.1.0/24` from VRF `cust-b` with RD `10.255.0.1:200`, RT `65000:200`, and a per-VRF BGP label (`81`). `pe2`'s `vrf cust-b` matched `RT:65000:200` and installed `192.168.1.0/24` with a two-label stack pointing back to `pe1`'s `cust-b` label — while `pe1`'s `vrf corp` (`h1`, also `192.168.1.10`) stayed completely untouched.

> **Think about it:** If an operator accidentally configured `rd vpn export 10.255.0.1:100` on **both** `corp` and `cust-b` on `pe1`, what would happen inside `pe1`'s VPNv4 table when both VRFs export `192.168.1.0/24`?

## Part 2 — Two-VRF Hub-and-Spoke L3VPN

### The problem

Many enterprises require every branch-to-branch flow to pass through a central firewall, Intrusion Detection System (IDS), or Wide Area Network (WAN) optimizer at headquarters (`ce-hub`). Think of a bank where branch offices cannot wire cash directly to each other; every transfer must pass through the central vault for inspection.

An any-to-any VPN using one symmetric RT (`rt vpn both`) lets spokes learn each other's routes directly and bypass the hub.

### The fix: asymmetric RTs and two VRFs on the Hub PE

RFC 4364 §4.3.5 builds a **Hub-and-Spoke** topology with **two asymmetric RTs** (`65000:101` for spoke routes, `65000:100` for hub routes) and **two VRFs on `pe3`**:

| VRF | Node | Export RT | Import RT | Role |
|---|---|---|---|---|
| `corp` (Spoke 1) | `pe1` | `65000:101` (Spoke) | `65000:100` (Hub) | Sends `192.168.1.0/24` to Hub; learns `192.168.0.0/16` from Hub |
| `corp` (Spoke 2) | `pe2` | `65000:101` (Spoke) | `65000:100` (Hub) | Sends `192.168.2.0/24` to Hub; learns `192.168.0.0/16` from Hub |
| `hub-in` | `pe3` | — (none) | `65000:101` (Spoke) | Imports spoke `/24`s and advertises them to `ce-hub` on `eth2` |
| `hub-out` | `pe3` | `65000:100` (Hub) | — (none) | Learns summary `192.168.0.0/16` from `ce-hub` on `eth3` and exports to spokes |

Why **two** VRFs (`hub-in` and `hub-out`) on `pe3` instead of one? If `pe3` used a single VRF, `pe3` would hold `192.168.2.0/24` right inside that VRF, so packets from Spoke 1 would bounce straight back into the MPLS core toward Spoke 2 **without ever touching `ce-hub`**. Splitting `pe3` into `hub-out` (spokes → `ce-hub`) and `hub-in` (`ce-hub` → spokes) forces every packet to hairpin physically through `ce-hub`:

```mermaid
flowchart TD
  s1["h1 → pe1 (VRF corp)<br/>matches 192.168.0.0/16 via pe3"] --> ho["pe3 (VRF hub-out)<br/>forwards to ce-hub eth2"]
  ho --> hub["ce-hub (AS 65200)<br/>inspects · matches 192.168.2.0/24"]
  hub --> hi["pe3 (VRF hub-in)<br/>forwards via MPLS to pe2"]
  hi --> s2["pe2 (VRF corp) → h2"]
```

```show
title: Hub-and-Spoke asymmetric RTs and data-plane hairpin through ce-hub
text: "After Task 2, spokes only import RT 65000:100 (from hub-out), forcing h1 → h2 packets to cross p1 twice and hairpin through ce-hub. Live mode watches MPLS traffic on pe3–p1."
live: {link: "pe3:eth1", filter: "mpls", label: "Hub MPLS", color: "#e8590c"}
simulate:
  - {path: [pe1, p1, pe3], label: "Spoke 192.168.1.0/24 RT:65000:101", at: 0, color: "#1c7ed6"}
  - {path: [pe2, p1, pe3], label: "Spoke 192.168.2.0/24 RT:65000:101", at: 0.4, color: "#1c7ed6"}
  - {path: [pe3, p1, pe1], label: "Hub 192.168.0.0/16 RT:65000:100", at: 1.5, color: "#2b8a3e"}
  - {path: [pe3, p1, pe2], label: "Hub 192.168.0.0/16 RT:65000:100", at: 1.8, color: "#2b8a3e"}
  - {path: [h1, pe1, p1, pe3, ce-hub], label: "h1 → h2 via hub-out", at: 3.0, color: "#e8590c"}
  - {path: [ce-hub, pe3, p1, pe2, h2], label: "ce-hub → h2 via hub-in", at: 4.5, color: "#c2255c"}
```

**Predict:** After Task 2 completes, will `pe1`'s `show ip route vrf corp` contain a `/24` entry for `192.168.2.0/24`? Which prefix will `pe1` match when forwarding `h1 → h2`, and which BGP next hop will it use?

**Task 2.** Configure the Hub-and-Spoke RT policies on `pe1` (`corp`), `pe2` (`corp`), and `pe3` (`hub-in` and `hub-out`):

```on:pe1
configure terminal
router bgp 65000 vrf corp
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.1:100
  rt vpn export 65000:101
  rt vpn import 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

```on:pe2
configure terminal
router bgp 65000 vrf corp
 bgp router-id 10.255.0.3
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.3:100
  rt vpn export 65000:101
  rt vpn import 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

```on:pe3
configure terminal
router bgp 65000 vrf hub-in
 address-family ipv4 unicast
  rt vpn import 65000:101
  import vpn
 exit-address-family
exit
router bgp 65000 vrf hub-out
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.255.0.4:102
  rt vpn export 65000:100
  export vpn
 exit-address-family
exit
end
```

Inspect the overlapping VPNv4 entries on `pe1`, the `corp` VRF table on `pe1`, and the learned spoke routes on `ce-hub`:

```on:pe1
show bgp ipv4 vpn 192.168.1.0/24
show ip route vrf corp
```

```on:ce-hub
show ip route bgp
```

Now run **Traceroute Corp Spoke 1 → Spoke 2 (via Hub CE)** in **Tests** (or on `h1`) to prove traffic hairpins through `ce-hub`:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

You should see `ce-hub` (`10.0.13.1`) and `pe3` `hub-in` (`10.0.13.0`) sitting right in the middle of the path, with two MPLS core transits (`*` = `p1` twice!):

```text
 1  192.168.1.1  0.039 ms
 2  *
 3  10.0.13.1  0.047 ms
 4  10.0.13.0  0.020 ms
 5  *
 6  192.168.2.10  0.043 ms
```

### What happened

First, `show bgp ipv4 vpn 192.168.1.0/24` on `pe1` now holds **both** `10.255.0.1:100:192.168.1.0/24` (`vrf corp`, label `80`) and `10.255.0.1:200:192.168.1.0/24` (`vrf cust-b`, label `81`) with zero collision.

Second, because `pe1` (`corp`) imports only `RT:65000:100`, it never sees `pe2`'s `192.168.2.0/24` (`RT:65000:101`). It only learns `ce-hub`'s summary `192.168.0.0/16` via `pe3` (`hub-out`), so every `h1 → h2` packet rides MPLS to `pe3`, crosses `ce-hub`, re-enters `pe3` (`hub-in`), and rides a fresh MPLS stack to `pe2`.

> **Think about it:** Here `ce-hub` advertised a summary `192.168.0.0/16` so it never re-advertised spoke routes carrying `AS 65000` back into `hub-out`. What BGP loop-prevention rule would have blocked `ce-hub` if it had tried to re-advertise the specific spoke `/24`s (`192.168.1.0/24` and `192.168.2.0/24`) back into `pe3` (`hub-out`), and which knob (`allowas-in` on `pe3` `hub-out`) would be needed?

## Part 3 — Shared Services VRF with asymmetric extranet RTs

### The problem

Now the provider offers a central **Shared Services** platform (`srv` at `172.16.100.10/24` in VRF `shared` on `pe3` — such as Domain Name System (DNS), Network Time Protocol (NTP), or monitoring) that multiple independent customer VPNs must reach.

If you lazily used one symmetric RT (`rt vpn both 65000:900`) on `shared` and on every subscriber VRF, **isolation would collapse**: every customer exporting `65000:900` would import every other customer's `65000:900` routes, turning separate tenants into one flat mesh.

### The fix: a second asymmetric RT pair

Think of an office park with a shared cafeteria: every tenant can walk to the cafeteria and the cafeteria can deliver back to each tenant, but tenants still cannot walk into each other's offices. RFC 4364 §4.3.5 builds that with **two asymmetric RTs** (`65000:900` out from `shared`, `65000:901` in from subscribers):

```mermaid
flowchart LR
  c1["pe1 VRF corp<br/>export 65000:901<br/>import 65000:900"] -->|"192.168.1.0/24<br/>RT 65000:901"| sh["pe3 VRF shared<br/>export 65000:900<br/>import 65000:901"]
  sh -->|"172.16.100.0/24<br/>RT 65000:900"| c1
  sh -->|"172.16.100.0/24<br/>RT 65000:900"| c2["pe2 VRF corp<br/>export 65000:901<br/>import 65000:900"]
  c2 -->|"192.168.2.0/24<br/>RT 65000:901"| sh
```

- **`vrf shared` (`pe3`):** exports **`65000:900`** (its own `172.16.100.0/24` only) and imports **`65000:901`**.
- **Subscribers (`corp` on `pe1` and `pe2`):** keep their Hub-and-Spoke RTs and **add** `export 65000:901` and `import 65000:900`.

Because subscribers only import `65000:900`, no subscriber ever imports another subscriber's `65000:901` routes — and because `vrf shared` never re-exports imported VPN routes back into MP-BGP, `vrf shared` cannot bridge traffic between tenants.

```show
title: Asymmetric Shared Services RTs preserve Hub-and-Spoke and tenant isolation
text: "vrf shared exports 172.16.100.0/24 with RT 65000:900 and imports subscriber routes via RT 65000:901. Spokes reach srv directly while spoke-to-spoke still hairpins via ce-hub."
simulate:
  - {path: [pe3, p1, pe1], label: "172.16.100.0/24 RT:65000:900", at: 0, color: "#2b8a3e"}
  - {path: [pe3, p1, pe2], label: "172.16.100.0/24 RT:65000:900", at: 0.3, color: "#2b8a3e"}
  - {path: [pe1, p1, pe3], label: "192.168.1.0/24 RT:65000:101,901", at: 1.4, color: "#1c7ed6"}
  - {path: [h1, pe1, p1, pe3, srv], label: "h1 → srv (172.16.100.10)", at: 2.6, color: "#e8590c"}
```

**Predict:** After adding `65000:901` (export) and `65000:900` (import) to `vrf corp` on `pe1` and `pe2`, will `h1 → h2` still hairpin through `ce-hub`? Why won't `pe1` import `pe2`'s `192.168.2.0/24` directly?

**Task 3.** Configure `router bgp 65000 vrf shared` on `pe3` (RD `10.255.0.4:300`, export `65000:900`, import `65000:901`), and add the shared-services RTs to `vrf corp` on `pe1` and `pe2`:

```on:pe3
configure terminal
router bgp 65000 vrf shared
 bgp router-id 10.255.0.4
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.4:300
  rt vpn export 65000:900
  rt vpn import 65000:901
  export vpn
  import vpn
 exit-address-family
exit
end
```

```on:pe1
configure terminal
router bgp 65000 vrf corp
 address-family ipv4 unicast
  rt vpn export 65000:101 65000:901
  rt vpn import 65000:100 65000:900
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition corp
     address-family ipv4
      route-target export 65000:101
      route-target export 65000:901
      route-target import 65000:100
      route-target import 65000:900
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf corp
 address-family ipv4 unicast
  rt vpn export 65000:101 65000:901
  rt vpn import 65000:100 65000:900
 exit-address-family
exit
end
```

Verify `vrf shared` on `pe3` and ping `172.16.100.10` from both `h1` and `h2`:

```on:pe3
show ip route vrf shared
```

```bash on:h1
ping -c 3 172.16.100.10
```

```bash on:h2
ping -c 3 172.16.100.10
```

### What happened

`pe1` and `pe2` stamped their spoke routes with **two** RTs at once (`RT:65000:101 RT:65000:901`). `pe3`'s `hub-in` imported them via `65000:101`, `pe3`'s `shared` imported them via `65000:901`, and neither spoke PE imported the other's spoke route because both only import `65000:100` (Hub) and `65000:900` (Shared).

A single route carrying multiple RTs participates cleanly in two completely different overlay topologies at once.

> **Think about it:** Suppose `corp` security policy required even traffic from `h1` to `srv` (`172.16.100.10`) to be inspected by `ce-hub` first. Which VRF on `pe3` would import `65000:900` and export `65000:901` instead of `pe1`/`pe2`?

## Part 4 — Multi-tenant Extranet and the overlapping-prefix boundary

### The problem

Now **cust-b** also subscribes to Shared Services (`srv` at `172.16.100.10`). Check the address plan before adding a single RT:

- `cust-b` Site 2 on `pe2` uses **`192.168.20.0/24`** — unique inside `vrf shared`.
- `cust-b` Site 1 on `pe1` uses **`192.168.1.0/24`** — **identical** to `corp` Spoke 1, which is *already* in `vrf shared`.

Unique RDs keep overlapping prefixes separate *inside MP-BGP*, but once a route is imported into a single IPv4 VRF (`table 300`), the RD is stripped. If `pe1`'s `cust-b` also exported `65000:901`, two `192.168.1.0/24` routes would collide in `vrf shared`, and BGP would pick only one winner — blackholing or misdelivering the losing tenant's return traffic.

```mermaid
flowchart TD
  a["pe1 corp (192.168.1.0/24)"] -->|"RT 65000:901 → imported"| sh["pe3 VRF shared (table 300)"]
  b["pe2 cust-b (192.168.20.0/24)"] -->|"RT 65000:901 → imported"| sh
  c["pe1 cust-b (192.168.1.0/24)"] -.->|"NOT exported to 65000:901<br/>(would collide in table 300)"| sh
```

### The fix: scope extranet export to non-overlapping sites

Every prefix imported into a shared VRF must be unique inside that VRF (otherwise Network Address Translation (NAT) at the extranet edge is required). By adding `65000:901` / `65000:900` **only** to `pe2`'s `vrf cust-b`, `h4` reaches `srv` cleanly while `pe1`'s overlapping `192.168.1.0/24` stays out of `vrf shared`.

```show
title: Scoped Extranet — Cust-B Site 2 joins Shared Services without overlap or tenant transit
text: Only pe2 (192.168.20.0/24) exports RT 65000:901 to vrf shared. h4 reaches srv, while h4 → h2 and h3 → srv remain blocked.
simulate:
  - {path: [pe2, p1, pe3], label: "192.168.20.0/24 RT:65000:200,901", at: 0, color: "#1c7ed6"}
  - {path: [h4, pe2, p1, pe3, srv], label: "Cust-B S2 → Shared Svc (OK)", at: 1.3, color: "#2b8a3e"}
  - {from: h4, to: pe2, label: "h4 → h2 (no route — isolated)", at: 2.8, color: "#c92a2a"}
```

**Predict:** After Task 4 updates `pe2` `vrf cust-b` with `rt vpn export 65000:200 65000:901` and `rt vpn import 65000:200 65000:900`, predict the outcome of three pings: `h4 → srv (172.16.100.10)`, `h4 → h2 (192.168.2.10)`, and `h3 → srv (172.16.100.10)`.

**Task 4.** Add the Shared Services extranet RTs (`export 65000:901`, `import 65000:900`) to `pe2`'s `vrf cust-b` **only** (leaving `pe1`'s overlapping `vrf cust-b` untouched):

```on:pe2
configure terminal
router bgp 65000 vrf cust-b
 address-family ipv4 unicast
  rt vpn export 65000:200 65000:901
  rt vpn import 65000:200 65000:900
 exit-address-family
exit
end
```

Inspect `pe3`'s `vrf shared` table and `pe2`'s `vrf cust-b` table:

```on:pe3
show ip route vrf shared
```

```vendors
ios-xe:
  cmd: show ip route vrf shared
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: show router 300 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:pe2
show ip route vrf cust-b
```

On `pe3`, `vrf shared` now cleanly holds all three non-overlapping subscriber subnets, each with its exact tenant VPN label:

```text
IPv4 unicast VRF shared:
C>* 172.16.100.0/24 is directly connected, eth4
B>  192.168.1.0/24  via 10.255.0.1 (recursive), label 80   # pe1 corp
  *                 via 10.0.3.0, eth1, label 16/80
B>  192.168.2.0/24  via 10.255.0.3 (recursive), label 80   # pe2 corp
  *                 via 10.0.3.0, eth1, label 17/80
B>  192.168.20.0/24 via 10.255.0.3 (recursive), label 81   # pe2 cust-b
  *                 via 10.0.3.0, eth1, label 17/81
```

Test all three predictions from **Tests** or the host shells:

```bash on:h4
ping -c 3 172.16.100.10
ping -c 2 -W 1 192.168.2.10
```

```bash on:h3
ping -c 2 -W 1 192.168.20.10
ping -c 2 -W 1 172.16.100.10
```

### What if you check `pe3`'s VPNv4 table directly?

Try it (exploration, not a graded task): inspect `show bgp ipv4 vpn 192.168.1.0/24` on `pe3`. You will see **both** `10.255.0.1:100` (`corp`, `RT:65000:101 65000:901`) and `10.255.0.1:200` (`cust-b`, `RT:65000:200`) sitting side by side in `pe3`'s VPNv4 table — yet only `corp`'s route enters `vrf shared` because `cust-b` on `pe1` did not attach `65000:901`:

```on:pe3
show bgp ipv4 vpn 192.168.1.0/24
```

### What happened

`h4 → srv` succeeded (`0% packet loss`), while `h4 → h2` and `h3 → srv` returned `Destination Net Unreachable` (hitting the Linux VRF unreachable default route).

Notice why `pe2` did not leak `pe1`'s `192.168.1.0/24` (`cust-b`) into `vrf shared`: `export vpn` only exports locally originated or CE-learned routes from a VRF, never routes imported from VPNv4. Likewise, `pe3`'s `vrf shared` never re-exports `corp`'s routes with `RT:65000:900`, so `cust-b` and `corp` share `srv` with zero visibility into each other.

> **Think about it:** What if `cust-b` Site 1 (`h3`, `192.168.1.10`) *also* had a business requirement to access `srv` (`172.16.100.10`) without renumbering either `corp` or `cust-b`? Where would you place stateful NAT, and why can't pure BGP RT policy solve an IP overlap inside a single shared VRF?

## Implementation notes

- **FRR multi-RT configuration replaces the list:** In FRR 10.4, typing `rt vpn export 65000:101 65000:901` sets the full export RT list in one command (rather than appending to a previous `rt vpn export` line). Always include all desired RTs on the `rt vpn export` / `rt vpn import` line, and verify with `show running-config bgpd`.
- **FRR VPN re-export prevention:** Just like RFC 4364 dictates, FRR `bgpd` will not re-export a route imported via `import vpn` back out via `export vpn` from the same VRF. That is both why `vrf shared` safely refuses to act as a transit router between `corp` and `cust-b`, and why `pe3` requires two separate VRFs (`hub-in` and `hub-out`) with an external `ce-hub` loop to make Hub-and-Spoke forwarding work.
- **Linux multi-VRF identical IP support:** Because each VRF on `pe1` (`corp` = table `100`, `cust-b` = table `200`) is a distinct Layer 3 master device, Linux and FRR seamlessly bind `192.168.1.1/24` on both `eth2` and `eth3` on the same router, with distinct Zebra per-VRF MPLS labels (`80` and `81`) in `ip -f mpls route`.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-topologies
```

## Further consideration

1. **Single-interface vs dual-VRF Hub-and-Spoke:** In Part 2 we ran two links (`eth2` in `hub-in`, `eth3` in `hub-out`) between `pe3` and `ce-hub`. On a real carrier PE, you usually achieve the same isolation over a single physical port using two 802.1Q tagged subinterfaces. What happens if a customer insists on a **single** VRF on `pe3` and one PE–CE link — why does BGP split-horizon / single-table lookup break unless the PE supports half-duplex VRFs or downstream-assigned static next-hop steering?
2. **Export route-maps for granular extranets:** In Part 4 we avoided leaking `192.168.1.0/24` into `vrf shared` because `cust-b`'s overlapping and non-overlapping sites sat on different PEs (`pe1` vs `pe2`). What if a single PE served a `cust-b` site advertising *both* `192.168.1.0/24` (private) and `192.168.20.0/24` (extranet-eligible)? How would you use a BGP `export` route-map matching a prefix-list to attach `RT:65000:901` *only* to `192.168.20.0/24`?
3. **RT allocation schemes at carrier scale:** A Tier-1 SP running 10,000 customer VPNs, hub-and-spoke firewalls, and 50 shared-services extranets needs a strict RT numbering convention (often using 4-byte Autonomous System Number (ASN) extended communities per RFC 5668 or `ASN:<service-type><customer-id><role>`). What happens operationally if one typo puts `RT:65000:200` on the wrong VRF import list — and how do automated validation pipelines and Route Target Constrain (RFC 4684) reduce human blast radius?
4. **Spoke-to-spoke hairpin bandwidth and latency:** Every spoke-to-spoke packet in Part 2 crossed the MPLS core (`p1`) **twice** (`pe1 → p1 → pe3 → ce-hub → pe3 → p1 → pe2`). How does regionalizing hubs (multiple regional `ce-hub` pairs advertising regional summaries + anycast default) balance security inspection against core bandwidth and latency?

## Reference

- [RFC 4364 §4.1–§4.3.5](https://www.rfc-editor.org/rfc/rfc4364#section-4.3.5): Building VPN topologies using Route Targets — overlapping address spaces, Hub-and-Spoke, and Extranet/Shared Services (Parts 1–4)
- [RFC 4360 §4](https://www.rfc-editor.org/rfc/rfc4360#section-4): Route Target Extended Community (`0x0002`) encoding (Parts 1–4)
- [RFC 5668](https://www.rfc-editor.org/rfc/rfc5668): 4-Octet AS Specific BGP Extended Community (Further consideration)
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): Multi-RT `rt vpn import`/`rt vpn export`, per-VRF label export, and VRF route leaking (Parts 1–4)
