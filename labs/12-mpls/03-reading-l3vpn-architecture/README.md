# MPLS L3VPN architecture: VRFs, MP-BGP VPNv4, and the two-label stack

Before Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Networks (L3VPNs) (Request for Comments (RFC) 4364), connecting an enterprise's branch offices over a shared provider backbone meant building an overlay of Layer 2 circuits — Frame Relay or Asynchronous Transfer Mode (ATM) Permanent Virtual Circuits (PVCs) — or Generic Routing Encapsulation (GRE) tunnels between every pair of sites. Adding a twentieth branch meant configuring nineteen new tunnels.

RFC 4364 replaced that `N × (N − 1) / 2` mesh with a **peer-to-peer Virtual Private Network (VPN)**. Each Customer Edge (CE) router peers only with its local Provider Edge (PE) router. The PEs exchange customer routes across the backbone using Multiprotocol Border Gateway Protocol (MP-BGP), while core Label Switching Routers (LSRs) — the **P** routers — forward solely on MPLS labels and never run Border Gateway Protocol (BGP) at all.

This lesson walks through every piece of that architecture: the BGP-free core, Virtual Routing and Forwarding (VRF) isolation, Route Distinguishers (RDs) versus Route Targets (RTs), VPN service labels, the two-label data plane, and same-Autonomous System Number (ASN) customer routing.

## The BGP-free core and next-hop recursion

In a provider backbone with 200 PEs and 50,000 customer prefixes, only the PEs attach to customers. The P routers in the middle only need to know how to reach the **200 PE loopback `/32` addresses**.

1. The Interior Gateway Protocol (IGP) — such as Intermediate System to Intermediate System (IS-IS) — advertises only core links and PE/P `/32` loopbacks.
2. The Label Distribution Protocol (LDP) allocates transport labels **only for `/32` host routes** (loopbacks), keeping every P router's Label Forwarding Information Base (LFIB) tiny.
3. The PEs open internal BGP (iBGP) sessions between their `/32` loopbacks (directly in small networks, or via a **Route Reflector (RR)** at scale). When `pe2` advertises a customer prefix such as `192.168.2.0/24`, it sets the BGP next hop to its own loopback (`10.255.0.3`).
4. When `pe1` receives that route, it resolves `10.255.0.3` recursively through its global routing table and LDP table to find the outer transport label to `p1`. `p1` never hears `192.168.2.0/24` and has no BGP configuration.

## Virtual Routing and Forwarding (VRF) isolation

A single PE serves many independent customers at once, and almost every enterprise uses the same private Internet Protocol version 4 (IPv4) subnets (`10.0.0.0/8`, `192.168.1.0/24`). Putting all customer routes into one shared Routing Information Base (RIB) would overwrite routes and leak packets across company boundaries.

A **VRF** (RFC 4364 §3) gives each customer its own isolated RIB and Forwarding Information Base (FIB) inside the PE. Each CE-facing interface is bound to exactly one VRF, and the PE runs an isolated PE–CE routing instance (external BGP (eBGP), Open Shortest Path First (OSPF), or static routes) inside that VRF.

Think of a multi-tenant office building where every company has its own locked mailroom and its own internal directory. Two companies can both have a "Suite 101" without mail ever crossing between them.

On Linux-based routers such as FRRouting (FRR), a VRF is a lightweight Layer 3 master device linked to a dedicated kernel routing table (for example, table `100`). One important Linux detail: if a packet lookup misses every route in a Linux VRF table, the kernel's policy routing moves on to the next rule, and eventually to the `main` (global) table (`net/core/fib_rules.c`). To seal the VRF, the kernel's VRF documentation sets a high-metric **unreachable default route** in each VRF table (the high metric lets a routing protocol override it), so any miss drops with an Internet Control Message Protocol (ICMP) unreachable rather than leaking into the provider's core table. This module's labs add one to every VRF table when the routers start.

## MP-BGP VPNv4: carrying VPN routes across the core

