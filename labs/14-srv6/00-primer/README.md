# SRv6 basics

The segment routing module wrote a packet's route as a stack of Multiprotocol Label Switching
(MPLS) labels. Segment Routing over IPv6 (SRv6) writes the same kind of route as IPv6 addresses.
The core needs no labels at all, only IPv6, and the address space is big enough to name not just
routers but what each router should do with the packet. This lesson comes first: the ideas and the
words, with no commands.

## The problem: two forwarding planes

An MPLS core forwards on labels, and the networks around it forward on Internet Protocol (IP) addresses. Every router in
the core needs MPLS switched on, label tables built and kept in step, and the edges translate between
the two. Data centers and many newer networks run plain IPv6 and would rather not add a second way
of forwarding.

IPv6 has room to spare: an address is 128 bits. SRv6 spends some of those bits on instructions, so
the address that tells a router "this packet is for you" can also say "and here's what to do with
it".

## A SID is an IPv6 address

In SRv6 a Segment Identifier (SID) is an IPv6 address, read in three parts:

| Part | Example | What it's for |
|---|---|---|
| Locator | `fc00:0:2::/48` | a routable prefix that belongs to one router, here r2 |
| Function | `:2` | which instruction on that router: here an `End.X` out of one link |
| Argument | usually empty | extra data for the function, rarely used |

So `fc00:0:2:2::` means "on r2, run instruction 2". The prefix gets the packet to r2 like any
other IPv6 route; the rest tells r2 what to do once it's there. It's like a company's street address
plus an office extension: the street gets you to the building, the extension to the right desk.

```mermaid
block-beta
  columns 3
  a["locator: fc00:0:2"] b["function: 2"] c["argument"]
```

## Locators in the IGP

Each router announces its locator in the Interior Gateway Protocol (IGP), here Intermediate System
to Intermediate System (IS-IS), as an ordinary prefix plus a few extra fields. Every router then
has a route to `fc00:0:2::/48` pointing towards r2.

This is the clever part: a router in the middle doesn't need to understand SRv6 at all. It sees a
packet whose destination is `fc00:0:2:2::`, matches the `/48` route, and forwards it, exactly as
for any IPv6 packet. Only the router that owns the locator reads the function.

## Behaviours: what a SID can mean

The functions are standard behaviours with short names. The ones in this module:

| Behaviour | What the router does |
|---|---|
| `End` | endpoint: "I'm done with this segment, move on to the next" (like a node SID) |
| `End.X` | endpoint with cross-connect: move on, out of one particular link (like an adjacency SID) |
| `End.DT4` | Decapsulation and Specific IPv4 Table Lookup: remove the outer header, look up the inner IPv4 packet in a given table |
| `End.DT6` | Decapsulation and Specific IPv6 Table Lookup: the same, for an inner IPv6 packet |
| `End.DT46` | Decapsulation and Specific IP Table Lookup: one SID for both, by the inner packet's version |
| `End.DX4` | Decapsulation and IPv4 Cross-Connect: remove the outer header, send the IPv4 packet to one fixed neighbour |

The `DT` behaviours are how SRv6 ends a tunnel into a customer's table, the job the Virtual Private
Network (VPN) label did in MPLS. The `End` and `End.X` behaviours build paths.

## The Segment Routing Header

One SID is one instruction. For a list of them, the packet carries an IPv6 extension header, the
**Segment Routing Header (SRH)**, between the IPv6 header and the payload. It holds the list and a
counter, **Segments Left**, that says which segment is active.

