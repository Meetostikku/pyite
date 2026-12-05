# SRv6 L3VPN, BGP Prefix-SID, and service decapsulation

Earlier labs steered packets across an Internet Protocol (IP) version 6 core using `End` and `End.X` Segment Identifiers (SIDs) and host-side tunnels. In a real service provider network, the biggest reason carriers adopt Segment Routing over IPv6 (SRv6) is **Layer 3 Virtual Private Networks (L3VPNs)**: carrying isolated customer IPv4 and IPv6 routing tables across a shared backbone without running Multiprotocol Label Switching (MPLS) anywhere in the core.

## Two MPLS labels collapsed into one IPv6 address

In an MPLS L3VPN, every customer packet crossing the provider core carries a **two-label stack**:

- an **outer transport label** (from Label Distribution Protocol, LDP, or Segment Routing over MPLS, SR-MPLS) that tells core Provider (`P`) routers how to reach the egress Provider Edge (`PE`) router;
- an **inner Virtual Private Network (VPN) label** (from Multiprotocol Border Gateway Protocol, MP-BGP) that tells the egress PE which customer Virtual Routing and Forwarding (VRF) table to look the inner packet up in.

SRv6 collapses both jobs into **one 128-bit IPv6 address** (Request for Comments, RFC 9252 §1):

```mermaid
block-beta
  columns 3
  M1["MPLS L3VPN (8 B):"]:1 M2["Transport Label (20 b) + VPN Label (20 b)"]:1 M3["Customer IP Packet"]:1
  S1["SRv6 L3VPN (40 B):"]:1 S2["Outer IPv6 dst = fc00:0:3:1:: (Locator + VRF Func)"]:1 S3["Customer IP Packet"]:1
```

The top 48 bits (`fc00:0:3::/48`) are `pe2`'s **Locator**, advertised in Intermediate System to Intermediate System (IS-IS). The core router `p1` runs **no MPLS, no LDP, no IPv4, and no BGP** — it simply forwards the outer IPv6 packet toward `fc00:0:3::/48` using its plain IPv6 Forwarding Information Base (FIB). The next 16 bits (`:1::`) are `pe2`'s **Service Function**, which replaces the MPLS VPN label and tells `pe2` exactly which customer VRF table to consult.

Because a best-effort L3VPN path needs only one SID — the egress PE's service SID — the ingress PE uses **reduced encapsulation (`H.Encaps.Red`, RFC 8986 §5.2)** and inserts **no Segment Routing Header (SRH) at all**. On the wire between `pe1` and `pe2`, every customer packet is a bare 40-byte IPv6 header (`Next Header = 4` for IPv4-in-IPv6 or `41` for IPv6-in-IPv6, RFC 2473) wrapping the customer's packet.

| Property | MPLS L3VPN | SRv6 L3VPN |
|---|---|---|
| Reach the egress PE | Outer transport label (LDP / SR-MPLS) | Locator prefix (`fc00:0:3::/48`) in IS-IS |
| Identify the customer VRF | Inner VPN label (20 bits) | Service Function (`:1::`, 16 bits) in the SID |
| Core router requirements | MPLS forwarding plane + Label Forwarding Information Base (LFIB) | Plain Internet Protocol (IP) v6 forwarding only |
| Overhead (shortest path) | 8 bytes (two 4-byte labels) | 40 bytes (one IPv6 header, zero SRH) |
| Traffic engineering | Push extra MPLS labels | Add an SRH (or pack micro-SIDs in the address) |

## MP-BGP over IPv6: VPNv4 and VPNv6

