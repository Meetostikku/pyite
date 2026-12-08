# L3VPN topologies, RT policy, and MPLS operations

A symmetric Route Target (RT) — where every Virtual Routing and Forwarding (VRF) instance exports and imports the same tag — builds a flat, any-to-any Virtual Private Network (VPN). Real enterprise and service-provider networks rarely stop there. Security teams want branch-to-branch traffic inspected at a central firewall; managed-service teams want one shared Domain Name System (DNS) or monitoring platform reachable by hundreds of isolated customers; and on-call engineers need a disciplined way to isolate outages when a multi-label network stops passing traffic.

This lesson explains how **asymmetric Route Targets** (Request for Comments (RFC) 4364 §4.3.5) engineer hub-and-spoke and shared-services topologies, where overlapping addresses hit a hard boundary, how **Route Target Constrain (RTC)** (RFC 4684) scales RT policy, and how to troubleshoot any Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Network (L3VPN) layer by layer.

## Asymmetric Route Targets: one route, multiple topologies

Because a Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4) route can carry **multiple** RT Extended Communities at once, and because a VRF's **export** list and **import** list are configured independently, RTs act like a directed graph of route flow:

- If VRF A exports `RT X` and VRF B imports `RT X`, routes flow from **A to B**.
- If VRF B does *not* export `RT X` (or VRF A does *not* import it), routes do **not** flow back unless a second RT authorizes the reverse direction.

Crucially, FRR enforces a **VPN re-export split-horizon rule** (a route imported from the VPN table is not "injectable into VPN", `bgpd/bgp_mplsvpn.h`): a VRF exports only routes learned locally (connected, static, or Customer Edge (CE) routing protocols). It **never** re-exports a route that it imported from MP-BGP VPNv4 back into MP-BGP. That rule prevents accidental route transit between unrelated tenants, and it also shapes how hub-and-spoke networks must be built.

## Two-VRF Hub-and-Spoke L3VPN

Many enterprises forbid direct branch-to-branch traffic: every packet from Spoke 1 to Spoke 2 must pass through a central headquarters firewall or Intrusion Detection System (IDS) (**Hub CE**). Think of a bank where local branches cannot wire cash directly to one another; every transfer passes through the central vault for inspection.

To enforce that hairpin across an MPLS core, operators split the Route Target into an **asymmetric pair**:

- **Spoke RT** (for example, `65000:101`): exported by every spoke VRF, imported only by the hub.
- **Hub RT** (for example, `65000:100`): exported only by the hub, imported by every spoke VRF.

| VRF | Export RT | Import RT | What it holds |
|---|---|---|---|
| **Spoke VRFs** (on spoke PEs) | `65000:101` (Spoke) | `65000:100` (Hub) | Own local Local Area Network (LAN) + the Hub's summary or default route (never other spokes' `/24`s) |
| **`hub-in`** (on Hub PE) | none | `65000:101` (Spoke) | All spoke `/24` prefixes; advertises them to the Hub CE |
| **`hub-out`** (on Hub PE) | `65000:100` (Hub) | none | Summary route (such as `192.168.0.0/16` or `0.0.0.0/0`) learned from the Hub CE; exports it to all spokes |

Why does the Hub Provider Edge (PE) router need **two** VRFs (`hub-in` and `hub-out`) and two logical links (or 802.1Q subinterfaces) to the Hub CE?

Suppose the Hub PE tried to put both the spoke routes and the Hub CE into a **single** VRF. When a packet from Spoke 1 (`192.168.1.10`) destined for Spoke 2 (`192.168.2.10`) arrived at the Hub PE, that single VRF would already contain the more-specific `/24` route to Spoke 2 (`192.168.2.0/24`). Longest-prefix match would bounce the packet straight back into the MPLS core toward Spoke 2 — **completely bypassing the Hub CE firewall**.

Splitting the Hub PE into `hub-out` and `hub-in` forces a physical hairpin:

```mermaid
flowchart TD
  S1["Spoke 1 PE (VRF corp)<br/>matches 192.168.0.0/16 via Hub PE"] -->|"MPLS (VPN label for hub-out)"| HO["Hub PE (VRF hub-out)<br/>only knows Hub CE"]
  HO -->|"plain IPv4"| CE["Hub CE / Firewall<br/>inspects packet · matches 192.168.2.0/24"]
  CE -->|"plain IPv4"| HI["Hub PE (VRF hub-in)<br/>holds all spoke /24 routes"]
  HI -->|"MPLS (VPN label for Spoke 2)"| S2["Spoke 2 PE (VRF corp)"]
```

