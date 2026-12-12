# MPLS troubleshooting

## Before you start

Finish `mpls-l3vpn-topologies-extranet-overlap`; you should be comfortable with Intermediate System to Intermediate System (IS-IS), Label Distribution Protocol (LDP), Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4), Linux Virtual Routing and Forwarding (VRF) tables, Route Targets (RTs), and two-label Multiprotocol Label Switching (MPLS) forwarding on FRRouting (FRR).

## Scenario

You are the on-call service-provider engineer for **Autonomous System (AS) 65000**. A redundant diamond MPLS core (`pe1 — p1 — pe2` north primary, `pe1 — p2 — pe2` south backup) carries two isolated Layer 3 Virtual Private Network (L3VPN) tenants: **Customer A** (`vrf cust-a`: `h1` ↔ `h2`) and **Customer B** (`vrf cust-b`: `h3` ↔ `h4`).

By design, the north path through core Label Switching Router (LSR) **p1** carries IS-IS metric `10` per link (total Provider Edge (PE) to PE metric `30`), while the south backup path through **p2** carries metric `30` per link (total metric `70`).

Following a maintenance window, four separate trouble tickets landed in your queue:

1. **Ticket 1 (Core routing):** Telemetry shows PE-to-PE core traffic is riding the backup south path (`p2`) instead of the primary north path (`p1`). Restore normal primary routing across `pe1–p1–pe2` while keeping all configured core protection features enabled.
2. **Ticket 2 (Customer A outage):** `h1` (`192.168.1.10`) cannot reach `h2` (`192.168.2.10`). Restore end-to-end connectivity for VRF `cust-a`.
3. **Ticket 3 (Customer B outage):** `h3` (`192.168.11.10`) cannot reach `h4` (`192.168.12.10`). Restore end-to-end connectivity for VRF `cust-b`.
4. **Ticket 4 (Customer B Transmission Control Protocol (TCP) stalls):** Once basic connectivity is restored, bulk TCP transfers (`iperf3`) between `h3` and `h4` connect and then stall, whereas Customer A (`h1 ↔ h2`) completes transfers cleanly. Restore reliable bulk TCP transfers between `h3` and `h4` without altering core transit router hardware link parameters (`p1` and `p2` physical links cannot be re-provisioned).

As in a real incident or expert practical exam, **no root causes are given**. Work layer by layer — underlay first, then overlay control plane, then data plane — to diagnose and resolve all four tickets.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| h1 | Customer A Site 1 | — | `eth1` 192.168.1.10/24 → pe1 (`cust-a`) |
| h3 | Customer B Site 1 | — | `eth1` 192.168.11.10/24 → pe1 (`cust-b`) |
| pe1 | Provider Edge 1 (AS 65000) | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → p1, `eth2` 10.0.3.0/31 → p2, `eth3` 192.168.1.1/24 (`cust-a`), `eth4` 192.168.11.1/24 (`cust-b`) |
| p1 | Primary Core LSR (North) | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → pe1, `eth2` 10.0.2.0/31 → pe2 |
| p2 | Backup Core LSR (South) | 10.255.0.3/32 | `eth1` 10.0.3.1/31 → pe1, `eth2` 10.0.4.0/31 → pe2 |
| pe2 | Provider Edge 2 (AS 65000) | 10.255.0.4/32 | `eth1` 10.0.2.1/31 → p1, `eth2` 10.0.4.1/31 → p2, `eth3` 192.168.2.1/24 (`cust-a`), `eth4` 192.168.12.1/24 (`cust-b`) |
| h2 | Customer A Site 2 | — | `eth1` 192.168.2.10/24 → pe2 (`cust-a`) |
| h4 | Customer B Site 2 | — | `eth1` 192.168.12.10/24 → pe2 (`cust-b`) |

Connect with `labctl connect mpls-troubleshooting pe1`, or click any node in the topology.

## Concepts for this lab

If you want a refresher on MPLS/L3VPN control-plane interactions and operational failure modes before starting triage, read `mpls-reading-vpn-topologies-and-ops` (and `mpls-reading-mpls-and-ldp` for LDP details). This section reviews the protocols, invariants, and layer-by-layer method you will use across all four tickets.