Even though `pe1` and `pe2` connect across an IPv6-only core over their IPv6 loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`), a single Transmission Control Protocol (TCP) port 179 session carries **both** IPv4 VPN (`VPNv4`, Address Family Identifier 1 / Subsequent Address Family Identifier 128) and IPv6 VPN (`VPNv6`, AFI 2 / SAFI 128) routes. MP-BGP (RFC 4760) separates the transport session from the Network Layer Reachability Information (NLRI) carried inside `MP_REACH_NLRI` updates, and RFC 8950 (Extended Next Hop) lets IPv4 routes carry an IPv6 next hop directly.

Two classic L3VPN identifiers remain unchanged from MPLS:

- **Route Distinguisher (RD):** an 8-byte value (such as `10.255.0.3:100`) prepended to each customer prefix so two customers using overlapping private space (`192.168.1.0/24`) stay distinct in BGP.
- **Route Target (RT):** an 8-byte BGP extended community (such as `65000:100`) attached to exported routes. Each VRF imports routes whose RT matches its import policy, keeping customers isolated or building hub-and-spoke and extranet topologies.

## How BGP advertises service SIDs (RFC 9252)

To attach an SRv6 service SID to a VPNv4 or VPNv6 route, RFC 9252 §3 uses the **BGP Prefix-SID Attribute (Path Attribute Type 40, RFC 8669)**. Inside it sits a nested hierarchy of Type-Length-Value (TLV) records:

```mermaid
flowchart TD
  A["BGP Prefix-SID Attribute (Type 40)"] --> B["SRv6 L3 Service TLV (Type 5)"]
  B --> C["SRv6 SID Information Sub-TLV (Type 1)<br/>128-bit SID · Endpoint Behavior · Flags"]
  C --> D["SRv6 SID Structure Sub-Sub-TLV (Type 1)<br/>LBL · LNL · FL · AL · TPOS-L · TPOS-O"]
```

```figure
type: header
title: SRv6 L3 Service TLV, Type 5 (RFC 9252 §2), inside the BGP Prefix-SID attribute (Type 40)
fields:
  - {name: Type, bits: 8, value: 5, highlight: true, about: "5 means SRv6 L3 Service"}
  - {name: Length, bits: 16, about: "Length of the rest of the TLV in bytes"}
  - {name: Reserved, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: Sub-TLVs, bits: var, about: "One or more SRv6 SID Information sub-TLVs"}
```

```figure
type: header
title: SRv6 SID Information sub-TLV, Type 1 (RFC 9252 §3.1), for pe2's service SID
fields:
  - {name: Type, bits: 8, value: 1, about: "1 means SRv6 SID Information"}
  - {name: Length, bits: 16, about: "Length of the rest of the sub-TLV in bytes"}
  - {name: Reserved 1, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: SRv6 SID Value, bits: 128, value: "fc00:0:3:1::", highlight: true, about: "The 128-bit service SID"}
  - {name: SID Flags, bits: 8, about: "Unused; sent as 0"}
  - {name: Endpoint Behavior, bits: 16, about: "Which behavior the SID runs, such as End.DT4 or End.DT6"}
  - {name: Reserved 2, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: Sub-Sub-TLVs, bits: var, about: "Optional, such as the SID Structure"}
```

```figure
type: header
title: SRv6 SID Structure sub-sub-TLV, Type 1 (RFC 9252 §3.2.1)
fields:
  - {name: Type, bits: 8, value: 1, about: "1 means SRv6 SID Structure"}
  - {name: Length, bits: 16, value: 6, about: "Length of the rest in bytes"}
  - {name: Locator Block Length, short: LBL, bits: 8, about: "Bits in the Locator Block"}
  - {name: Locator Node Length, short: LNL, bits: 8, about: "Bits in the Locator Node"}
  - {name: Function Length, short: FL, bits: 8, about: "Bits in the Function"}
  - {name: Argument Length, short: AL, bits: 8, about: "Bits in the Argument"}
  - {name: Transposition Length, short: TPOS-L, bits: 8, about: "Bits of the SID moved into the BGP label field"}
  - {name: Transposition Offset, short: TPOS-O, bits: 8, about: "Bit position where the moved bits start"}