Plain BGP-4 (RFC 4271) only carries 4-byte IPv4 unicast prefixes. **Multiprotocol BGP (MP-BGP)** (RFC 4760) extends BGP with `MP_REACH_NLRI` and `MP_UNREACH_NLRI` path attributes tagged by an **Address Family Identifier (AFI)** and **Subsequent Address Family Identifier (SAFI)**. For IPv4 L3VPNs, PEs negotiate **AFI 1 (IPv4) / SAFI 128 (MPLS-labeled VPN)** — called **VPNv4** — inside their BGP `OPEN` Multiprotocol Extensions capability (RFC 4760 §8).

Every VPNv4 route exported by a PE carries three distinct pieces of metadata alongside the customer IPv4 prefix: a **Route Distinguisher**, one or more **Route Targets**, and a **VPN service label**.

```figure
type: header
title: "VPNv4 route in MP_REACH_NLRI (RFC 4364 §4.3.4, RFC 8277 §2), as pe2 sends 192.168.2.0/24"
fields:
  - {name: "Length", bits: 8, value: 112, about: "length of everything after this byte, in bits: 24 label + 64 RD + prefix length"}
  - {name: "Label", bits: 20, value: 80, highlight: true, about: "VPN service label the egress PE uses to pick the VRF"}
  - {name: "Reserved", bits: 3, value: 0, short: Rsv, about: "reserved bits, sent as zero (the Traffic Class field in RFC 3107)"}
  - {name: "Bottom of Stack", bits: 1, value: 1, short: S, about: "1 because this is the last label"}
  - {name: "RD Type", bits: 16, value: 1, short: Type, about: "Route Distinguisher format; 1 means IPv4 address plus number"}
  - {name: "RD Value", bits: 48, value: "10.255.0.3:100", highlight: true, about: "Route Distinguisher: makes identical customer prefixes unique in BGP"}
  - {name: "IPv4 Prefix", bits: "0-32", value: "192.168.2.0/24", about: "customer prefix; only as many bits as the prefix length"}
```

```mermaid
block-beta
  columns 3
  a["VPN Label (24 bits)<br/>20-bit label + 3b TC + 1b S"] b["Route Distinguisher (64 bits)<br/>e.g. 10.255.0.3:100"] c["IPv4 Prefix (0–32 bits)<br/>e.g. 192.168.2.0/24"]
  d["BGP Extended Community: Route Target (64 bits, e.g. RT:65000:100)"]:3
```

### Route Distinguisher (RD): uniqueness only

The **Route Distinguisher (RD)** (RFC 4364 §4.2) is an **8-byte (64-bit)** number prepended to a 4-byte IPv4 prefix to form a **12-byte (96-bit) VPN-IPv4 Network Layer Reachability Information (NLRI)** prefix. Its sole job is to make identical customer prefixes look like **different** routes inside BGP.

RFC 4364 §4.2 defines three RD encodings, identified by a 2-byte Type field:

| RD Type | Format | Example | Typical use |
|---|---|---|---|
| **Type 0** | 2-byte ASN : 4-byte assigned number | `65000:100` | Simple per-VPN RD (can cause RR path hiding for dual-homed sites) |
| **Type 1** | 4-byte IPv4 address : 2-byte assigned number | `10.255.0.3:100` | **Best practice:** unique per PE per VRF (`<PE-loopback>:<vrf-id>`) |
| **Type 2** | 4-byte ASN : 2-byte assigned number | `4200000001:100` | Networks using 4-byte ASNs |

Why is **unique per PE per VRF** (`10.255.0.1:100` on `pe1`, `10.255.0.3:100` on `pe2`) better than sharing `65000:100` on both PEs? Suppose a customer site is dual-homed to `pe1` and `pe3`, and both PEs advertise `192.168.1.0/24` to a Route Reflector. With a shared RD, both advertisements have the exact same 12-byte VPNv4 prefix, so the RR runs best-path selection and reflects **only one** path — hiding the backup PE and breaking fast failover. With unique per-PE RDs, the RR treats them as two distinct prefixes and reflects both.

Remember: **an RD never controls which VRF imports a route.** It is stripped the moment a route enters a VRF's IPv4 table.

### Route Target (RT): import and export policy