### The three-layer MPLS L3VPN stack

Every customer packet crossing an MPLS L3VPN depends on three layers working in strict bottom-to-top order. Always verify them from the bottom up, and always check **both directions** (`pe1 → pe2` and `pe2 → pe1`):

1. **Underlay (Interior Gateway Protocol (IGP) + LDP):** Intermediate System to Intermediate System (IS-IS) computes the shortest path between Provider Edge (PE) `/32` loopbacks. Note that a total PE-to-PE IS-IS path metric equals the sum of transit link metrics **plus** the remote PE's passive loopback metric (`10`), so two metric-`10` links yield total metric `30` (and two metric-`30` links yield `70`). Label Distribution Protocol (LDP) (`label local allocate host-routes`, `ordered-control`) attaches transport labels to those `/32` loopbacks.
2. **Overlay control plane (MP-BGP VPNv4 + VRF policy):** PEs exchange 12-byte VPN-IPv4 routes (`RD:IPv4`) over Multiprotocol Border Gateway Protocol (MP-BGP) (Address Family Identifier (AFI) 1 / Subsequent Address Family Identifier (SAFI) 128), stamped with **Route Target (RT)** Extended Communities (Request for Comments (RFC) 4364 §4.3) and a **20-bit VPN service label ≥ 16** (RFC 3032 §2.1, RFC 8277 §2). Export policy runs on the originating PE; import policy runs independently on the receiving PE.
3. **Data plane (LFIB + two-label stack + Maximum Transmission Unit (MTU)):** The ingress PE pushes `[outer LDP label (S=0) | inner VPN label (S=1)]`, core LSRs swap or pop (Penultimate Hop Popping (PHP)) the outer label, and the egress PE pops the inner VPN label via an inbound Label Forwarding Information Base (LFIB) entry bound directly to the target Virtual Routing and Forwarding (VRF) device (`dev <vrf> proto bgp`).

### LDP–IGP Synchronization (RFC 5443)

Because IS-IS can converge faster than LDP, a link whose IS-IS adjacency is `Up` without an operational, synchronized LDP session would attract MPLS transit traffic and silently blackhole it. **LDP–IGP Synchronization** (RFC 5443 §2–§3) prevents that blackhole: whenever LDP is not synchronized on an IS-IS interface, IS-IS advertises that link with the **maximum wide metric `16,777,214` (`0xFFFFFE`)** (RFC 5305 §3), steering transit traffic onto any healthy backup path until LDP reaches `Operational` and exchanges bindings. By default in FRRouting (FRR), the holddown timer is `0` (wait indefinitely until sync is achieved).

### MPLS encapsulation overhead and blackholes

Each 32-bit MPLS shim header adds **4 bytes** on the wire (RFC 3032 §2.1). A two-label L3VPN stack adds **8 bytes** on PE–P links, so a 1,500-byte customer Internet Protocol version 4 (IPv4) packet becomes **1,508 bytes** on the core wire. When an encapsulated frame exceeds a transit link's MTU, commercial core routers without customer VRF routes — and Linux's `mpls_router` — silently drop the frame instead of returning an Internet Control Message Protocol (ICMP) *Fragmentation Needed* message, breaking **Path MTU Discovery (PMTUD)** (RFC 1191).

Small control packets (84-byte pings, 60-byte Transmission Control Protocol (TCP) handshakes) cross cleanly while full-sized TCP data segments stall. Binary-searching with Don't Fragment (DF) pings (`ping -c2 -W1 -M do -s <payload> <dst>`, where total IPv4 bytes = `payload + 28` for the 20-byte IPv4 + 8-byte ICMP headers) reveals the exact maximum IPv4 packet size the path carries intact.

### Reading the diagnostic output in this lab