```

Each layer carries specific facts:

- **SRv6 L3 Service TLV (Type 5):** marks the SID as belonging to an L3 overlay service (VPNv4, VPNv6, or global IPv4/IPv6).
- **SRv6 SID Information Sub-TLV (Type 1):** carries the 128-bit SID value and the 16-bit **Endpoint Behavior** codepoint (from the IANA SRv6 Endpoint Behaviors registry, e.g., `End.DT4`, `End.DT6`, `End.DT46`, or `End.DX4`).
- **SRv6 SID Structure Sub-Sub-TLV (Type 1):** carries the bit lengths — Locator Block Length (`LBL`), Locator Node Length (`LNL`), Function Length (`FL`), Argument Length (`AL`) — plus two fields used by **Transposition**: Transposition Length (`TPOS-L`) and Transposition Offset (`TPOS-O`).

### Why Transposition exists (RFC 9252 §4)

BGP packs multiple prefixes into one `UPDATE` message only when they share identical path attributes. If `pe2` hosts 500 customer VRFs and puts each VRF's unique 128-bit service SID straight into Path Attribute 40, then routes from different VRFs have different path attributes and can never be packed together — multiplying BGP `UPDATE` count by the number of VRFs.

**Transposition** (RFC 9252 §4.1) solves this neatly:

1. In the Prefix-SID attribute, `pe2` advertises only the shared **Locator** (`fc00:0:3::`, with the Function bits zeroed) and sets `TPOS-L = 16`, `TPOS-O = 48`.
2. `pe2` places each VRF's 16-bit **Function** (`0x0001`, `0x0002`, …) into the existing 20-bit **MPLS Label** field that already exists inside every VPNv4/VPNv6 NLRI entry.
3. Because every VRF now shares the exact same Path Attribute 40, BGP packs routes from different VRFs into shared `UPDATE` messages. On receipt, `pe1` reads `TPOS-O` and `TPOS-L`, extracts the 16-bit Function from the NLRI label field, and splices it back into `fc00:0:3::` at bit offset 48 to reconstruct `fc00:0:3:1::`.

## Service decapsulation behaviors (RFC 8986 §4)

When an encapsulated packet arrives at the egress PE (or gateway host), the local SID's behavior decides how it is decapsulated and forwarded:

| Behavior | RFC 8986 | Inner packet check | Action after stripping outer IPv6 (+ SRH) | Typical use |
|---|---|---|---|---|
| **`End.DX4`** | §4.4 | `Next Header == 4` (IPv4) | Forward straight to one fixed IPv4 next hop out one interface (no FIB lookup) | Dedicated per-Customer Edge (CE) or per-appliance cross-connect |
| **`End.DT4`** | §4.7 | `Next Header == 4` (IPv4) | Look up inner IPv4 destination in a specific VRF IPv4 table | Per-VRF IPv4 L3VPN |
| **`End.DT6`** | §4.8 | `Next Header == 41` (IPv6) | Look up inner IPv6 destination in a specific VRF IPv6 table | Per-VRF IPv6 L3VPN or unrouted IPv6 overlay |
| **`End.DT46`** | §4.9 | `Next Header == 4` or `41` | Inspect inner IP version nibble (`4` → VRF IPv4 table, `6` → VRF IPv6 table) | Single SID per dual-stack VRF (halves SID state) |

All four behaviors first verify that **`Segments Left == 0`** (if an SRH is present) and that the inner `Next Header` matches the behavior. If an IPv4 packet (`Next Header = 4`) arrives at an `End.DT6` SID, the router drops it silently rather than misinterpreting IPv4 bytes as an IPv6 header.

```mermaid
flowchart TD
  A["Packet hits egress PE<br/>dst = End.DT46 SID"] --> B{"SL == 0?"}
  B -->|No| X["Drop (ICMPv6 Param Problem)"]
  B -->|Yes| C["Strip outer IPv6 (+ SRH)"]
  C --> D{"Inner IP version?"}
  D -->|4| E["Lookup in VRF IPv4 table"]
  D -->|6| F["Lookup in VRF IPv6 table"]
  E --> G["Forward to CE"]
  F --> G