The **Route Target (RT)** (RFC 4360 §4, RFC 4364 §4.3.1) is an **8-byte BGP Extended Community** (type `0x0002` for Two-Octet AS-Specific RT, `0x0102` for IPv4-Specific, or `0x0202` for Four-Octet AS-Specific per RFC 5668) attached to the VPNv4 update. It answers the question: *"which VRFs should receive this route?"*

Every VRF has two independent lists:

- **Export RT list:** every RT stamped onto routes leaving this VRF into MP-BGP VPNv4.
- **Import RT list:** a route from MP-BGP VPNv4 is copied into this VRF if **at least one** of its attached RTs matches an entry on this VRF's import list.

<details class="deeper"><summary>Going deeper: what a PE does with a VPNv4 route it receives</summary>

Follow `192.168.2.0/24` from `pe2` arriving at `pe1`:

1. **Filter.** `pe1` checks the route's RTs against the import lists of *all* its VRFs. If none match, no local customer wants the route, and RFC 4364 §4.3.2 says a PE should discard it (automatic RT filtering). Route reflectors and inter-AS border routers are the exception: they have no VRFs and must keep every VPNv4 route to pass it on. FRR doesn't filter by default: `bgp retain route-target all` is on unless you turn it off, so an FRR PE keeps routes no VRF imports.
2. **Best path.** Among all copies of `10.255.0.3:100:192.168.2.0/24` (the full VPNv4 prefix, RD included), ordinary BGP best-path selection picks one.
3. **Next hop.** The next hop, `10.255.0.3`, must be reachable *through a label-switched path*. VPN traffic can't travel as plain IP across a BGP-free core, so a next hop with an IGP route but no LDP label is unusable for VPN traffic (FRR checks this, `bgpd/bgp_nht.c`). (On the wire, MP-BGP encodes this next hop as a 12-byte VPN-IPv4 address with an all-zero RD, RFC 4364 §4.3.2.)
4. **Import.** The route is copied into every VRF whose import list matches one of its RTs. In the VRF it becomes a plain IPv4 route, `192.168.2.0/24`, with the RD gone and a forwarding instruction: push VPN label `80`, then push the transport label for `10.255.0.3`.
5. **Advertise to the CE.** The VRF's PE–CE protocol (eBGP here) sends `192.168.2.0/24` on to `ce1`.

If step 3 or 4 fails, the route sits in the VPNv4 table but never appears in the VRF, which is the first thing to compare when a customer route is "missing".

</details>

In a simple any-to-any VPN, every PE uses the same RT for both export and import (for example, `65000:100`). Because a route can carry multiple RTs and import/export lists can differ, RTs can also build hub-and-spoke and multi-tenant shared-services topologies — the focus of the next concept lesson.

### VPN service labels and allocation modes

Alongside the RD and RT, the exporting PE allocates a **20-bit MPLS VPN service label** and encodes it in the 24-bit label field of the VPNv4 NLRI (RFC 8277 §2, which obsoleted RFC 3107). That label tells the egress PE **which VRF (or CE)** an arriving packet belongs to.

Routers allocate VPN labels in one of three granularities:

| Allocation mode | How many labels | Egress PE data-plane action | Trade-off |
|---|---|---|---|
| **Per-VRF** (FRR default) | One label per VRF | Pop label, then perform an IPv4 lookup in that VRF's FIB. | Minimal LFIB state (1 entry per VRF); extra IP lookup at egress. |
| **Per-CE (per-next-hop)** | One label per CE neighbour | Pop label and forward directly to that CE's adjacency. | Avoids the egress IP lookup; moderate LFIB size. Can't serve routes that need a lookup, such as an aggregate or the PE's own connected subnet, which still get a per-VRF label. |
| **Per-prefix** | One label per customer prefix | Pop label and forward directly to the prefix's next hop. | Fastest egress lookup, but consumes one LFIB entry per customer route. |

## The two-label MPLS data plane

Put the control plane and data plane together and trace a packet from `h1` (`192.168.1.10`) behind `pe1` to `h2` (`192.168.2.10`) behind `pe2`, across BGP-free core router `p1`:

```mermaid
sequenceDiagram
  participant PE1 as pe1 (Ingress PE)
  participant P1 as p1 (BGP-free P)
  participant PE2 as pe2 (Egress PE)
  Note over PE1,PE2: Control plane (right to left)
  PE2->>P1: LDP: 10.255.0.3/32 → imp-null (3)
  P1->>PE1: LDP: 10.255.0.3/32 → Label 17
  PE2->>PE1: MP-BGP VPNv4: 192.168.2.0/24, NH 10.255.0.3, RT 65000:100, VPN Label 80
  Note over PE1,PE2: Data plane (left to right)
  PE1->>P1: MPLS [Outer 17 (S=0) | Inner 80 (S=1)] + IPv4 192.168.2.10 (106 B)
  P1->>PE2: PHP pops 17 → MPLS [Inner 80 (S=1)] + IPv4 192.168.2.10 (102 B)
  PE2->>PE2: Pops 80 → lookup in VRF cust-a → forward IPv4 to ce2
```

Notice how **Penultimate Hop Popping (PHP)** works safely in L3VPNs: `p1` pops **only the outer LDP transport label** (`17`, which had `S=0`). The inner VPN label (`80`, with `S=1`) remains untouched on the wire between `p1` and `pe2`. `pe2` receives a single-label frame, uses label `80` to select VRF `cust-a`, pops `80`, and performs one IPv4 lookup in VRF `cust-a` — never mixing Customer A's packets with any other tenant's table.

On the wire, the PE–P link carries **two** 4-byte labels (**+8 bytes** of overhead), while the P–PE link after PHP carries **one** 4-byte label (**+4 bytes**). If a core link's Maximum Transmission Unit (MTU) is strictly 1,500 bytes, a 1,500-byte IPv4 customer Transmission Control Protocol (TCP) segment grows to 1,508 bytes at `pe1` and is silently dropped — while small 84-byte pings (106 bytes with Ethernet and two labels) pass cleanly.

## Same-ASN customer sites: `as-override`, `allowas-in`, and SoO

Most multi-site enterprises assign a single private BGP ASN — such as `AS 65100` — to every branch CE router. When `ce2` advertises `192.168.2.0/24` to `pe2`, the `AS_PATH` is `65100`. `pe2` carries it across the provider's AS `65000` to `pe1`, and `pe1` advertises it over eBGP to `ce1` with `AS_PATH: 65000 65100`.

Standard eBGP loop prevention (RFC 4271 §9) inspects every incoming `AS_PATH` and **immediately rejects** any route containing the receiver's own ASN. Because `ce1` is also `AS 65100`, it silently drops `192.168.2.0/24`, and the VPN stays dark even though the MPLS control plane is completely up.

RFC 4364 §7 allows it: every site that isn't a transit network may use the same private ASN, which "will be stripped out by the PE", with Site of Origin preventing loops. The RFC doesn't say how the PE does it. Implementations offer two features for it (in FRR, `neighbor as-override` and `neighbor allowas-in`), and SoO adds the safeguard needed when a site is dual-homed:

- **`as-override` (PE-side, provider-managed):** Before advertising an eBGP update to a CE in ASN `X`, the PE replaces every occurrence of `X` in `AS_PATH` with the provider's own ASN (`65000`), rewriting `65000 65100` into `65000 65000`. The customer CE needs no special configuration.
- **`allowas-in` (CE-side, customer-managed):** The CE relaxes its own loop check to accept routes containing its own ASN up to `N` times. Providers generally prefer `as-override` because they control the PE.
- **Site of Origin (SoO) (RFC 4364 §7, RFC 4360 §5):** If a site is **dual-homed** to two PEs (`pe1` and `pe3`) and both run `as-override`, `pe1` learns `192.168.1.0/24` from `ce1`, sends it to `pe3`, and `pe3` rewrites `65100 → 65000` and advertises it right back into `ce1` — defeating AS-path loop prevention! Tagging every route learned from Site 1 with a **Route Origin (SoO)** Extended Community (sub-type `0x03`, such as `SoO:65000:1`) instructs `pe3` never to advertise a route tagged `SoO:65000:1` back to any CE interface configured with `SoO:65000:1`.

## Reference