- **`show isis mpls ldp-sync`:** Shows per-interface `LDP-IGP Synchronization enabled: yes`, `holddown timer in seconds: 0`, and `State: Sync achieved` vs `Sync not achieved`.
- **`show bgp ipv4 vpn detail`:** Check the `Route Distinguisher`, `Extended Community: RT:...`, `Remote label` (must be a valid dynamically allocated label ≥ 16), and `Next Hop` (must be a reachable PE loopback with an LDP label).
- **`show ip route vrf <name>`:** Verify the remote prefix is installed with a two-label recursive FIB entry (`label <outer>/<inner>`), and verify both PEs symmetrically.
- **`show mpls table` (or Linux `ip -f mpls route`):** On an egress PE, confirm an inbound BGP label (`<label> BGP <vrf> -` / `<label> dev <vrf> proto bgp`) exists for every VRF expecting remote traffic.

## Part 1 — Ticket 1: Underlay path-selection triage

### The triage method

An MPLS L3VPN rests on a strict underlay chain: physical link health feeds IS-IS adjacencies and shortest-path metrics (International Organization for Standardization (ISO) 10589 / Request for Comments (RFC) 5305), which feed LDP discovery, TCP transport sessions, and loopback label bindings (RFC 5036 §2.5–§2.6).

In cores running **LDP–Interior Gateway Protocol (IGP) Synchronization** (RFC 5443), LDP status also feeds *back* into IS-IS: an interface whose LDP session is not synchronized advertises maximum wide metric `16777214` (`0xFFFFFE`) so transit traffic steers onto a backup path rather than blackholing over an unlabeled link.

```mermaid
flowchart TD
  A["Primary path bypassed"] --> B{"IS-IS adjacencies Up?"}
  B -->|no| C["Check link / IS-IS config"]
  B -->|yes| D{"Metric normal or 16777214?"}
  D -->|"16777214 (max)"| E["Check LDP-IGP sync & LDP neighbor on both ends"]
  D -->|other| F["Check configured interface metrics & LSDB"]
```

When a primary path is bypassed, rule out each underlay layer before touching BGP or VRFs:

- **Link and adjacency layer:** verify interfaces are up and IS-IS adjacencies are `Up` (`show isis neighbor`).
- **Metric and topology layer:** check configured interface metrics, overload bits, and Link-State Database (LSDB) entries (`show isis interface`, `show isis database detail`, `show ip route 10.255.0.4/32`).
- **Label-switching layer:** check LDP discovery, operational sessions, loopback bindings, and synchronization state (`show mpls ldp discovery`, `show mpls ldp neighbor`, `show mpls ldp ipv4 binding`, `show isis mpls ldp-sync`).

```show
title: Underlay path comparison across the redundant core
text: "Expected primary forwarding uses pe1–p1–pe2 (metric 30). After Task 1, Live mode on pe1–p1 observes MPLS traffic returning to the primary path."
live: {link: "pe1:eth1", filter: "mpls", label: "Primary MPLS", color: "#2b8a3e"}
simulate:
  - {path: [pe1, p2, pe2], label: "Observed: backup path (metric 70)", at: 0, color: "#c92a2a"}
  - {path: [pe1, p1, pe2], label: "Target: primary path (metric 30)", at: 1.8, color: "#2b8a3e"}
```

**Predict:** Inspect the underlay state on `pe1` and `p1` below. Compare what IS-IS *should* advertise for `pe1–p1–pe2` against what `pe1`'s Routing Information Base (RIB) and LSDB actually show, and trace the discrepancy to its root cause.

```on:pe1
show ip route 10.255.0.4/32
show isis neighbor
show isis interface
show isis mpls ldp-sync
show mpls ldp neighbor
```