```figure
type: header
title: Segment Routing Header (RFC 8754 §2), first two list entries
fields:
  - {name: Next Header, bits: 8, about: "Type of the header that follows the SRH"}
  - {name: Hdr Ext Len, short: HEL, bits: 8, about: "SRH length in 8-byte units, not counting the first 8 bytes"}
  - {name: Routing Type, bits: 8, value: 4, about: "4 means Segment Routing Header"}
  - {name: Segments Left, short: SL, bits: 8, highlight: true, about: "Index of the active segment; counts down toward 0"}
  - {name: Last Entry, bits: 8, about: "Index of the first segment in the list (the list is stored backwards)"}
  - {name: Flags, bits: 8, about: "Unused; sent as 0"}
  - {name: Tag, bits: 16, about: "Optional label grouping packets that share a property"}
  - {name: "Segment List [0]", bits: 128, about: "The last segment of the path"}
  - {name: "Segment List [1]", bits: 128, about: "The segment before the last"}
```

The list is stored backwards: entry 0 is the final segment. The active segment is always copied into
the IPv6 destination address, which is how routers in the middle can forward without reading the
SRH at all.

## Segments Left counts down

Take a path from r1 through r4's `End` SID to r3's `End.DT6` SID. The SRH lists r3's SID at
entry 0 and r4's at entry 1; Segments Left starts at 1.

```mermaid
flowchart TD
  A["r1 sends: destination r4's End SID<br/>Segments Left 1"] --> B["r2 routes on the destination,<br/>SRH untouched"]
  B --> C["r4 runs End: Segments Left 0,<br/>destination becomes r3's SID"]
  C --> D["r3 runs End.DT6:<br/>strips the headers, delivers"]
```

Each time a router runs an `End`-type SID, it takes one off Segments Left and copies the next entry
into the destination address. When it reaches 0, the last router can remove the SRH, or the whole
outer header, as its behaviour says.

## Getting a packet in: H.Encaps and H.Insert

Something has to put the SRv6 headers on in the first place: the **headend**, often a router at the
edge, and in this module sometimes a Linux host itself. There are two ways.

- **H.Encaps** wraps the whole original packet, IPv4 or IPv6, in a new outer IPv6 header with its
  own SRH. The original packet travels untouched inside, and the last segment unwraps it. This is
  the usual one, and the only one that carries IPv4.
- **H.Insert** slips an SRH into the original IPv6 packet, without a new outer header. It's
  smaller, but changes the customer's own packet, and only works for IPv6.

```mermaid
block-beta
  columns 1
  a["outer IPv6 · destination: active SID"]
  b["SRH · segment list, Segments Left"]
  c["original packet (IPv4 or IPv6)"]
```

With only one segment, H.Encaps can skip the SRH entirely: the destination address alone carries
the SID. Most VPN traffic travels like that.

## L3VPN over SRv6

In MPLS, a Layer 3 Virtual Private Network (L3VPN) used two labels: one to reach the far Provider
Edge (PE) router, one to pick the customer's Virtual Routing and Forwarding (VRF) table there. SRv6
does both with a single address.

The far PE allocates a **service SID** from its locator, such as an `End.DT4` SID for customer A's
VRF, and advertises it with the customer's routes in Multiprotocol Border Gateway Protocol (MP-BGP), in place of the
VPN label. The ingress PE encapsulates the customer's packet with that SID as the destination. The
core routes it to the PE's locator; the PE runs `End.DT4` and looks the inner packet up in VRF A.

| | MPLS L3VPN | SRv6 L3VPN |
|---|---|---|
| Reach the far PE | transport label, from LDP or SR | locator route, from IS-IS |
| Pick the VRF | VPN label | the function part of the service SID |
| On the wire | two labels | one outer IPv6 header |
| Core needs | MPLS on every router | plain IPv6 |

The Label Distribution Protocol (LDP) and its sessions are gone from that column, and so is any
label state in the core.

## The cost: 128 bits per SID

Every segment in an SRH is 16 bytes, plus an 8-byte SRH header and the 40-byte outer IPv6 header.
A five-segment path adds 128 bytes to every packet, which eats into the Maximum Transmission Unit
(MTU) and into the hardware's ability to read deep into a packet. MPLS would have needed 20 bytes.

## Micro-SIDs: many instructions in one address