- [RFC 4364 §3–§4](https://www.rfc-editor.org/rfc/rfc4364#section-4): VRFs, VPN-IPv4 routes, RD encoding (§4.2), Route Targets (§4.3.1), next-hop encoding (§4.3.2), NLRI (§4.3.4); §7 Site of Origin
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760): Multiprotocol Extensions for BGP-4
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277#section-2): carrying labels in BGP NLRI
- [RFC 4360](https://www.rfc-editor.org/rfc/rfc4360) and [RFC 5668](https://www.rfc-editor.org/rfc/rfc5668): extended communities, Route Target and Route Origin
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): the unreachable default route in a VRF table
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor as-override`, `neighbor allowas-in`
- [FRR BGP documentation, L3VPN VRFs](https://docs.frrouting.org/en/latest/bgp.html#l3vpn-vrfs): `bgp retain route-target all`, on by default
- [RFC 4364 §4.1, §4.3.2, §4.3.3](https://www.rfc-editor.org/rfc/rfc4364#section-4.3.2): VPN-IPv4 addresses, next hop with RD 0, automatic RT filtering and the route reflector exception
- [Linux VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF devices and tables, the l3mdev rule, the unreachable default with metric 4278198272
- [Linux net/core/fib_rules.c, net/ipv4/fib_rules.c](https://github.com/torvalds/linux/blob/v6.8/net/core/fib_rules.c): a table lookup with no match returns `-EAGAIN` and the next rule is tried
- [FRR source bgpd/bgp_nht.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_nht.c): VPN next hops must resolve over a labelled path

## Check your understanding

1. Two customers on the same PE both use `192.168.1.0/24`. Which field keeps their routes distinct inside MP-BGP VPNv4, and which field decides which remote VRFs import each route?

   <details class="deeper"><summary>Answer</summary>

   The 8-byte Route Distinguisher (RD) makes them two separate 12-byte VPNv4 prefixes inside MP-BGP. The 8-byte Route Target (RT) Extended Community controls which VRFs import each route.

   </details>

2. Why is a unique per-PE, per-VRF RD (`<PE-loopback>:<vrf-id>`) preferred over sharing one RD across all PEs in the same VPN?

   <details class="deeper"><summary>Answer</summary>

   If a customer site is dual-homed to two PEs that share the same RD, a VPNv4 Route Reflector sees identical 12-byte prefixes, runs best-path selection, and reflects only one path — hiding the backup PE. Unique per-PE RDs make the two advertisements distinct prefixes so the RR reflects both.

   </details>

3. When PHP runs on `p1` between `pe1` and `pe2` in an L3VPN, does `p1` expose the customer's plain IPv4 packet on the `p1–pe2` link?

   <details class="deeper"><summary>Answer</summary>

   No. `p1` pops only the outer LDP transport label (`S=0`), leaving the inner VPN service label (`S=1`) intact. `pe2` uses that remaining VPN label to identify the destination VRF before popping it and doing an IPv4 lookup.

   </details>

4. Both `ce1` and `ce2` run `AS 65100`, and `pe1` and `pe2` have installed each other's VPNv4 routes in VRF `cust-a`, yet `ce1` has no route to `ce2`'s Local Area Network (LAN). What happened, and how does `as-override` fix it?

   <details class="deeper"><summary>Answer</summary>

   `pe1` advertised `ce2`'s prefix to `ce1` with `AS_PATH: 65000 65100`, and `ce1` rejected it under eBGP AS-path loop prevention because it saw its own ASN (`65100`). `as-override` on the PE rewrites `65100` to the provider's ASN (`65000`), sending `65000 65000` so `ce1` accepts it.

   </details>

## Where you'll see this

- `mpls-l3vpn-bgp-free-core` (and the `mpls-l3vpn` series): building MP-BGP VPNv4, VRF isolation, RD/RT export and import, `as-override`, per-nexthop labels, PE–CE OSPF, local VRF leaking, and MPLS TC bits.
- `mpls-l3vpn-topologies-overlapping-prefixes` (and the `mpls-l3vpn-topologies` series): combining multiple VRFs, overlapping IP spaces, and asymmetric RTs on the same backbone.
- `mpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `srv6-l3vpn-mpbgp-locator`: carrying the same BGP L3VPN service over SRv6 instead of an MPLS two-label stack.