```vendors
ios-xe:
  cmd: |
    show ip route 10.255.0.4
    show mpls ldp neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: show router ldp session
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

```on:p1
show isis neighbor
show isis mpls ldp-sync
show mpls ldp discovery
show mpls ldp neighbor
```

**Task 1.** Diagnose and resolve Ticket 1 so `pe1` and `pe2` forward across the primary north path (`pe1–p1–pe2`) at metric `30` with full underlay control-plane health and all core protection features intact.

Verify on `pe1` that `show ip route 10.255.0.4/32` selects `10.0.1.1` (`eth1`) at metric `30` with a valid LDP label, and verify control-plane state on both `pe1` and `p1`.

### What happened

Triage started at the symptom (`show ip route 10.255.0.4/32`), moved down to the IGP and label-distribution tables on both routers sharing the avoided link, and separated the *protective reaction* from the *underlying defect*. Fixing the root cause rather than disabling core safeguards restores both optimal path selection and blackhole protection during future link flaps.

> **Think about it:** Why should an engineer never "fix" an unexpected metric inflation by disabling core synchronization safeguards on a production backbone?

## Part 2 — Ticket 2: End-to-end L3VPN forwarding-stack triage

### The triage method

With the underlay healthy, isolate **Ticket 2** (Customer A: `h1` `192.168.1.10` ↔ `h2` `192.168.2.10`). An L3VPN outage can break at any boundary between the customer VRF, MP-BGP VPNv4 (RFC 4364 §4 & RFC 8277 §2), and the MPLS forwarding plane (RFC 3032 §2.1):

```mermaid
flowchart TD
  A["1. MP-BGP VPNv4 Established?"] --> B["2. VPNv4 NLRI has valid RD, RT, next hop, label >= 16?"]
  B --> C["3. Ingress VRF RIB has 2-label stack?"]
  C --> D["4. Egress PE LFIB maps inbound label to VRF?"]
```

| Checkpoint | What must be true in both directions | Diagnostic command |
|---|---|---|
| 1. MP-BGP VPNv4 session | `Established` between PE loopbacks with VPNv4 prefixes exchanged | `show bgp ipv4 vpn summary` |
| 2. VPNv4 Network Layer Reachability Information (NLRI) | Remote prefix present with valid Route Distinguisher (RD), matching RT, reachable PE next hop, and a **valid non-reserved service label (≥ 16)** | `show bgp ipv4 vpn detail` |
| 3. Ingress VRF RIB / Forwarding Information Base (FIB) | Remote prefix installed with a complete two-label stack `[outer transport / inner service]` | `show ip route vrf cust-a` |
| 4. Core & Egress Label Forwarding Information Base (LFIB) | Core LSR swaps/pops outer label; egress PE LFIB maps inbound service label to the destination VRF | `show mpls table` |

```show
title: End-to-end L3VPN verification checkpoints for Customer A
text: "Walk all four checkpoints symmetrically (pe1 → p1 → pe2 and pe2 → p1 → pe1). After Task 2, Live mode on pe1–p1 animates Customer A MPLS traffic."
live: {link: "pe1:eth1", filter: "mpls", label: "Cust-A MPLS", color: "#e8590c"}
simulate:
  - {path: [h1, pe1, p1, pe2, h2], label: "Forward: VRF → VPNv4 → LFIB → VRF", at: 0, color: "#e8590c"}
  - {path: [h2, pe2, p1, pe1, h1], label: "Return: VRF → VPNv4 → LFIB → VRF", at: 1.8, color: "#c2255c"}
```

**Predict:** Run the diagnostic commands below on both `pe1` and `pe2`. Compare Customer A's forward entry (`pe1 → pe2`) against its return entry (`pe2 → pe1`), and inspect `show mpls table` on both PEs to spot where the forwarding chain breaks.

```on:pe1
show bgp ipv4 vpn summary
show bgp ipv4 vpn detail
show ip route vrf cust-a
show mpls table
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show ip route vrf cust-a
    show mpls forwarding-table
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 detail
    show router 100 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:pe2
show ip route vrf cust-a
show mpls table
show running-config bgpd
```

**Task 2.** Diagnose and resolve Ticket 2 so `h1` (`192.168.1.10`) reaches `h2` (`192.168.2.10`) across VRF `cust-a` with a complete two-label MPLS stack in both directions.

Verify with `show ip route vrf cust-a` on `pe1`, `show mpls table` on `pe2`, and run **Ping Customer A (h1 → h2)** in **Tests** (or `ping -c 3 192.168.2.10` on `h1`).

### What happened

Comparing the forward and reverse VRF entries, VPNv4 attributes, and egress LFIBs side by side immediately revealed which checkpoint broke the two-label forwarding chain. In L3VPNs, seeing a prefix in `show ip route vrf` is never enough — always verify both labels in the stack and confirm the egress PE has a matching inbound LFIB entry pointing into the target VRF.

> **Think about it:** Suppose a junior engineer only ran `show bgp ipv4 vpn summary` and saw `Established` with non-zero `PfxRcd`. Why does a healthy BGP session count tell you almost nothing about whether the MPLS data plane can actually deliver customer packets?

## Part 3 — Ticket 3: Bidirectional VRF control-plane triage

### The triage method

Now investigate **Ticket 3** (Customer B: `h3` `192.168.11.10` ↔ `h4` `192.168.12.10`). A classic L3VPN trap is checking only the local PE (`pe1`) and assuming reachability is symmetric.

Because RFC 4364 §4.3 evaluates export policy on the originating PE and import policy separately on each receiving PE, a prefix can sit in the remote PE's VPNv4 table while failing to enter its VRF RIB — causing silent one-way failure where forward packets arrive but replies cannot return.

```mermaid
flowchart LR
  v1["Origin PE VRF"] -->|"export RT"| vpn["MP-BGP VPNv4 table"]
  vpn -->|"import RT match?"| v2["Remote PE VRF"]