```

## VRF isolation on Linux and FRR

On a Linux-backed router such as FRRouting (FRR), each VRF is a Linux VRF device tied to a dedicated kernel routing table (for example, `vrftable 100` for `cust-a`). Two kernel details matter whenever you run SRv6 L3VPNs on Linux:

- **Strict VRF mode:** Linux refuses to install `End.DT4`, `End.DT6`, or `End.DT46` bound to a `vrftable` unless `net.vrf.strict_mode` is enabled. That guarantees a strict 1-to-1 mapping between VRF devices and kernel table IDs so two customers can never accidentally share one table.
- **Outer destination lookup:** when a customer packet arrives on a VRF-enslaved interface, Linux policy routing checks the VRF's table first. Because the *outer* SRv6 destination (`fc00:0:3:1::`) lives in the `main` (underlay) table rather than the customer VRF, an IPv6 policy rule matching the SRv6 locator block must direct outer lookups to `main` ahead of the VRF rule.

## What goes wrong and how you'd see it

- **Missing MP-BGP locator binding:** `pe1` and `pe2` establish iBGP and exchange VPN prefixes, yet no SRv6 SID is attached because BGP was never pointed at Zebra's locator. Customer routes appear in BGP without an SRv6 SID and cannot be installed for encapsulation.
- **Route Target mismatch:** `pe2` advertises `192.168.2.0/24` with an `End.DT4` SID into `VPNv4`, and `pe1` receives it in the global VPN table, but `pe1`'s VRF `cust-a` never imports it because its import RT differs.
- **Wrong decapsulation behavior:** a sender wraps an IPv4 packet toward a SID programmed as `End.DT6` instead of `End.DT4` or `End.DX4`. The core forwards the outer IPv6 packet cleanly to the egress node's ingress interface, and nothing leaves the customer-facing interface.
- **Unfiltered service SIDs at the edge:** because `End.DT4`, `End.DT6`, and `End.DT46` inject decapsulated packets straight into a customer VRF, failing to filter the SRv6 locator block on customer-facing and external interfaces lets an attacker bypass VRF isolation entirely.

## Check your understanding

1. In an SRv6 L3VPN across `pe1–p1–pe2`, what routing state does core router `p1` need in order to forward Customer A's IPv4 traffic?

   <details class="deeper"><summary>Answer</summary>

   Only plain IPv6 routes to `pe1`'s and `pe2`'s `/48` locators (from IS-IS). `p1` needs no MPLS, no IPv4, no BGP, and no customer routes.

   </details>

2. How does RFC 9252 Transposition keep BGP from sending separate `UPDATE` messages for every customer VRF on a PE?

   <details class="deeper"><summary>Answer</summary>

   It puts only the shared Locator prefix in the BGP Prefix-SID attribute (with Function bits zeroed) and carries each VRF's unique 16-bit Function inside the existing VPN NLRI label field, so routes from different VRFs share identical path attributes and pack into the same `UPDATE`.

   </details>

3. What happens if an IPv4 packet (`Next Header = 4`) is encapsulated toward a SID whose local behavior is `End.DT6`?

   <details class="deeper"><summary>Answer</summary>

   The egress node checks the inner Next Header, sees IPv4 instead of IPv6, and drops the packet instead of forwarding it into the IPv6 table.

   </details>

4. Why does `End.DT46` cut service SID state in half compared to `End.DT4` + `End.DT6`, and when might you still prefer `End.DX4`?

   <details class="deeper"><summary>Answer</summary>

   A dual-stack VRF needs only one `End.DT46` SID instead of separate IPv4 and IPv6 SIDs because `End.DT46` inspects the inner IP version nibble to pick the right table. You would still choose `End.DX4` when you need a dedicated cross-connect straight to one fixed IPv4 next hop (such as a specific CE or appliance) without a VRF FIB lookup.

   </details>

## Where you'll see this

- `srv6-host-steering-h-encaps-dt6`: `H.Encaps` and `End.DT6` for unrouted IPv6 subnets.
- `srv6-host-steering-h-encaps-dx4`: `H.Encaps` and `End.DX4` for IPv4 across an IPv6-only core.
- `srv6-l3vpn-mpbgp-locator`: IPv6 MP-BGP carrying VPNv4/VPNv6 and binding BGP to Zebra's locator.
- `srv6-l3vpn-end-dt4-dt6`: per-address-family `End.DT4` and `End.DT6` service SIDs with zero SRH.
- `srv6-l3vpn-end-dt46`: consolidating both address families onto a single `End.DT46` SID per VRF.
- `srv6-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