The fix is to pack several short SIDs into one IPv6 address. A **micro-SID** (uSID) is 16 bits. With
the format **Format 32-bit Block / 16-bit uSID (F3216)**, the first 32 bits of the address are a
shared block, `fc00:0::/32`, and the remaining 96 bits hold up to six uSIDs.

```mermaid
block-beta
  columns 5
  a["block fc00:0"] b["0002 (r2)"] c["0003 (r3)"] d["0005 (r5)"] e["fe06 (decap)"]
```

So `fc00:0:2:3:5:fe06::` means "go to r2, then r3, then r5, then decapsulate". Each router whose
uSID is first after the block **shifts** the rest left by 16 bits and forwards on the new address,
`fc00:0:3:5:fe06::`, then `fc00:0:5:fe06::`. That's **shift-and-forward**, standardised as
**NEXT Compressed SID (NEXT-C-SID)**. A whole path fits in the destination address, with no SRH at
all.

## Check your understanding

1. A packet's destination is `fc00:0:4:1::`. A router that has never heard of SRv6 receives it.
   What does it do?

   <details class="deeper"><summary>Answer</summary>

   It forwards it like any IPv6 packet, by its route to `fc00:0:4::/48`, which points towards r4.
   Only r4 reads the function part.

   </details>

2. An SRH lists three segments and Segments Left is 2. Which entry is in the destination address,
   and is it the first or the last segment of the path?

   <details class="deeper"><summary>Answer</summary>

   Entry 2, the first segment of the path: the list is stored backwards, so entry 0 is the last.

   </details>

3. Why does carrying an IPv4 customer packet across the core need H.Encaps rather than H.Insert?

   <details class="deeper"><summary>Answer</summary>

   H.Insert adds an SRH to an existing IPv6 header, and an IPv4 packet has none. H.Encaps puts the
   whole IPv4 packet inside a new IPv6 header.

   </details>

4. In an SRv6 L3VPN, what replaces the MPLS VPN label, and who chooses it?

   <details class="deeper"><summary>Answer</summary>

   The service SID, such as an `End.DT4` SID, chosen by the far PE from its own locator and
   advertised in MP-BGP with the customer's routes.

   </details>

5. r2 receives `fc00:0:2:3:5:fe06::`. What destination does it forward the packet with?

   <details class="deeper"><summary>Answer</summary>

   `fc00:0:3:5:fe06::`: r2 consumes its own uSID and shifts the rest left.

   </details>

## Where you'll see this

- `srv6-reading-sids-and-srh`: deep dive on 128-bit SID layout, IS-IS SRv6 advertisements, SRH wire fields, and headend behaviors.
- `srv6-locators-sids-locator`: locator, function and argument.
- `srv6-locators-sids-isis-sids`: locators, `End` and `End.X` SIDs in IS-IS.
- `srv6-locators-sids-srh-forwarding`: the SRH and Segments Left counting down.
- `srv6-host-steering-h-insert`: H.Insert from a host.
- `srv6-host-steering-h-encaps-dt6`: H.Encaps and `End.DT6`.
- `srv6-host-steering-h-encaps-dx4`: IPv4 across an IPv6 core with `End.DX4`.
- `srv6-reading-vpn-and-services`: deep dive on SRv6 L3VPN, BGP Prefix-SID, Transposition, and `End.DT4`/`DT6`/`DT46`/`DX4`.
- `srv6-l3vpn-mpbgp-locator`, `srv6-l3vpn-end-dt4-dt6`, `srv6-l3vpn-end-dt46`: service SIDs in MP-BGP.
- `srv6-reading-usid-compression`: deep dive on F3216 uSID containers, shift-and-forward, node and local ID blocks, and multi-carrier chaining.
- `srv6-usid-f3216-locator`, `srv6-usid-udt6-decap`, `srv6-usid-shift-and-forward`: micro-SIDs.
- `srv6-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