```

Audit **both** directions independently:

1. Check `show ip route vrf cust-b` on `pe1` and `pe2` — confirm which PE has the remote `/24` and which does not.
2. Check `show bgp ipv4 vpn detail` on the PE missing the route — is the prefix absent from VPNv4 altogether (origin/export/session problem) or present with Extended Communities yet not imported (VRF policy problem)?
3. Compare `show running-config bgpd` across `pe1` and `pe2` for VRF `cust-b`.

```show
title: Bidirectional VPNv4 control-plane audit for Customer B
text: "Trace 192.168.11.0/24 (pe1 → pe2) and 192.168.12.0/24 (pe2 → pe1) independently through MP-BGP VPNv4 and VRF cust-b."
simulate:
  - {path: [pe2, p1, pe1], label: "Audit: 192.168.12.0/24 → pe1 cust-b", at: 0, color: "#1c7ed6"}
  - {path: [pe1, p1, pe2], label: "Audit: 192.168.11.0/24 → pe2 cust-b", at: 1.4, color: "#1c7ed6"}
```

**Predict:** Inspect `show ip route vrf cust-b` on both PEs and `show bgp ipv4 vpn detail` on `pe2`. Before looking at the running config, can you tell from the RIB and VPNv4 table alone whether the break is on the exporting PE or the importing PE?

```on:pe1
show ip route vrf cust-b
```

```on:pe2
show bgp ipv4 vpn detail
show ip route vrf cust-b
show running-config bgpd
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show ip route vrf cust-b
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 detail
    show router 200 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

**Task 3.** Diagnose and resolve Ticket 3 so both `pe1` and `pe2` carry bidirectional Customer B routes in VRF `cust-b` and `h3` (`192.168.11.10`) reaches `h4` (`192.168.12.10`).

Verify with `show ip route vrf cust-b` on both PEs and run **Ping Customer B (h3 → h4)** in **Tests** (or `ping -c 3 192.168.12.10` on `h3`).

### What happened

Comparing the MP-BGP VPNv4 table against the VRF RIB on both PEs cut the search space in half in seconds: a route present in `show bgp ipv4 vpn` with a valid next hop and label that does not appear in `show ip route vrf` narrows the fault straight to VRF import/export policy. Once fixed, both VRFs populated and Customer B Internet Control Message Protocol (ICMP) reachability came up cleanly.

> **Think about it:** If you had run **Capture** on `pe2–h4` (`pe2:eth4`) while pinging from `h3` to `h4` *before* fixing Ticket 3, what would you have observed, and how does capturing at the far end help distinguish a forward-path drop from a return-path routing failure?

## Part 4 — Ticket 4: Isolating bulk TCP transfer failures

### The triage method

Both Customer A and Customer B now pass standard ICMP pings. Run **Bulk TCP test Customer A (h1 → h2)** and **Bulk TCP test Customer B (h3 → h4)** from the **Tests** panel: Customer A finishes cleanly at 10 Mbit/s, while Customer B connects and stalls with repeated TCP retransmissions.

When small packets (84-byte pings, 60-byte TCP `SYN`/`SYN-ACK`/`ACK`) succeed while full-sized TCP segments stall, isolate the transport path methodically:

