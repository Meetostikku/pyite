# OSPFv3: OSPF redesigned for IPv6

When the Internet Engineering Task Force (IETF) brought Open Shortest Path First (OSPF) to Internet Protocol version 6 (IPv6) in **Request for Comments (RFC) 5340**, they did not just widen the address fields from 32 bits to 128 bits. They fixed two old design tangles from Open Shortest Path First version 2 (OSPFv2): tying adjacencies to global subnets, and burying IP prefixes inside the topology graph. This lesson explains what changed in **OSPFv3**, how its Link-State Advertisements (LSAs) work, and why it scales more cleanly.

## Running per link over link-local addresses

In OSPFv2, two routers on an Ethernet link cannot peer unless their global IPv4 subnets and masks match. In IPv6, every interface can hold multiple global addresses at once — and every IPv6 interface automatically has a **link-local address** in `fe80::/10` that is unique on that single wire.

OSPFv3 takes advantage of that by running **strictly per link** (RFC 5340 §2.1, §2.8):

- Every OSPFv3 packet rides inside IPv6 (`Next Header = 89`, Hop Limit `1`) sourced from the interface's **`fe80::` link-local address**.
- Link-local multicast addresses replace IPv4's `.5` and `.6`: **`ff02::5`** (AllSPFRouters) and **`ff02::6`** (AllDRouters).
- Two routers can form a `Full` adjacency and forward global IPv6 traffic even if the transit link between them has **zero global IPv6 addresses** (unnumbered transit).
- Because IPv6 has no 32-bit IP addresses to borrow, every OSPFv3 router still uses a **32-bit Router ID** (written in dotted-quad form such as `10.255.0.2`), which you must configure explicitly on an IPv6-only router.

Think of a link-local address like an office intercom that works only inside one room: the two routers use the intercom to talk to each other and point next hops across the wire, regardless of what global prefixes change later.

## The streamlined 16-byte header and Instance ID

OSPFv3 shrinks the common packet header from 24 bytes down to **16 bytes** (RFC 5340 Appendix A.3.1). Authentication was removed from the OSPF header itself — delegated to IPv6 IPsec (RFC 4552) or the later **OSPFv3 Authentication Trailer** (RFC 7166) — freeing space for a new 8-bit **Instance ID** field.

```figure
type: header
title: OSPFv3 common header (RFC 5340 Appendix A.3.1), from a Hello sent by r2
fields:
  - {name: Version, bits: 8, value: 3, about: "OSPF version; 2 is OSPFv2"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 Hello, 2 Database Description, 3 Link State Request, 4 Link State Update, 5 Link State Acknowledgment"}
  - {name: Packet Length, short: Length, bits: 16, value: 40, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, value: "10.255.0.2", about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, value: "0x8c12", about: "Internet checksum over the packet and an IPv6 pseudo-header"}
  - {name: Instance ID, bits: 8, value: 0, highlight: true, about: "Separates independent OSPF topologies sharing one link"}
  - {name: Reserved, short: Rsv, bits: 8, value: 0, about: "Unused, always zero"}
```

| Field | Size | Worked example | What changed from OSPFv2 |
|---|---|---|---|
| Version | 8 bits | `3` | Protocol version 3 |
| Type | 8 bits | `1` (Hello) | Same 5 packet types (`1`–`5`) |
| Packet Length | 16 bits | `40` | Total OSPF packet bytes |
| Router ID | 32 bits | `10.255.0.2` | Still 32-bit dotted-quad |
| Area ID | 32 bits | `0.0.0.0` | Same 32-bit area identifier |
| Checksum | 16 bits | `0x8c12` | Computed using an IPv6 pseudo-header (like User Datagram Protocol (UDP) and Transmission Control Protocol (TCP)) |
| **Instance ID** | 8 bits | `0` | New! Multiplexes separate OSPF topologies on one physical link |
| Zero | 8 bits | `0` | Reserved |

An **Instance ID** (`0`–`255`, RFC 5340 §2.4) works like a Virtual LAN (VLAN) tag on a Local Area Network (LAN) for OSPF control packets: a router silently drops any OSPFv3 packet whose Instance ID does not match its interface. **RFC 5838 §2.1** assigns Instance ID ranges so one OSPFv3 protocol can carry multiple address families on the same wire:

- **`0`–`31`:** IPv6 unicast (default `0`).
- **`32`–`63`:** IPv6 multicast.
- **`64`–`95`:** IPv4 unicast (default `64` on platforms supporting OSPFv3 address families).
- **`96`–`127`:** IPv4 multicast.

## 16-bit LS Types and flooding scope

In OSPFv2, a router had to recognize an LSA's 8-bit type just to know how far to flood it. OSPFv3 expands **LS Type** to **16 bits** (`[U][S2][S1][13-bit Function Code]`, RFC 5340 Appendix A.4.2.1), encoding flooding rules directly in the top three bits:

- **`U`-bit (Unknown handling):** `0` = treat an unknown LSA as link-local only; `1` = store and flood it anyway according to `S2/S1`.
- **`S2 S1` (Flooding Scope):**
  - `00` (`0x00xx`) — **Link-local scope:** never leaves the single link.
  - `01` (`0x20xx`) — **Area scope:** floods throughout one area.
  - `10` (`0x40xx`) — **Autonomous System (AS) scope:** floods across all normal areas.

Here are the core OSPFv3 LSAs and how they map to OSPFv2:

| OSPFv3 LS Type | Hex | Scope | Plain-English job | OSPFv2 equivalent |
|---|---|---|---|---|
| **Link-LSA** | `0x0008` | Link-local | Advertises this router's `fe80::` next-hop address and link prefixes to neighbors on the wire | *(New in OSPFv3)* |
| **Router-LSA** | `0x2001` | Area | Describes **only** router-to-router links (neighbor Router ID + interface IDs) — **zero IPv6 prefixes** | Type 1 Router-LSA (links only) |
| **Network-LSA** | `0x2002` | Area | Originated by Designated Router (DR); lists attached Router IDs — **zero IPv6 prefixes** | Type 2 Network-LSA (routers only) |
| **Inter-Area-Prefix-LSA** | `0x2003` | Area | Originated by Area Border Router (ABR) for IPv6 prefixes in other areas | Type 3 Summary-LSA |
| **Inter-Area-Router-LSA** | `0x2004` | Area | Originated by ABR to locate an Autonomous System Boundary Router (ASBR) | Type 4 ASBR-Summary |
| **AS-External-LSA** | `0x4005` | AS-wide | Originated by ASBR for external IPv6 prefixes | Type 5 AS-External |
| **Intra-Area-Prefix-LSA** | `0x2009` | Area | Carries all intra-area IPv6 prefixes, attached to a Router-LSA or a DR's Network-LSA | *(Split out from Types 1 & 2)* |

## Decoupling topology from prefixes: Partial Route Calculation

Why did RFC 5340 pull IPv6 prefixes out of `Router-LSA` (`0x2001`) and `Network-LSA` (`0x2002`) into a separate **`Intra-Area-Prefix-LSA` (`0x2009`)**?

Think of a road map versus a phone book. In OSPFv2, every stub subnet sits inside the Type 1 Router-LSA — so when one customer loopback or access subnet flaps, the router rebuilds its Router-LSA, floods it across the area, and forces every router to re-run a **full Dijkstra Shortest Path First (SPF)** tree calculation even though not a single router-to-router cable moved.

In OSPFv3, the **road map** (`Router-LSA` + `Network-LSA`) is completely separate from the **phone book** (`Intra-Area-Prefix-LSA`). When a stub IPv6 prefix is added or withdrawn:

1. Only the `Intra-Area-Prefix-LSA` (`0x2009`) increments its sequence number and floods.
2. The `Router-LSA` (`0x2001`) stays **completely untouched** (same sequence number, same checksum, age keeps ticking).
3. Receiving routers already know the shortest-path tree to every router, so they run a lightweight **Partial Route Calculation (PRC)** — updating only the affected IPv6 prefix leaves without rebuilding the SPF tree!

