# Link-local adjacencies and OSPFv3 redesign

## Scenario

Four routers carry pure Internet Protocol version 6 (IPv6) traffic between host `h1` in Area 1 and host `h2` in Area 0, all running FRRouting (FRR) (`ospf6d` is FRR's OSPFv3 daemon). Today `r1` (Area 1) and `r3`/`r4` (Area 0) already run Open Shortest Path First version 3 (OSPFv3), while `r2` has IPv6 addresses configured but no routing protocol yet. In this lab you bring up multi-area OSPFv3 on `r2` and see how OSPFv3 runs over link-local addresses (`fe80::`) and separates topology from prefixes.

| Node | Platform | Role | IPv6 Loopback (Router ID) | Interfaces |
|------|----------|------|---------------------------|------------|
| `r1` | FRR | Area 1 internal | `2001:db8:ffff::1/128` (`10.255.0.1`) | `eth1` `2001:db8:1::1/64` → h1, `eth2` `2001:db8:0:1::0/127` → r2 |
| `r2` | FRR | Area Border Router (ABR) (Area 1 ↔ Area 0) | `2001:db8:ffff::2/128` (`10.255.0.2`) | `eth1` `2001:db8:0:1::1/127` → r1, `eth2` `2001:db8:0:2::0/127` → r3 |
| `r3` | FRR | Area 0 router | `2001:db8:ffff::3/128` (`10.255.0.3`) | `eth1` `2001:db8:0:2::1/127` → r2, `eth2` `2001:db8:0:3::3/64` → r4 |

## Concepts for this lab

For the full background on OSPFv3's 16-byte header, flooding-scope LS Types, prefix decoupling, and Instance IDs, read `ospf-reading-ospfv3`. Everything you need for this lab is taught here.

### Link-local adjacencies and the 16-byte OSPFv3 header

When the Internet Engineering Task Force (IETF) designed OSPFv3 for IPv6 (Request for Comments (RFC) 5340), they fixed two old design tangles in Open Shortest Path First version 2 (OSPFv2): tying adjacencies to global Internet Protocol version 4 (IPv4) subnets, and mixing IP prefixes into the topology graph. They also trimmed the common OSPF header from 24 bytes down to **16 bytes** by moving authentication out to IPv6 IPsec (RFC 4552) or the Authentication Trailer (RFC 7166) and adding an 8-bit **Instance ID**.

In OSPFv3, routers talk strictly **per link** using IPv6 **link-local addresses** (`fe80::/10`) and IPv6 multicast **`ff02::5`** (AllSPFRouters) or **`ff02::6`** (AllDRouters), riding inside IPv6 `Next Header = 89` with Hop Limit `1`. Think of a link-local address like an office intercom that only works inside one room: even if a transit link has **zero** global IPv6 addresses configured, both routers still form a `Full` adjacency over `fe80::` and forward global IPv6 traffic across it seamlessly. Neighbors are still identified by a 32-bit **Router ID** (written in dotted-quad form like `10.255.0.2`), which you must configure explicitly on IPv6-only routers.

```figure
type: header
title: OSPFv3 common header (RFC 5340 Appendix A.3.1)
fields:
  - {name: Version, bits: 8, value: 3, about: "OSPF version; 2 is OSPFv2"}
  - {name: Type, bits: 8, about: "Packet type: 1 Hello, 2 Database Description, 3 Link State Request, 4 Link State Update, 5 Link State Acknowledgment"}
  - {name: Packet Length, short: Length, bits: 16, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, about: "Internet checksum over the packet and an IPv6 pseudo-header"}
  - {name: Instance ID, bits: 8, highlight: true, about: "Separates independent OSPF topologies sharing one link"}
  - {name: Reserved, short: Rsv, bits: 8, value: 0, about: "Unused, always zero"}
```

### OSPFv3 LSAs, flooding scopes, and next-hop resolution (RFC 5340 §2.2)

OSPFv3 expands LS Type to 16 bits (`[U][S2][S1][Function Code]`, RFC 5340 Appendix A.4.2.1). The `U`-bit tells routers how to handle an unknown LSA type (`1` = flood as if understood, `0` = link-local only), while `S2 S1` encodes flooding scope in the top hex digit (`00` = `0x00xx` link-local, `01` = `0x20xx` area, `10` = `0x40xx` Autonomous System (AS)-wide). That lets OSPFv3 split Link-State Advertisements (LSAs) cleanly by job:

- **Link-LSA (`0x0008`, link-local scope):** *"What is my `fe80::` next-hop address (and local prefixes) on this wire?"* Never leaves the single link.
- **Router-LSA (`0x2001`, area scope):** *"Which routers am I connected to?"* Lists only neighbor Router IDs and 32-bit Interface IDs, with **zero IPv6 prefixes**.
- **Network-LSA (`0x2002`, area scope):** *"Which routers sit on this broadcast segment?"* Originated by the Designated Router (DR); lists only attached Router IDs, with **zero IPv6 prefixes**.
- **Intra-Area-Prefix-LSA (`0x2009`, area scope):** *"Which IPv6 prefixes live on that router or broadcast link?"* Carries intra-area IPv6 prefixes separately from the topology graph.
- **Inter-Area-Prefix-LSA (`0x2003`, area scope):** *"Which IPv6 prefixes live in another area?"* The IPv6 equivalent of OSPFv2's Type 3 Summary-LSA.

To build an IPv6 route, a router combines three layers in sequence: first it runs Dijkstra Shortest Path First (SPF) over `Router-LSA` (`0x2001`) and `Network-LSA` (`0x2002`) using Interface IDs; next it looks up the winning neighbor's `Link-LSA` (`0x0008`) on that outgoing interface to get its `fe80::` next-hop address; finally it attaches the destination prefixes from `Intra-Area-Prefix-LSA` (`0x2009`) and `Inter-Area-Prefix-LSA` (`0x2003`). For example, even if a router deletes `2001:db8:0:2::/127` from its transit link, `r3` still resolves `2001:db8:1::/64` directly to `r2`'s `fe80::` link-local address and forwards packets without interruption.

```mermaid
flowchart LR
  T["Router/Network LSAs<br/>(0x2001 / 0x2002)<br/>Topology only"] --> SPF["Dijkstra SPF"]
  L["Link-LSA (0x0008)<br/>fe80:: next hop"] --> FIB["IPv6 FIB<br/>(prefix via fe80::)"]
  P["Prefix LSAs<br/>(0x2009 / 0x2003)<br/>IPv6 prefixes"] --> FIB
  SPF --> FIB
```

### Reading `show ipv6 ospf6 database` and `show ipv6 route ospf6` on FRR

In `show ipv6 ospf6 database`, FRR groups LSAs by flooding scope (`Area Scoped`, `I/F Scoped` per interface, and `AS Scoped`) and abbreviates types as `Rtr` (`0x2001`), `Net` (`0x2002`), `IAP` (`0x2003`), `Lnk` (`0x0008`), and `INP` (`0x2009`), showing `LSId`, `AdvRouter`, `Age`, `SeqNum`, and a `Payload` column with the most useful body field: the neighbor `Router ID/Interface ID` for `Rtr`, the prefix for `IAP` and `INP`, and the `fe80::` address (then any global prefix) for `Lnk`.

In `show ipv6 route ospf6`, every learned prefix is marked `O>*` (zebra does not split intra-area from inter-area; `show ipv6 ospf6 route` does, with `N IA` for intra-area and `N IE` for inter-area, which is easy to misread) and points to a `fe80::` link-local next hop learned from the neighbor's `Lnk` LSA rather than a global `/127` address. Lines marked just `O` (no `>*`) are OSPFv3's copy of a directly connected prefix, which loses to the connected route.

## Before you start

- `ospf-multi-area-virtual-links-frr`: multi-area Open Shortest Path First (OSPF) databases, ABRs, and link-state routing.

## Link-local adjacencies and OSPFv3 redesign

<details class="deeper"><summary>Going deeper: 16-bit LS Type bits, authentication, and what FRR puts in a Link-LSA</summary>

OSPFv3 packs handling and scope into the top 3 bits of its 16-bit **LS Type** (`[U][S2][S1][Function Code]`, RFC 5340 Appendix A.4.2.1): `U=1` floods unknown LSAs anyway; `S2 S1` sets scope (`00` = link-local `0x0008`, `01` = area `0x2001`/`0x2002`/`0x2003`/`0x2009`, `10` = AS-wide `0x4005`). Authentication moved out of the common header to IPv6 IPsec (RFC 4552) or the Authentication Trailer (RFC 7166), freeing room for the 8-bit **Instance ID** (lab 3).

**What FRR puts in a Link-LSA:** RFC 5340 §4.4.3.8 requires the link-local address and lets the router list the link's prefixes too. FRR does both: its `Link-LSA` (`0x0008`) carries the `fe80::` address *and* the interface's global prefix (`2001:db8:0:2::/127`). See it with `show ipv6 ospf6 database link detail`. Neighbors use only the link-local address as the next hop.

</details>

```show
title: "OSPFv3 link-local Hello, Link-LSA, and Inter-Area-Prefix exchange on r2–r3"
text: "Simulate shows fe80:: Hellos to ff02::5, link-local Link-LSAs (0x0008), and Area 0 Inter-Area-Prefix LSAs. Live mode captures real OSPFv3 packets on r2:eth2 after Task 1."
live: {link: "r2:eth2", filter: "proto 89", match: "Hello|LS Update", label: "OSPFv3", color: "#1c7ed6"}
simulate:
  - {from: r2, to: r3, label: "Hello fe80:: → ff02::5 (IID 0)", at: 0, color: "#1c7ed6"}
  - {from: r3, to: r2, label: "Hello fe80:: → ff02::5 (2-Way)", at: 0.7, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "Link-LSA (0x0008, fe80::)", at: 1.6, color: "#2b8a3e"}
  - {from: r3, to: r2, label: "Link-LSA (0x0008, fe80::)", at: 1.9, color: "#2b8a3e"}
  - {from: r2, to: r3, label: "Inter-Area-Prefix (2001:db8:1::/64)", at: 2.9, color: "#e8590c"}
```

**Predict.** `r2–r3` has global IPv6 addresses `2001:db8:0:2::0/127` and `::1/127`. After `r2` joins Area 0, what next-hop IPv6 address will `r3` install in its routing table for `2001:db8:1::/64` — `2001:db8:0:2::0`, or a `fe80::` link-local address?

**Task 1.** On `r2`, start OSPFv3 (`router ospf6` with `ospf6 router-id 10.255.0.2`, since an IPv6-only router has no IPv4 address to borrow one from) as an ABR connecting Area `0.0.0.1` (`eth1`, point-to-point, cost `10`) and Area `0.0.0.0` (`eth2`, point-to-point, cost `10`, plus passive `lo`):

```on:r2
configure terminal
router ospf6
 ospf6 router-id 10.255.0.2
 log-adjacency-changes
exit
interface lo
 ipv6 ospf6 area 0.0.0.0
 ipv6 ospf6 passive
exit
interface eth1
 ipv6 ospf6 area 0.0.0.1
 ipv6 ospf6 network point-to-point
 ipv6 ospf6 cost 10
exit
interface eth2
 ipv6 ospf6 area 0.0.0.0
 ipv6 ospf6 network point-to-point
 ipv6 ospf6 cost 10
exit
end
```

Inspect the adjacencies, Link-State Database (LSDB), and IPv6 routing table on `r2` and `r3`:

```on:r2
show ipv6 ospf6 neighbor
show ipv6 route ospf6
```

```on:r3
show ipv6 ospf6 neighbor
show ipv6 ospf6 database
show ipv6 route ospf6
```

```vendors
junos:
  cmd: show ospf3 neighbor
  doc: https://www.juniper.net/documentation/us/en/software/junos/ospf/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: /configure router "Base" ospf3 0 area 0.0.0.0 interface "to-r3" interface-type point-to-point
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Open **Capture** on `r2:eth2` with the **OSPF** preset (`proto 89`). Every OSPFv3 packet rides inside IPv6 (`Next Header: 89`) from a `fe80::` source to `ff02::5`:

```text
17:59:36.882962 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, Hello, length 36
17:59:44.983220 IP6 fe80::a8c1:abff:fe5c:bc15 > ff02::5: OSPFv3, Hello, length 40
17:59:44.983307 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, Database Description, length 28
17:59:44.983411 IP6 fe80::a8c1:abff:fe5c:bc15 > ff02::5: OSPFv3, Database Description, length 128
17:59:44.983521 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, LS-Request, length 76
17:59:44.983528 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, Database Description, length 88
17:59:44.983556 IP6 fe80::a8c1:abff:fe5c:bc15 > ff02::5: OSPFv3, LS-Update, length 308
       R - RIPng, O - OSPFv3, I - IS-IS, B - BGP, N - NHRP,
       R - RIPng, O - OSPFv3, I - IS-IS, B - BGP, N - NHRP,
```

### What happened

`r2` brought up link-local adjacencies with `r1` (Area 1) and `r3` (Area 0) without checking global IPv6 subnets. On `r2–r3`, each router sent a link-local `Link-LSA` (`Lnk`) carrying its `fe80::` address; `r3` used `r2`'s `Link-LSA` to install `2001:db8:1::/64` pointing to `fe80::...` via `eth1`, not `2001:db8:0:2::0`. Because `r2` touches both Area 1 and Area 0, it translated Area 1's prefixes into `Inter-Area-Prefix-LSAs` (`IAP`) flooded into Area 0.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-ospfv3-link-local-frr
```

## Security lens

- Because OSPFv3 removed the legacy header authentication field and relies on link-local addresses (`fe80::`), any IPv6-capable host on a non-passive link can form an OSPFv3 adjacency without even needing a global IPv6 address.
- Notice it: `show ipv6 ospf6 neighbor` shows every active OSPFv3 peer, and `show ipv6 ospf6 neighbor detail` its `fe80::` source.
- Stop it: mark all host-facing interfaces `passive` and enable RFC 7166 Authentication Trailer or RFC 4552 IPsec authentication on router-to-router links.

## Further consideration

1. Because `r3`'s Forwarding Information Base (FIB) uses `fe80::` next hops, could you delete `2001:db8:0:2::/127` from `r2–r3` and still forward traffic? What operational tools (`traceroute -6` source addresses, interface monitoring) behave differently on link-local-only transit links?
2. RFC 5340 dropped header authentication in favor of IPv6 IPsec (RFC 4552), yet manual IPsec Security Associations over multicast `ff02::5` proved hard to operate, leading to RFC 7166 (Authentication Trailer). Compare the deployment trade-offs of both approaches.

## Reference

- [RFC 5340 §2 & §4](https://www.rfc-editor.org/rfc/rfc5340#section-2): OSPF for IPv6 — link-local operation, flooding scopes (§2.2), and Link-LSAs (§4.4.3.8)
- [RFC 5340 Appendix A.4.2.1](https://www.rfc-editor.org/rfc/rfc5340#appendix-A.4.2.1): 16-bit LS Type encoding (`U`, `S2`, `S1`, Function Code)
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `show ipv6 ospf6 neighbor` and `show ipv6 ospf6 database`