```mermaid
flowchart TD
  A["Small ICMP & TCP SYN succeed<br/>Bulk TCP stalls"] --> B["Compare working vs failing host<br/>(ip link show)"]
  B --> C["Binary-search DF ping size<br/>(ping -M do -s N)"]
  C --> D["Account for MPLS label overhead<br/>(+4 bytes per label)"]
```

- **Compare working vs failing endpoints:** inspect interface settings and routes (`ip link show`, `ip route show`) on `h1`/`h2` versus `h3`/`h4`, and check transit router interfaces on `pe1`, `p1`, and `pe2`.
- **Binary-search packet sizes with Don't Fragment (DF) probes:** use `ping -c2 -W1 -M do -s <payload> <dst>` (total Internet Protocol version 4 (IPv4) size = `payload + 28`, and each MPLS label adds 4 bytes per RFC 3032 §2.1) to find the exact maximum packet size that crosses the core intact.
- **Check Path Maximum Transmission Unit (MTU) Discovery (RFC 1191 / RFC 4821):** open **Capture** on `pe1–p1` and `pe1–h3` during a failing transfer or large DF ping to see where frames disappear and whether ICMP *Fragmentation Needed* ever returns.

```show
title: Comparing small control packets against full-sized TCP segments
text: "Reproduce Ticket 4 with Bulk TCP test Customer B (h3 → h4) in Tests, then compare against Customer A (h1 → h2) to isolate where large frames are dropped."
simulate:
  - {path: [h3, pe1, p1, pe2, h4], label: "Small ICMP / TCP SYN (succeeds)", at: 0, color: "#2b8a3e"}
  - {path: [h3, pe1, p1], label: "Full-size TCP data segment (stalls)", at: 1.6, color: "#c92a2a"}
```

**Predict:** Compare `ip link show eth1` on `h1` and `h3` (and on `p1`), and run `ping -c2 -W1 -M do -s <size> 192.168.12.10` with decreasing payload sizes from `h3`. What exact maximum IPv4 size traverses the two-label MPLS core cleanly, and why did TCP stall instead of recovering automatically?

```bash on:h3
ip link show eth1
timeout 8 iperf3 -c 192.168.12.10 -b 10M -t 2
```

```bash on:h1
ip link show eth1
timeout 8 iperf3 -c 192.168.2.10 -b 10M -t 2
```

**Task 4.** Diagnose and resolve Ticket 4 so bulk TCP transfers (`iperf3`) between `h3` and `h4` complete instead of stalling. Respect the operational constraint in the ticket: do **not** modify core router (`p1`/`p2`) link hardware parameters.

Verify by running **Bulk TCP test Customer B (h3 → h4)** in **Tests** (or `iperf3 -c 192.168.12.10 -b 10M -t 2` on `h3`) and confirming that the transfer completes at its capped 10 Mbit/s. A full-size segment is blackholed at 10 Mbit/s just as surely as at line rate, so a stall shows up as a receiver total near zero.

### What happened

Combining a working reference tenant (`h1 ↔ h2`), DF payload binary search, and interface comparison isolated an encapsulation-overhead blackhole without guessing. Because every MPLS shim header adds 4 bytes on PE–P links and transit LSRs may not return ICMP *Fragmentation Needed* into customer VRFs, TCP connections that exceed the encapsulated path capacity stall until the endpoint or edge aligns its payload budget to the transport path.

> **Think about it:** In production networks where you *do* control the core links, why is enabling jumbo/baby-giant frames across all PE–P and P–P interfaces vastly preferable to lowering customer host MTUs or relying on TCP Maximum Segment Size (MSS) clamping?

## Implementation notes

- **LDP GTSM is off in this lab (`ttl-security disable`):** FRR's `ldpd` enables the Generalized TTL Security Mechanism (GTSM, RFC 6720) by default; for IPv4 both peers negotiate it in their Hellos, and the session socket then only accepts packets that arrived with a Time to Live (TTL) of 254 or more (`ldpd/neighbor.c`, `nbr_gtsm_setup`, which lowers the RFC's 255 by one for a Linux MPLS quirk). With LDP–IGP Synchronization, a link whose LDP session is not up yet is advertised at the maximum metric, so the TCP connection for a *new* session on that link is routed the long way round the ring and arrives a few hops down (TTL 253 was seen here).

  GTSM drops it and the session never forms, which also keeps the link at the maximum metric. FRR's LDP documentation says multi-hop neighbors need GTSM disabled or `ttl-security hops` raised, so all four routers carry `ttl-security disable` under `address-family ipv4`. This is the same on every router and is not one of the tickets.
