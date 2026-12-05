# IS-IS basics

Intermediate System to Intermediate System (IS-IS) is the routing protocol that most large Internet
providers run inside their networks. This module takes it apart in six labs. This lesson comes first:
the ideas and words the labs assume, with no commands.

If you've done the Open Shortest Path First (OSPF) module, you already know most of the story. IS-IS
is also a **link-state** Interior Gateway Protocol (IGP): every router describes its own links,
floods that description to every other router, and runs Shortest Path First (SPF) over the shared
map to find its own best paths. What differs is the vocabulary, the addressing, and a few design
choices that turned out to age well.

## Names first: an IS is a router

IS-IS comes from the International Organization for Standardization (ISO) world, not the Internet
world, so it uses ISO words:

| ISO word | Everyday word |
|---|---|
| Intermediate System (IS) | a router |
| End System | a host |
| circuit | an interface, a link |
| Protocol Data Unit (PDU) | a packet |
| domain | the whole IS-IS network |

So "Intermediate System to Intermediate System" just means "router to router".

## It doesn't run over IP

OSPF packets ride inside the Internet Protocol (IP). IS-IS packets don't: they sit **directly in Ethernet frames**, with no IP
header at all. IS-IS was built for the Connectionless Network Service (CLNS), ISO's own network
layer, and was later taught to carry IP routes too.

That has two pleasant side effects. A router can run IS-IS before it has a single IP address
configured, and nobody on the Internet can send an IS-IS packet to your router from far away,
because there's no IP address to send it to. The labs show the frames in a capture: no IP layer
between Ethernet and IS-IS.

```mermaid
block-beta
  columns 3
  a["Ethernet"] b["IS-IS PDU"] c["TLVs"]
  d["Ethernet"] e["IP"] f["OSPF"]
```

## The NET: one address for the whole router

Each router needs an ISO address of its own, the **Network Entity Title (NET)**. It's written in hex,
in dotted groups, and has three parts you care about:

| Part | Example | Meaning |
|---|---|---|
| area | `49.0001` | which area the router is in (49 means "private", like 10.0.0.0) |
| system ID | `1921.6800.1001` | this router's unique name, 6 bytes |
| selector | `00` | always 00 for a router |

Put together: `49.0001.1921.6800.1001.00`. A common habit is to build the system ID from the
router's loopback address: 192.168.0.1 becomes 192.168.000.001, regrouped as 1921.6800.0001.

The NET is like a postal address: the area is the town, the system ID is the house. Two routers with
the **same system ID** confuse every other router's map, which is why a duplicate is one of the
troubleshooting lab's faults.

## Neighbors: the IIH and the three-way handshake

Routers find each other with **Intermediate System Hello (IIH)** packets, sent every few seconds out
of each IS-IS interface. On a point-to-point link the two routers go through a **three-way
handshake**: Down, then Initializing ("I hear you"), then Up ("I hear you hearing me"). It's the
same idea as OSPF's 2-Way: neither side trusts the link until both have heard each other.

Some things must agree, or the routers stay strangers: the **level** (below), the **area** for
Level 1, authentication if it's on, and the link's **Maximum Transmission Unit (MTU)**. IS-IS checks
the MTU in a blunt way: it **pads** its Hellos to the full frame size, so if a big Hello can't cross
the link, no adjacency forms.

## LSPs: the map, in labelled boxes

Each router describes itself in a **Link State Protocol Data Unit (LSP)**: its neighbors and their
metrics, and the IP prefixes it reaches. Like an OSPF Link-State Advertisement (LSA), every LSP has a **sequence number**
(higher is newer) and a **remaining lifetime** that counts down; the router refreshes it long before
it reaches zero.

Inside an LSP, everything is packed as a **Type-Length-Value (TLV)**: a number saying what kind of
item this is, its length, and the item. TLV 22 lists neighbors, TLV 135 lists IPv4 prefixes, TLV 236
lists IPv6 prefixes.

TLVs are like labelled boxes in a removal van: a router that finds a box with a label it doesn't
know skips it and unpacks the rest. That's why IS-IS took on IPv6 and segment routing with new TLVs
rather than a new protocol version.

```figure
type: header
title: "Generic TLV, shown as TLV 135 (IPv4 prefixes)"
fields:
  - {name: "Type", bits: 8, value: "135", highlight: true, about: "Which kind of item this is: 135 means IPv4 prefixes"}
  - {name: "Length", bits: 8, about: "How many bytes of value follow, so a router can skip a TLV it does not know"}
  - {name: "Value", bytes: var, highlight: true, about: "The item itself; for TLV 135: metric, prefix length, prefix"}
```

## Flooding with a checklist: CSNP and PSNP

Each router passes a new LSP to all its neighbors. To make sure nothing is missed, IS-IS uses two
kinds of checklist:

- a **Complete Sequence Numbers PDU (CSNP)** lists every LSP the sender holds and its sequence
  number: "here's my whole table of contents";
- a **Partial Sequence Numbers PDU (PSNP)** asks for, or acknowledges, specific LSPs: "please send me
  r3's latest", or "got it".

A neighbor that sees an older or missing entry in a CSNP asks for it with a PSNP. All the LSPs
together form the router's **Link-State Database (LSDB)**, and SPF runs over that.

## Metrics: narrow and wide