```mermaid
flowchart LR
  C["Stub IPv6 prefix added<br/>(2001:db8:100::/64)"] --> INP["Intra-Area-Prefix-LSA (0x2009)<br/>Seq +1 -> lightweight PRC"]
  C -. "unchanged!" .-> RTR["Router-LSA (0x2001)<br/>Same Seq -> no full SPF"]
```

On a broadcast LAN, the DR similarly splits its job in two: it originates a prefix-free **Network-LSA (`0x2002`)** listing the attached routers, and a matching **Intra-Area-Prefix-LSA (`0x2009`)** (built by combining the prefixes reported in each attached router's Link-LSA) carrying the LAN's `/64` prefix.

## What goes wrong and how you see it

- **Instance ID mismatch:** One end of a link runs `Instance ID 0` while the other runs `Instance ID 10`. Both routers silently drop each other's Hellos before `Init`, leaving an empty neighbor table even though both use the same Area ID and timers. Packet captures show the disagreeing `Instance ID` in the 16-byte header.
- **Missing explicit Router ID on IPv6-only routers:** Without any IPv4 addresses on the box, OSPFv3 refuses to start until a 32-bit `router-id` is configured manually.
- **Expecting global next hops in the routing table:** Seeing `via fe80::...` instead of `2001:db8:0:2::0` in an IPv6 routing table is normal and expected in OSPFv3 — next hops come from the neighbor's `Link-LSA` (`0x0008`).
- **Missing authentication on link-local peers:** Because OSPFv3 dropped header authentication and runs over automatic `fe80::` addresses, any host on a non-passive Ethernet port can form an adjacency unless host ports are marked passive and RFC 7166 Authentication Trailer or RFC 4552 IPsec is enabled.

## Check your understanding

1. Two OSPFv3 routers share a point-to-point link with global addresses `2001:db8:0:2::0/127` and `::1/127`. Which address appears as the next hop in `r3`'s IPv6 routing table for routes learned from `r2`, and which LSA delivered it?

   <details class="deeper"><summary>Answer</summary>

   `r2`'s `fe80::` link-local address, delivered by `r2`'s link-local **Link-LSA (`0x0008`)**.

   </details>

2. You add a new passive loopback `2001:db8:100::1/64` on an OSPFv3 router. Which LSA increments its sequence number, and which LSA stays untouched?

   <details class="deeper"><summary>Answer</summary>

   Only the **Intra-Area-Prefix-LSA (`0x2009`)** increments its sequence number. The **Router-LSA (`0x2001`)** carries no IPv6 prefixes and stays completely untouched, letting neighbors run Partial Route Calculation (PRC) instead of full SPF.

   </details>

3. What does the hex prefix `0x00`, `0x20`, or `0x40` in an OSPFv3 LS Type (`0x0008`, `0x2001`, `0x4005`) tell a router?

   <details class="deeper"><summary>Answer</summary>

   It encodes the flooding scope in bits `S2 S1`: `0x00xx` is link-local scope (never leaves the wire), `0x20xx` is area scope, and `0x40xx` is AS-wide scope.

   </details>

4. Why does `r3` (`Instance ID 0`) fail to peer with `r4` (`Instance ID 10`) on the same broadcast segment, even though Area ID and timers match?

   <details class="deeper"><summary>Answer</summary>

   OSPFv3 checks the 8-bit `Instance ID` in every packet header before processing Hellos and silently drops packets whose Instance ID does not match the interface.

   </details>

## Where you'll see this

- `ospf-ospfv3-link-local`: bringing up multi-area OSPFv3 across SR Linux and FRR, capturing `fe80:: → ff02::5` Hellos, and inspecting Link-LSAs and `fe80::` next hops.
- `ospf-ospfv3-prefix-decoupling`: adding a stub IPv6 prefix and proving that `Router-LSA` (`0x2001`) stays unchanged while `Intra-Area-Prefix-LSA` (`0x2009`) increments.
- `ospf-ospfv3-instance-id`: diagnosing an Instance ID mismatch and seeing how the DR splits a broadcast segment across `Network-LSA` (`0x2002`) and `Intra-Area-Prefix-LSA` (`0x2009`).
