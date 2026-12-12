# Link-local adjacencies and OSPFv3 redesign

## Scenario

Four routers carry pure Internet Protocol version 6 (IPv6) traffic between host `h1` in Area 1 and host `h2` in Area 0: `r1` and `r2` run Nokia SR Linux, while `r3` and `r4` run FRRouting (FRR). Today `r1` (Area 1) and `r3`/`r4` (Area 0) already run Open Shortest Path First version 3 (OSPFv3), while `r2` has IPv6 addresses configured but no routing protocol yet. In this lab you bring up multi-area OSPFv3 on `r2` and see how OSPFv3 runs over link-local addresses (`fe80::`) and separates topology from prefixes.

| Node | Platform | Role | IPv6 Loopback (Router ID) | Interfaces |
|------|----------|------|---------------------------|------------|
| `r1` | SR Linux | Area 1 internal | `2001:db8:ffff::1/128` (`10.255.0.1`) | `e1-1` `2001:db8:1::1/64` → h1, `e1-2` `2001:db8:0:1::0/127` → r2 |
| `r2` | SR Linux | Area Border Router (ABR) (Area 1 ↔ Area 0) | `2001:db8:ffff::2/128` (`10.255.0.2`) | `e1-1` `2001:db8:0:1::1/127` → r1, `e1-2` `2001:db8:0:2::0/127` → r3 |
| `r3` | FRR | Area 0 router | `2001:db8:ffff::3/128` (`10.255.0.3`) | `eth1` `2001:db8:0:2::1/127` → r2, `eth2` `2001:db8:0:3::3/64` → r4 |

## Concepts for this lab

For the full background on OSPFv3's 16-byte header, flooding-scope LS Types, prefix decoupling, and Instance IDs, read `ospf-reading-ospfv3`. Everything you need for this lab is taught here.

### Link-local adjacencies and the 16-byte OSPFv3 header

When the Internet Engineering Task Force (IETF) designed OSPFv3 for IPv6 (Request for Comments (RFC) 5340), they fixed two old design tangles in Open Shortest Path First version 2 (OSPFv2): tying adjacencies to global Internet Protocol version 4 (IPv4) subnets, and mixing IP prefixes into the topology graph. They also trimmed the common OSPF header from 24 bytes down to **16 bytes** by moving authentication out to IPv6 IPsec (RFC 4552) or the Authentication Trailer (RFC 7166) and adding an 8-bit **Instance ID**.

In OSPFv3, routers talk strictly **per link** using IPv6 **link-local addresses** (`fe80::/10`) and IPv6 multicast **`ff02::5`** (AllSPFRouters) or **`ff02::6`** (AllDRouters), riding inside IPv6 `Next Header = 89` with Hop Limit `1`. Think of a link-local address like an office intercom that only works inside one room: even if a transit link has **zero** global IPv6 addresses configured, both routers still form a `Full` adjacency over `fe80::` and forward global IPv6 traffic across it seamlessly. Neighbors are still identified by a 32-bit **Router ID** (written in dotted-quad form like `10.255.0.2`), which you must configure explicitly on IPv6-only routers.