The original IS-IS metric was tiny: 6 bits per link, at most 63, so a 100-gigabit and a 10-gigabit
link were hard to tell apart. **Wide metrics** (24 bits per link) fixed that, and every modern
network uses them. The fundamentals lab shows what happens when one router still speaks narrow.

## Levels: a two-tier map

OSPF splits a big network into areas around a backbone. IS-IS does it with **levels**:

- **Level 1 (L1)** is routing inside one area. An L1 router knows its own area in detail and nothing
  outside it.
- **Level 2 (L2)** is the backbone that connects areas. L2 routers know every area's prefixes.
- A **Level 1/2 (L1/L2)** router sits in both, like an OSPF Area Border Router (ABR).

```mermaid
flowchart TD
  subgraph A1["area 49.0001"]
    r1["r1 (L1)"] --- r2["r2 (L1/L2)"]
  end
  subgraph A2["area 49.0002"]
    r3["r3 (L1/L2)"] --- r4["r4 (L1)"]
  end
  r2 ---|"L2 backbone"| r3
```

Two differences from OSPF trip people up. First, in IS-IS a router is in one area, and the **area
border runs on the link** between routers, not through a router. Second, an L1 router has no route
to other areas at all. Instead, an L1/L2 router sets the **Attached (ATT) bit** in its L1 LSP,
meaning "I can reach the rest of the world", and L1 routers send outside traffic to the nearest one
with a default route.

"Nearest" can mean a long way round for some destinations. To fix that, an L1/L2 router can **leak**
selected L2 routes down into L1. Leaked routes carry an **up/down bit** so they never get leaked back
up again, which would risk a loop.

## The DIS: a spokesperson for a shared link

On a shared Ethernet with several routers, a Local Area Network (LAN), IS-IS elects a **Designated Intermediate System (DIS)**.
The DIS creates a **pseudonode**: an imaginary router that stands for the LAN itself, so the map
shows each real router linked to the pseudonode instead of to every other router. The DIS also
sends CSNPs every few seconds so everyone on the LAN can check they're in sync.

It's like OSPF's Designated Router (DR), with two differences: there's **no backup**, and the
election **pre-empts**. A new router with a higher priority (or, on a tie, a higher address) takes
over at once. That's cheap in IS-IS, because every router on the LAN is adjacent to every other one
anyway. On a link with only two routers none of this is needed, so labs set it to point-to-point.

## IPv6: one map or two

IS-IS carries IPv6 with new TLVs. In **single topology**, IPv4 and IPv6 share one map, so every link
must run both; a link with IPv4 only becomes a **black hole** for IPv6. In **Multi-Topology (MT)**,
IPv6 gets a map of its own, and the two may differ.

## Operations: the overload bit

A router that's starting up, or about to be worked on, can set the **overload bit** (OL) in its LSP:
"don't send transit traffic through me". Others still reach the router itself, but route around it.
It's a polite "closed for repairs" sign. Forgetting to clear it afterwards is a classic fault.

## Check your understanding

1. A router's NET is `49.0002.1921.6800.0007.00`. What's its area, and what's its system ID?

   <details class="deeper"><summary>Answer</summary>

   Area 49.0002 and system ID 1921.6800.0007 (built from the loopback 192.168.0.7). The final 00
   says it's a router.

   </details>

2. Why can't someone on the Internet send an IS-IS packet to your router?

   <details class="deeper"><summary>Answer</summary>

   IS-IS packets travel directly in link-layer frames, not in IP. There's no IP address to aim them
   at, so they only ever come from a device on the same link.

   </details>

3. An L1 router in area 49.0001 has no route to 10.9.0.0/16 in another area. How does traffic for it
   leave the area?

   <details class="deeper"><summary>Answer</summary>

   An L1/L2 router in the area sets the ATT bit in its L1 LSP. The L1 router installs a default route
   to the nearest L1/L2 router, which knows the L2 routes.

   </details>

4. Two routers share an IPv4-only link in a single-topology IS-IS network that also carries IPv6.
   What happens to IPv6 traffic whose best path uses that link?

   <details class="deeper"><summary>Answer</summary>

   It's dropped. One map means SPF picks the same path for both, but the link can't carry IPv6.
   Multi-topology fixes it by giving IPv6 its own map.

   </details>

## Where you'll see this

Five concept lessons go deeper on each cluster right before the labs that use them (`isis-reading-framing-adjacencies-lsps`, `isis-reading-broadcast-dis`, `isis-reading-levels-hierarchy`, `isis-reading-ipv6-multi-topology`, and `isis-reading-operations-security`), followed by the hands-on series:

- `isis-fundamentals-below-ip-three-way`: no IP layer, the NET and the three-way handshake.
- `isis-fundamentals-lsps-flooding-spf`: LSPs, TLVs, CSNPs, PSNPs and SPF.
- `isis-fundamentals-wide-metrics-steering` and `isis-fundamentals-interop-padding-timers`: wide metrics and padded Hellos.
- `isis-broadcast-dis-lan-dis-pseudonode` and `isis-broadcast-dis-dis-election-preemption`: the DIS and its pseudonode.
- `isis-levels-levels-and-att-bit` and `isis-levels-route-leaking`: levels, the ATT bit and leaking.
- `isis-ipv6-multi-topology-single-topology-blackhole` and `isis-ipv6-multi-topology-multi-topology-mt2`: one map or two.
- `isis-operations-convergence-overload-bit`: the overload bit.