- **Linux `mpls_router` silent drops:** Linux's `net/mpls/af_mpls.c` silently drops MPLS packets that hit TTL = 0 or exceed an outgoing link's MTU rather than originating RFC 4950 ICMP error messages back into a customer VRF. That mirrors real carrier cores where P routers lack customer VRF routes or rate-limit ICMP generation.
- **Inspecting Linux kernel state alongside FRR:** When `vtysh` output looks ambiguous, pair it with Linux shell tools (`labctl exec --shell mpls-troubleshooting <node> ...` or the **Kernel** tab): `ip route show vrf <name>` verifies programmed `encap mpls` label stacks, `ip -f mpls route` verifies inbound LFIB bindings, and `ip link show` reveals kernel link parameters that FRR's `zebra` reads via Netlink rather than configuring directly.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-troubleshooting
```

## Further consideration

1. **LDP–IGP Synchronization holddown trade-offs (RFC 5443):** By default FRR's `mpls ldp-sync` waits indefinitely (`holddown timer in seconds: 0`) for LDP synchronization before restoring normal IS-IS metrics. In a network carrying both native IPv4 Internet traffic and MPLS L3VPNs, when would you configure a finite holddown timer versus infinite holddown, and what fails in each case if LDP crashes permanently on a link?
2. **A 90-second L3VPN triage playbook:** Build a minimal ordered checklist of 6 commands across underlay, MP-BGP VPNv4, VRF RIB, and LFIB that catches 95% of MPLS L3VPN outages (both symmetric and asymmetric) on any vendor platform.
3. **MPLS encapsulation overhead budgeting:** Suppose a carrier backbone stacks L3VPN + 3 Segment Routing transport labels + 2 backup labels + an 802.1Q tag (4 bytes) on top of standard 1500-byte Internet Protocol (IP) packets. What minimum Layer 2 payload MTU must every core link support to avoid fragmentation or MSS clamping?
4. **Proactive MPLS data-plane monitoring (RFC 8029):** Standard 84-byte ICMP pings miss packet-size blackholes, broken Equal-Cost Multi-Path (ECMP) members, and silent LFIB/FIB desynchronization. How does **MPLS Label Switched Path (LSP) Ping / Traceroute** (RFC 8029) validate that the data plane actually matches the control-plane Forwarding Equivalence Class (FEC) at every hop?

## Reference

- [RFC 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443#section-2): LDP IGP Synchronization — IS-IS maximum metric (`0xFFFFFE`) behavior (Part 1)
- [RFC 5036 §2.5–§2.6](https://www.rfc-editor.org/rfc/rfc5036#section-2.5): LDP discovery, session state machine, and label distribution diagnostics (Part 1)
- [RFC 6720 §3](https://www.rfc-editor.org/rfc/rfc6720#section-3) and [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): GTSM for LDP and `ttl-security disable` (Implementation notes)
- [RFC 4364 §4.3 & §5](https://www.rfc-editor.org/rfc/rfc4364#section-4.3): Route Target import/export policies and two-label MPLS L3VPN forwarding (Parts 2–3)
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277#section-2): BGP MPLS label encoding in VPNv4 updates (Part 2)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): MPLS 4-byte label stack entry overhead (Part 4)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191) & [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821): Path MTU Discovery and Packetization Layer PMTUD under blackhole conditions (Part 4)
- [RFC 8029](https://www.rfc-editor.org/rfc/rfc8029): Detecting Multiprotocol Label Switched (MPLS) Data-Plane Failures (LSP Ping) (Further consideration)
- [FRR 10.4 IS-IS, LDP, and BGP L3VPN documentation](https://docs.frrouting.org/en/latest/): `show isis mpls ldp-sync`, `show mpls ldp`, `show bgp ipv4 vpn`, and `show mpls table` (Parts 1–4)