```figure
type: header
title: OSPFv3 common header
note: "Layout from RFC 5340 Appendix A.3.1."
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

### OSPFv3 LSAs, flooding scopes, and next-hop resolution (RFC 5340 §2.3, §4.8.2)

OSPFv3 expands LS Type to 16 bits (`[U][S2][S1][Function Code]`, RFC 5340 Appendix A.4.2.1). The `U`-bit tells routers how to handle an unknown LSA type (`1` = flood as if understood, `0` = link-local only), while `S2 S1` encodes flooding scope in the top hex digit (`00` = `0x00xx` link-local, `01` = `0x20xx` area, `10` = `0x40xx` Autonomous System (AS)-wide). That lets OSPFv3 split Link-State Advertisements (LSAs) cleanly by job:

- **Link-LSA (`0x0008`, link-local scope):** *"What is my `fe80::` next-hop address (and local prefixes) on this wire?"* Never leaves the single link.
- **Router-LSA (`0x2001`, area scope):** *"Which routers am I connected to?"* Lists only neighbor Router IDs and 32-bit Interface IDs, with **zero IPv6 prefixes**.
- **Network-LSA (`0x2002`, area scope):** *"Which routers sit on this broadcast segment?"* Originated by the Designated Router (DR); lists only attached Router IDs, with **zero IPv6 prefixes**.
- **Intra-Area-Prefix-LSA (`0x2009`, area scope):** *"Which IPv6 prefixes live on that router or broadcast link?"* Carries intra-area IPv6 prefixes separately from the topology graph.
- **Inter-Area-Prefix-LSA (`0x2003`, area scope):** *"Which IPv6 prefixes live in another area?"* The IPv6 equivalent of OSPFv2's Type 3 Summary-LSA.

Step through how far each kind of LSA travels in this lab once `r2` runs OSPFv3:

```show
title: Link, area and inter-area LSAs on this lab's chain
text: r2 is the ABR between Area 1 (r1) and Area 0 (r3, r4). Watch where each LSA stops.
simplifies: One LSA of each kind; acknowledgments and r1's and r4's own LSAs are left out.
simulate:
  - caption: "r2's Link-LSA (0x0008) for its e1-2 interface carries its fe80:: address. Its scope is the link, so it reaches r3 and stops there."
    send: [{from: r2, to: r3, label: "0x0008 Link-LSA", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Link-LSA (0x0008), Scope: link-local, Link-local addr: "r2's fe80:: address"}, tag: [LSA, Scope], color: "#1c7ed6"}]
    ports: {r3:eth1: {text: link-local only, tone: muted}}
  - caption: r2's Area 0 Router-LSA (0x2001) lists only its neighbors and Interface IDs, no prefixes. It floods through Area 0, so r3 passes it on to r4, but it never enters Area 1.
    send: [{path: [r2, r3, r4], label: "0x2001 Router-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Router-LSA (0x2001), Adv Router: 10.255.0.2, Area: 0.0.0.0, Links: neighbors + Interface IDs, Prefixes: none}, tag: [LSA, Prefixes], color: "#1c7ed6"}]
    ports: {r3:eth1: null, r2:e1-1: {text: area 0 only, tone: muted}}
  - caption: Area 1's prefixes, such as h1's 2001:db8:1::/64, enter Area 0 as Inter-Area-Prefix-LSAs (0x2003) that r2 originates as ABR.
    send: [{path: [r2, r3, r4], label: "0x2003 · 2001:db8:1::/64", pdu: {proto: OSPFv3 LS Update, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Area: 0.0.0.0, Prefix: "2001:db8:1::/64"}, tag: [LSA, Prefix], color: "#2b8a3e"}]
    ports: {r2:e1-1: null}
```

To build an IPv6 route, a router combines three layers in sequence: first it runs Dijkstra Shortest Path First (SPF) over `Router-LSA` (`0x2001`) and `Network-LSA` (`0x2002`) using Interface IDs; next it looks up the winning neighbor's `Link-LSA` (`0x0008`) on that outgoing interface to get its `fe80::` next-hop address; finally it attaches the destination prefixes from `Intra-Area-Prefix-LSA` (`0x2009`) and `Inter-Area-Prefix-LSA` (`0x2003`). For example, even if a router deletes `2001:db8:0:2::/127` from its transit link, `r3` still resolves `2001:db8:1::/64` directly to `r2`'s `fe80::` link-local address and forwards packets without interruption.

```mermaid
flowchart LR
  T["Router/Network LSAs<br/>(0x2001 / 0x2002)<br/>Topology only"] --> SPF["Dijkstra SPF"]
  L["Link-LSA (0x0008)<br/>fe80:: next hop"] --> FIB["IPv6 FIB<br/>(prefix via fe80::)"]
  P["Prefix LSAs<br/>(0x2009 / 0x2003)<br/>IPv6 prefixes"] --> FIB
  SPF --> FIB
```

<details class="deeper"><summary>Going deeper: the Link-LSA, the next-hop calculation, and life with link-local next hops (RFC 5340 §4.4.3.8, §4.8.2)</summary>

A router originates one Link-LSA per link that has at least one other router on it (never on virtual links). Its Link State ID is the router's Interface ID on that link, and its body holds four things:

| Field | Size | Example on `r2`–`r3` |
|-------|------|----------------------|
| Router Priority, Options | 1 + 3 bytes | the interface's priority and the router's option bits |
| Link-local Interface Address | 16 bytes | `r2`'s `fe80::` address |
| Number of prefixes | 4 bytes | `1` from SR Linux's `r2`, `2` from FRR (see below) |
| Prefixes | 4 bytes + address words each | `2001:db8:0:2::/127` takes 4 + 16 bytes, a `/64` 4 + 8 |

So a Link-LSA is 44 bytes with no prefixes (20-byte header plus 24). Each prefix adds 4 bytes plus the address rounded up to whole 32-bit words (RFC 5340 A.4.1): 16 bytes for a `/127` or `/128`, 8 for a `/64`. FRR 10.4 lists two prefixes on `r2`–`r3`: the `/127` and its own interface address as a `/128` with the local-address bit (`LA` in FRR's output), which RFC 5340 A.4.1.1 defines as "this prefix is an interface address of the advertising router". `show ipv6 ospf6 database link detail` on `r3` shows `Number of Prefix: 2` and `Length: 84` (20 + 24 + 2 × 20) for an FRR router's Link-LSA on that link, and `Length: 56` for `r3`'s on its `/64` toward `r4`. SR Linux's `r2` lists one, the `/127` without the `/128`: on `r3`, its Link-LSA shows `Number of Prefix: 1` and `Length: 64` (20 + 24 + 20). On a Local Area Network (LAN) the prefixes matter: the Designated Router (DR) copies them out of every Link-LSA into the LAN's Intra-Area-Prefix-LSA. On a point-to-point link they are informational.

The next-hop rule itself (§4.8.2): when SPF reaches a router that shares a link with you, the next hop is the link-local address in that router's Link-LSA for the link. The RFC also allows the source address of the neighbor's Hellos on links where Hellos are exchanged, which is the same address here. On point-to-point links an operator may switch the Link-LSA off (LinkLSASuppression, §3.5), and the Hello source is then the only way.

A link-local next hop only means something together with its egress interface, because every link reuses `fe80::/10`. That is why IPv6 routes read `via fe80::... , eth1` and why a static route with a link-local next hop needs the interface named.

Operationally, three things change. Traceroute shows whichever global address the router picks as the source of its Internet Control Message Protocol version 6 (ICMPv6) errors, often a loopback, not an address on the link. Monitoring by interface address needs another key, such as the interface name. And a replaced line card or a new Media Access Control (MAC) address can change an `fe80::` address derived from the MAC, which is harmless to OSPF but surprises anyone who wrote it down.

</details>

### Reading `show ipv6 ospf6 database` and `show ipv6 route ospf6` on FRR

In `show ipv6 ospf6 database`, FRR groups LSAs by flooding scope (`Area Scoped` vs `I/F Scoped`) and abbreviates types as `Rtr` (`0x2001`), `Net` (`0x2002`), `IAP` (`0x2003`), `Lnk` (`0x0008`), and `INP` (`0x2009`), showing `LSId`, `AdvRouter`, `Age`, and `SeqNum`. In `show ipv6 route ospf6`, every learned prefix (`O>*` intra-area or `O IA>*` inter-area) points to a `fe80::` link-local next hop learned from the neighbor's `Lnk` LSA rather than a global `/127` address. On SR Linux, `show network-instance default route-table ipv6-unicast summary` shows the same `fe80::` next hop alongside protocol `ospfv3`.

## Before you start

- `ospf-multi-area-virtual-links`: multi-area Open Shortest Path First (OSPF) databases, ABRs, and link-state routing across SR Linux and FRR.

## Link-local adjacencies and OSPFv3 redesign

<details class="deeper"><summary>Going deeper: 16-bit LS Type bits, authentication, and SR Linux vs FRR differences</summary>

OSPFv3 packs handling and scope into the top 3 bits of its 16-bit **LS Type** (`[U][S2][S1][Function Code]`, RFC 5340 Appendix A.4.2.1): `U=1` floods unknown LSAs anyway; `S2 S1` sets scope (`00` = link-local `0x0008`, `01` = area `0x2001`/`0x2002`/`0x2003`/`0x2009`, `10` = AS-wide `0x4005`). Authentication moved out of the common header to IPv6 IPsec (RFC 4552) or the Authentication Trailer (RFC 7166), freeing room for the 8-bit **Instance ID** (lab 3).

**SR Linux vs FRR notes:**
- **Point-to-point Link-LSA contents:** SR Linux's `Link-LSA` (`0x0008`) carries its `fe80::` link-local address and the link's prefix (`2001:db8:0:2::/127`); FRR's carries its `fe80::` address, the `/127` and also its global interface address as a `/128` with the `LA` bit (`2001:db8:0:2::1/128`). Both interoperate per RFC 5340 §4.4.3.8.
- **Router-LSA origination with zero neighbors:** On SR Linux 25.10, `r1` does not originate an `ospfv3-router-lsa` until its first transit adjacency comes up.

</details>

**Predict.** `r2–r3` has global IPv6 addresses `2001:db8:0:2::0/127` and `::1/127`. After `r2` joins Area 0, what next-hop IPv6 address will `r3` install in its routing table for `2001:db8:1::/64` — `2001:db8:0:2::0`, or a `fe80::` link-local address?

**Task 1.** On `r2`, configure OSPFv3 (`version ospf-v3`, `address-family ipv6-unicast`, `router-id 10.255.0.2`) as an ABR connecting Area `0.0.0.1` (`ethernet-1/1.0`, point-to-point, metric `10`) and Area `0.0.0.0` (`ethernet-1/2.0`, point-to-point, metric `10`, plus passive `system0.0`):

```on:r2
enter candidate
set / network-instance default protocols ospf instance v3 admin-state enable
set / network-instance default protocols ospf instance v3 version ospf-v3
set / network-instance default protocols ospf instance v3 address-family ipv6-unicast
set / network-instance default protocols ospf instance v3 router-id 10.255.0.2
set / network-instance default protocols ospf instance v3 area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance v3 area 0.0.0.0 interface ethernet-1/2.0 interface-type point-to-point
set / network-instance default protocols ospf instance v3 area 0.0.0.0 interface ethernet-1/2.0 metric 10
set / network-instance default protocols ospf instance v3 area 0.0.0.1 interface ethernet-1/1.0 interface-type point-to-point
set / network-instance default protocols ospf instance v3 area 0.0.0.1 interface ethernet-1/1.0 metric 10
commit now
```

Inspect the adjacencies, Link-State Database (LSDB), and IPv6 routing table on `r2` and `r3`:

```on:r2
show network-instance default protocols ospf neighbor
show network-instance default route-table ipv6-unicast summary
```

```on:r3
show ipv6 ospf6 neighbor
show ipv6 ospf6 database
show ipv6 route ospf6
```

```vendors
junos:
  cmd: show ospf3 neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: /configure router "Base" ospf3 0 area 0.0.0.0 interface "to-r3" interface-type point-to-point
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Open **Capture** on `r2:e1-2` with the **OSPF** preset (`proto 89`). Every OSPFv3 packet rides inside IPv6 (`Next Header: 89`) from a `fe80::` source to `ff02::5`:

```text
    1 0.000000000 fe80::a8c1:abff:fe87:739e → ff02::5      OSPF 94 Hello Packet
    2 0.230791953 fe80::185e:3ff:feff:2 → ff02::5          OSPF 94 Hello Packet
```

Each frame is 94 bytes: a 14-byte Ethernet header, the 40-byte IPv6 header, and a 40-byte OSPFv3 Hello (16-byte common header, 20 bytes of fixed Hello fields, and 4 bytes for the one neighbor it lists).

### What happened

`r2` brought up link-local adjacencies with `r1` (Area 1) and `r3` (Area 0) without checking global IPv6 subnets. On `r2–r3`, each router sent a link-local `Link-LSA` (`Lnk`) carrying its `fe80::` address; `r3` used `r2`'s `Link-LSA` to install `2001:db8:1::/64` pointing to `fe80::...` via `eth1`, not `2001:db8:0:2::0`. Because `r2` touches both Area 1 and Area 0, it translated Area 1's prefixes into `Inter-Area-Prefix-LSAs` (`IAP`) flooded into Area 0.

Step through the packets on `r2`–`r3` in the order they appeared:

```show
title: "OSPFv3 link-local Hello, Link-LSA, and Inter-Area-Prefix exchange on r2–r3"
text: "Live mode captures real OSPFv3 packets on r2:e1-2 after Task 1. Simulate steps through the link-local Hellos, the Link-LSAs and the first Inter-Area-Prefix LSA."
live: {link: "r2:e1-2", filter: "proto 89", match: "Hello|LS Update", label: "OSPFv3", color: "#1c7ed6"}
simulate:
  - caption: "r2's first Hello on e1-2 is an IPv6 packet with r2's fe80:: link-local source address and destination address ff02::5 (AllSPFRouters), Instance ID 0. Nothing in it mentions the global /127 on the link."
    send:
      - {from: r2, to: r3, label: "Hello fe80:: → ff02::5 (IID 0)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Src address: "r2's fe80:: address", Dst address: ff02::5, Router ID: 10.255.0.2, Instance ID: 0, Hello/Dead: 10/40 s, Neighbors: none}, tag: [Src address, Instance ID]}
  - caption: "r3 answers from its own fe80:: address and lists 10.255.0.2, so both see two-way talk. Neighbors are identified by Router ID, never by address, and on this point-to-point link they go on to Full."
    send:
      - {from: r3, to: r2, label: "Hello fe80:: → ff02::5 (2-Way)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Src address: "r3's fe80:: address", Dst address: ff02::5, Router ID: 10.255.0.3, Instance ID: 0, Neighbors: 10.255.0.2}, new: [Neighbors], tag: [Neighbors]}
  - caption: "Each router sends a Link-LSA (0x0008) carrying its fe80:: address on this wire. Its scope is the link, so neither copy goes any further. This is what r3 will use as the next hop."
    send:
      - {from: r2, to: r3, label: "Link-LSA (0x0008, fe80::)", color: "#2b8a3e", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Link-LSA (0x0008), Link-local addr: "r2's fe80:: address"}, tag: [Link-local addr]}
      - {from: r3, to: r2, label: "Link-LSA (0x0008, fe80::)", color: "#2b8a3e", at: 0.3, pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.3, LSA: Link-LSA (0x0008), Link-local addr: "r3's fe80:: address"}, tag: [Link-local addr]}
  - caption: "r2 touches Area 1 and Area 0, so it is an ABR. It originates an Inter-Area-Prefix-LSA (0x2003) into Area 0 for Area 1's 2001:db8:1::/64, with itself as Advertising Router."
    send:
      - {from: r2, to: r3, label: "Inter-Area-Prefix (2001:db8:1::/64)", color: "#e8590c", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Prefix: "2001:db8:1::/64"}, tag: [LSA, Prefix]}
```

Step through how `r3` built that route, one LSA layer at a time:

```show
title: Topology, then next hop, then prefix
text: r3 installs 2001:db8:1::/64 from three different LSAs.
simplifies: Shows r3's lookup only; SPF over Area 0 is shown as its result.
tables:
  "r3: route to 2001:db8:1::/64":
    columns: [step, from LSA, result]
    rows: []
simulate:
  - caption: SPF over the Router-LSAs (0x2001) of Area 0 says r2 is the best neighbor, out eth1. No addresses are involved, only Router IDs and Interface IDs.
    tables: {"r3: route to 2001:db8:1::/64": {set: [[1 topology, 0x2001 Router-LSAs, "r2, egress eth1"]]}}
  - caption: "r3 looks up r2's Link-LSA (0x0008) on eth1 to learn r2's address on that wire, its fe80:: link-local address."
    tables: {"r3: route to 2001:db8:1::/64": {set: [[2 next hop, 0x0008 Link-LSA, "fe80:: of r2"]]}}
  - caption: Finally r3 hangs the prefix on it, taken from r2's Inter-Area-Prefix-LSA (0x2003). The global /127 on the link is never used.
    tables: {"r3: route to 2001:db8:1::/64": {set: [[3 prefix, 0x2003 Inter-Area-Prefix, "2001:db8:1::/64 via fe80::"]]}}
  - caption: Traffic with destination address in 2001:db8:1::/64 now crosses the backbone and Area 1. It would keep working even if the /127 were removed from the r2–r3 link.
    send: [{path: [h2, r4, r3, r2, r1, h1], label: "dst 2001:db8:1::10", color: "#e8590c"}]
```

```quiz
question: "Why does `r3` show `2001:db8:1::/64` via a `fe80::` address instead of `2001:db8:0:2::0`?"
choices:
  - text: "FRR hides global addresses in routing output"
    why: "Nothing is hidden: the next hop really is r2's link-local address."
  - text: "OSPFv3 takes the next hop from r2's Link-LSA, which carries r2's link-local address"
    correct: true
    why: "OSPFv3 runs per link over fe80:: addresses, and the Link-LSA tells neighbors which address to forward to."
  - text: "The /127 is in the wrong area, so OSPFv3 can't use it"
    why: "The /127 is in Area 0 like the link. OSPFv3 simply never uses global addresses as next hops."
```

```quiz
question: "`r2`'s Area 0 Router-LSA (0x2001) arrives on `r4`. Which IPv6 prefixes does it contain?"
choices:
  - text: "r2's loopback and both of its /127s"
    why: "That's how OSPFv2's Router-LSA works. OSPFv3 moved every prefix out into separate prefix LSAs."
  - text: "None: it lists only neighbors and Interface IDs"
    correct: true
    why: "In OSPFv3 the Router-LSA describes topology alone. Prefixes travel in Intra-Area-Prefix and Inter-Area-Prefix LSAs."
  - text: "All of Area 1's prefixes, because r2 is the ABR"
    why: "Area 1's prefixes reach Area 0 as Inter-Area-Prefix-LSAs (0x2003), not inside the Router-LSA."
```

```quiz
question: "Does `r1` in Area 1 ever receive `r2`'s Link-LSA for its `e1-2` interface?"
choices:
  - text: "Yes, every router in the area gets it"
    why: "That's area scope (0x20xx). A Link-LSA's type 0x0008 means link-local scope."
  - text: "No: it stays on the r2–r3 link"
    correct: true
    why: "Link-LSAs only describe a router's address on one wire, so they are flooded on that wire alone. r1 gets r2's Link-LSA for e1-1 instead."
  - text: "Only if r1 asks for it in an LS Request"
    why: "LS Requests can only ask for LSAs a neighbor is allowed to share on that link; r2's e1-2 Link-LSA never belongs to the r1–r2 link."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-ospfv3-link-local
```

## Security lens

- Because OSPFv3 removed the legacy header authentication field and relies on link-local addresses (`fe80::`), any IPv6-capable host on a non-passive link can form an OSPFv3 adjacency without even needing a global IPv6 address.
- Notice it: `show ipv6 ospf6 neighbor` (FRR) or `show network-instance default protocols ospf neighbor` (SR Linux) shows every active OSPFv3 peer and its `fe80::` source.
- Stop it: mark all host-facing interfaces `passive` and enable RFC 7166 Authentication Trailer or RFC 4552 IPsec authentication on router-to-router links.

## Further consideration

1. Because `r3`'s Forwarding Information Base (FIB) uses `fe80::` next hops, could you delete `2001:db8:0:2::/127` from `r2–r3` and still forward traffic? What operational tools (`traceroute -6` source addresses, interface monitoring) behave differently on link-local-only transit links?
2. RFC 5340 dropped header authentication in favor of IPv6 IPsec (RFC 4552), yet manual IPsec Security Associations over multicast `ff02::5` proved hard to operate, leading to RFC 7166 (Authentication Trailer). Compare the deployment trade-offs of both approaches.

## Reference

- [RFC 5340 §2 & §4](https://www.rfc-editor.org/rfc/rfc5340#section-2): OSPF for IPv6 — link-local operation, flooding scopes (§2.3), and Link-LSAs (§4.4.3.8)
- [RFC 5340 Appendix A.4.2.1](https://www.rfc-editor.org/rfc/rfc5340#appendix-A.4.2.1): 16-bit LS Type encoding (`U`, `S2`, `S1`, Function Code)
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `version ospf-v3` and `address-family ipv6-unicast`
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `show ipv6 ospf6 neighbor` and `show ipv6 ospf6 database`
- [RFC 5340 §4.4.3.8, §4.8.2, §3.5](https://www.rfc-editor.org/rfc/rfc5340#section-4.8.2): Link-LSA contents, next-hop calculation, LinkLSASuppression
- [RFC 5340 Appendix A.4.1, A.4.1.1](https://www.rfc-editor.org/rfc/rfc5340#appendix-A.4.1): prefix encoding in 32-bit words; the local-address prefix option (Going deeper: the Link-LSA)
- `show ipv6 ospf6 database link detail` on `r3` in a run of the FRR version of this lab (December 2026): Link-LSA lengths 84 and 56, two prefixes from FRR (Going deeper: the Link-LSA)
- [RFC 5340 Appendix A.3.2–A.3.3](https://www.rfc-editor.org/rfc/rfc5340#appendix-A.3.2): Hello and Database Description packet sizes
- `show ipv6 ospf6 database link detail` on `r3` in a run of this lab after Task 1 (SR Linux `r2`, FRR 10.4.1 `r3`, December 2026): `r2`'s Link-LSA `Length: 64`, `Number of Prefix: 1`, `2001:db8:0:2::/127` (Going deeper: the Link-LSA, Implementation notes)