Notice one subtle BGP detail on the Hub CE. If the Hub CE originates a fresh **summary** route (like `192.168.0.0/16`) into `hub-out`, its `AS_PATH` contains only the Hub CE's Autonomous System Number (ASN). If instead the Hub CE tries to re-advertise the specific spoke `/24` routes back into `hub-out`, those routes already carry the provider's ASN (`65000`), so the Hub PE's `hub-out` VRF would reject them under external BGP (eBGP) loop prevention unless `allowas-in` is explicitly enabled on `hub-out`.

<details class="deeper"><summary>Going deeper: two spokes on the same PE, and half-duplex VRFs</summary>

The two-VRF hub works because the spoke PE's VRF holds only its own site and the hub's summary. But what if Spoke 1 and Spoke 3 are both attached to the *same* spoke PE, in the same VRF `corp`? That VRF now holds both sites' `/24`s as local routes, and Spoke 1 reaches Spoke 3 inside the PE without ever visiting the hub. RTs can't help, because no route crosses MP-BGP.

The fix mirrors the hub: split the spoke PE too. A **half-duplex VRF** design gives the spoke PE an *upstream* VRF that holds only the hub's routes (used to forward traffic arriving from the spokes) and a *downstream* VRF that holds the spokes' routes (used for traffic arriving from the core). Each spoke interface receives traffic into the upstream VRF but is reached through the downstream VRF. The PE then has no single table in which one spoke can see another. Cisco documents this as the "MPLS VPN Half-Duplex VRF" feature, configured on the spoke PE, and notes that it removes an earlier need for one VRF per spoke.

</details>

## Multi-tenant Shared Services and the overlapping-address boundary

A **Shared Services** (or **extranet**) VRF hosts central infrastructure — such as DNS, Network Time Protocol (NTP), or monitoring servers on `172.16.100.0/24` — that multiple independent customer VPNs must reach, while keeping those customers strictly isolated from one another.

Using one symmetric RT (`65000:900`) on `shared` and every customer VRF would be a security disaster: Customer A would export `65000:900`, Customer B would import `65000:900`, and tenant isolation would collapse into one flat mesh.

Instead, shared services uses a second **asymmetric RT pair**:

- **`vrf shared`** exports **`65000:900`** (its own `172.16.100.0/24` only) and imports **`65000:901`**.
- **Each subscriber VRF** adds **`export 65000:901`** and **`import 65000:900`** alongside its existing VPN RTs.

```mermaid
flowchart LR
  A["Tenant A VRF<br/>export 65000:901<br/>import 65000:900"] -->|"Tenant A prefixes (RT 65000:901)"| SH["Shared Services VRF<br/>export 65000:900<br/>import 65000:901"]
  SH -->|"172.16.100.0/24 (RT 65000:900)"| A
  SH -->|"172.16.100.0/24 (RT 65000:900)"| B["Tenant B VRF<br/>export 65000:901<br/>import 65000:900"]
  B -->|"Tenant B prefixes (RT 65000:901)"| SH
```

Tenant A never imports Tenant B's routes (Tenant B exports `65000:901`, which Tenant A does not import), and `vrf shared` never re-exports Tenant A's routes back into MP-BGP because of the VPN re-export split-horizon rule. Even better, a hub-and-spoke tenant can participate in **both** topologies at once: a spoke route stamped with `RT:65000:101` and `RT:65000:901` is imported by both `hub-in` and `shared`, while other spokes ignore both tags.

### Where overlapping addresses break

Unique **Route Distinguishers (RDs)** let two customers on the same PE both use `192.168.1.0/24` inside MP-BGP (`10.255.0.1:100:192.168.1.0/24` versus `10.255.0.1:200:192.168.1.0/24`). **That protection ends the moment a route is imported into a single VRF.**

When `vrf shared` imports routes into its own Internet Protocol version 4 (IPv4) Routing Information Base (RIB), the 8-byte RD is stripped. If both Tenant A and Tenant B export `192.168.1.0/24` with `RT 65000:901`, both land as plain `192.168.1.0/24` inside `vrf shared`. BGP runs best-path selection and installs only **one** winner — silently breaking return traffic for the losing tenant (or worse, sending Tenant B's replies to Tenant A).

Therefore, every prefix imported into a shared VRF must be **unique inside that VRF**. Operators enforce that boundary in one of three ways:

1. **Scope extranet RT export** only to non-overlapping sites or prefixes (using per-PE RTs or an export route-map matching a prefix-list).
2. **Assign non-overlapping extranet subnets** for hosts that need shared services.
3. **Place stateful Network Address Translation (NAT)** at the edge of the overlapping site so it appears with a unique address inside `vrf shared`.

## Scaling RT policy: Route Target Constrain (RFC 4684)

In a small network, every PE receives every VPNv4 route from its Route Reflectors (RRs) and silently discards the ones whose RTs do not match any local VRF. In a carrier network with 500 PEs and 2,000 VRFs, a PE that hosts only 10 VRFs wastes memory and Central Processing Unit (CPU) discarding 99% of the updates it receives.

**Route Target Constrain (RTC)** (RFC 4684) turns RT filtering into a BGP address family (**Address Family Identifier (AFI) 1 / Subsequent Address Family Identifier (SAFI) 132**). Each PE advertises its local import RTs as RTC routes to the RR. The RR builds an outbound filter per PE and reflects only the VPNv4 routes that actually match a PE's advertised import RTs.

<details class="deeper"><summary>Going deeper: what an RTC route looks like and how the RR uses it</summary>

An RTC route is tiny. Its Network Layer Reachability Information (NLRI) is the advertising network's AS number (4 bytes) followed by the 8-byte Route Target, so up to 96 bits, with a prefix length that allows wildcards (RFC 4684 §4). A PE with VRFs importing `65000:100` and `65000:900` sends two RTC routes, one per RT. A prefix length of 0 is the **default route target**: "send me every VPN route", for a speaker that needs the full table, such as a route reflector. Each PE then receives only what it imports.

The RR treats the RTC routes it receives from each client as that client's **outbound filter**: it sends a VPNv4 route to a client only if one of the route's RTs matches an RTC route the client advertised. When a new VRF appears on a PE, the PE advertises a new RTC route, and the RR then sends it the matching VPNv4 routes.

The order matters during start-up. RFC 4684 §6 says speakers should send an End-of-RIB marker for the RTC address family (AFI 1, SAFI 132) once their initial RTC routes are sent, so VPN routes can follow; a speaker that holds back VPN routes until then must limit the wait (60 s by default).

</details>

## Operating and troubleshooting MPLS L3VPNs layer by layer

Because an MPLS L3VPN stacks three independent layers — **underlay**, **overlay control plane**, and **MPLS data plane** — guessing at symptoms wastes time. Experienced engineers isolate faults strictly from bottom to top, checking **both directions** symmetrically:

```mermaid
flowchart TD
  L1["Layer 1: Underlay IGP & LDP<br/>Links up · IS-IS adjacencies · metrics · LDP Operational · loopback bindings"] --> L2["Layer 2: Overlay MP-BGP VPNv4 & VRF<br/>Session Established · RD/RT match · valid VPN label >= 16 · both PEs"]
  L2 --> L3["Layer 3: Data Plane & MTU<br/>2-label ingress FIB · core LFIB swap/PHP · egress LFIB → VRF · MTU headroom"]
```

### Layer 1: Underlay routing and label distribution

1. Verify physical links and Interior Gateway Protocol (IGP) adjacencies (for example, Intermediate System to Intermediate System (IS-IS)).
2. Check IGP metrics and the shortest path between PE loopbacks. Remember that a link's total path metric includes every transit link metric **plus** the remote PE's passive loopback metric (commonly `10`). If a link shows maximum wide metric **`16,777,214` (`0xFFFFFE`)** while the IS-IS adjacency is `Up`, **Label Distribution Protocol (LDP)–IGP Synchronization (RFC 5443)** is holding traffic off that link because LDP is not synchronized there.
3. Verify LDP discovery, `Operational` sessions, and loopback `/32` bindings in both the Label Information Base (LIB) and Label Forwarding Information Base (LFIB).

### Layer 2: Overlay control plane (MP-BGP VPNv4 and VRFs)

1. Confirm the MP-BGP VPNv4 session between PE loopbacks is `Established`.
2. Inspect the VPNv4 table on **both** PEs. A route that is missing from the VPNv4 table entirely points to the originating PE (missing redistribution, missing PE–CE route, or missing VPN export). A route that *is* present in the VPNv4 table with a valid next hop yet missing from the target VRF points to a **Route Target import/export mismatch**.
3. Check the VPN service label advertised with the route: a valid dynamically allocated label is always **≥ 16** (RFC 3032 §2.1). A missing or unallocated label prevents the ingress PE from building a working two-label stack and leaves the egress PE with no inbound LFIB entry pointing into the VRF.

### Layer 3: Data plane, encapsulation overhead, and path probes

1. On the ingress PE, confirm the VRF Forwarding Information Base (FIB) installs a **two-label stack** `[outer LDP transport label / inner VPN service label]`.
2. On the egress PE, confirm the LFIB maps the inbound VPN label directly to the destination VRF.
3. **Maximum Transmission Unit (MTU) blackholes:** If small 84-byte Internet Control Message Protocol (ICMP) pings and 60-byte Transmission Control Protocol (TCP) handshakes succeed while bulk TCP transfers stall, suspect MPLS encapsulation overhead. Each MPLS label adds **4 bytes** (+8 bytes for a two-label L3VPN stack). A 1,500-byte IPv4 customer packet becomes **1,508 bytes** on the PE–P link. Because core P routers often have no route back into customer VRFs (and Linux's `mpls_router` silently drops oversized MPLS frames), **Path MTU Discovery (PMTUD)** (RFC 1191) never receives an ICMP *Fragmentation Needed* message, and TCP stalls indefinitely. Binary-searching packet sizes with the IPv4 **Don't Fragment (DF)** bit set (`total IPv4 bytes = ICMP payload + 28`) pinpoints the exact maximum payload size the core can carry.
4. **Proactive data-plane checks (RFC 8029):** In production cores, standard Internet Protocol (IP) pings cannot verify that every Equal-Cost Multi-Path (ECMP) link's LFIB matches the control plane. **MPLS Label Switched Path (LSP) Ping and Traceroute** (RFC 8029) sends User Datagram Protocol (UDP) port `3503` probes carrying the target Forwarding Equivalence Class (FEC) inside the MPLS tunnel so the egress Label Switching Router (LSR) can verify that the packet actually arrived on the expected LSP.

## Reference

- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364#section-4.3.5): building VPN topologies with Route Targets
- [RFC 4684 §4, §6, §7](https://www.rfc-editor.org/rfc/rfc4684#section-4): Route Target Constrain: NLRI format and SAFI 132, End-of-RIB and start-up, purpose
- [RFC 8029](https://www.rfc-editor.org/rfc/rfc8029): MPLS LSP Ping and Traceroute (UDP port 3503)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191): Path MTU Discovery
- [RFC 5443](https://www.rfc-editor.org/rfc/rfc5443): LDP–IGP synchronization
- [FRR source bgpd/bgp_mplsvpn.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.h): `is_route_injectable_into_vpn`, no re-export of VPN-imported routes
- [Cisco IOS: MPLS VPN Half-Duplex VRF](https://www.cisco.com/en/US/docs/ios-xml/ios/mp_l3_vpns/configuration/15-2mt/mp-vpn-half-dup-vrf.html): upstream and downstream VRFs on the spoke PE

## Check your understanding

1. Why does a Hub-and-Spoke L3VPN require **two** VRFs (`hub-in` and `hub-out`) on the Hub PE rather than a single VRF?

   <details class="deeper"><summary>Answer</summary>

   If the Hub PE held all spoke `/24` routes in a single VRF, packets arriving from Spoke 1 destined for Spoke 2 would match Spoke 2's `/24` directly inside that VRF and bounce straight back into the MPLS core, completely bypassing the Hub CE firewall. Separating `hub-out` (spokes → Hub CE) and `hub-in` (Hub CE → spokes) forces every spoke-to-spoke packet to hairpin through the Hub CE.

   </details>

2. Tenant A and Tenant B both use `192.168.1.0/24` with different RDs (`10.255.0.1:100` and `10.255.0.1:200`). Why can't both sites export `192.168.1.0/24` into the same `vrf shared`?

   <details class="deeper"><summary>Answer</summary>

   RDs keep overlapping prefixes unique only inside MP-BGP VPNv4. Once routes are imported into a single IPv4 VRF (`vrf shared`), the RD is stripped, so the two `192.168.1.0/24` prefixes collide and BGP installs only one winner — breaking return traffic for the other tenant.

   </details>

3. A customer reports one-way failure between Site 1 (`pe1`) and Site 2 (`pe2`). On `pe2`, the prefix from Site 1 appears in the MP-BGP VPNv4 table with a valid next hop and label `80`, but it does not appear in `pe2`'s VRF routing table. What class of fault is this?

   <details class="deeper"><summary>Answer</summary>

   A VRF Route Target import/export policy mismatch. Because the route reached `pe2`'s VPNv4 table intact, the underlay and MP-BGP session are healthy; the route simply failed to match `pe2`'s VRF import RT list.

   </details>

4. Small pings succeed across a two-label MPLS L3VPN, and TCP handshakes complete, yet bulk file transfers immediately stall. If the core links have a strict 1,500-byte MTU, what is the largest IPv4 packet that can cross the two-label PE–P link without dropping?

   <details class="deeper"><summary>Answer</summary>

   1,492 bytes (1,500 minus 8 bytes for the two 4-byte MPLS shim headers). In an IPv4 DF ping (20-byte IP header + 8-byte ICMP header = 28 bytes), that corresponds to a maximum ICMP payload of 1,464 bytes.

   </details>

## Where you'll see this

- `mpls-l3vpn-topologies-overlapping-prefixes` (and the `mpls-l3vpn-topologies` series): overlapping `192.168.1.0/24` isolation, two-VRF Hub-and-Spoke hairpinning, and multi-tenant Shared Services with scoped extranet RTs.
- `mpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `srmpls-traffic-engineering-color-steering`: steering L3VPN traffic onto explicit Segment Routing paths using Color Extended Communities.
