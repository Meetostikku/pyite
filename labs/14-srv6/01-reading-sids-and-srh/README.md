# SRv6 SIDs, IS-IS TLVs, and the Segment Routing Header

The primer introduced Segment Routing over IPv6 (SRv6) in broad strokes: routers write forwarding instructions as 128-bit Internet Protocol version 6 (IPv6) addresses and chain them inside an extension header. Before you configure locators and watch packets move across the backbone, this lesson goes deeper into the exact machinery: how a Segment Identifier (SID) is sliced up, how Intermediate System to Intermediate System (IS-IS) floods those pieces, what every byte of the Segment Routing Header (SRH) means, and how a headend puts packets into an SRv6 path.

## Anatomy of a 128-bit SRv6 SID

A traditional IPv6 address names a single interface on a single host. An SRv6 SID names an **instruction** on a specific router. Think of it like a street address with an apartment number and a delivery note: the postal network only reads the street and building to carry the envelope to the right front door, and only the person at that door reads the delivery note.

Request for Comments (RFC) 8986 §3.1 divides every 128-bit SID into three logical fields, with the Locator split further into Block and Node:

```mermaid
block-beta
  columns 4
  A["Locator Block<br/>32 bits · fc00:0000"]:1
  B["Locator Node<br/>16 bits · 0002"]:1
  C["Function<br/>16 bits · 0001"]:1
  D["Argument<br/>64 bits · ::"]:1
```

Take a concrete SID on router `r2`: **`fc00:0:2:1::`**.

- **Locator (`fc00:0:2::/48`, 48 bits):** the routable prefix belonging to `r2`. It consists of a 32-bit **Locator Block** (`fc00:0000`) shared across the entire SRv6 domain and a 16-bit **Locator Node** (`0002`) unique to `r2`. Every router in the network installs one `/48` IPv6 route pointing toward `r2`. Even a router that has never heard of SRv6 can forward `fc00:0:2:1::` by ordinary IPv6 Longest-Prefix Match (LPM).
- **Function (`0001`, 16 bits):** a local opcode meaningful only on `r2`. Function `0000` (`fc00:0:2::`) is `r2`'s node endpoint (`End`), while `0001` (`fc00:0:2:1::`) might be a cross-connect out one specific neighbor link (`End.X`) or a Virtual Private Network (VPN) table lookup (`End.DT4`).
- **Argument (`0` bits in classic SRv6):** optional per-packet metadata carried in the trailing bits. Classic `End` and `End.X` leave these bits zero; micro-SIDs (covered in a later lesson) repurpose them to pack additional instructions.

Because any router or host that can reach the Locator Block can invoke internal router instructions, operators allocate all locators from one contiguous prefix and drop packets targeting that block at every untrusted domain border (RFC 8754 §5.1). Labs commonly use `fc00::/7` Unique Local IPv6 Unicast Addresses (ULAs, RFC 4193). For production networks, RFC 9602 reserves a dedicated **`5f00::/16`** prefix specifically for SRv6 SIDs so border filters never collide with ordinary ULA or global unicast space.

## How IS-IS advertises SRv6 (RFC 9352)

An ordinary IPv6 prefix advertisement in IS-IS — IPv6 Reachability Type-Length-Value (TLV) 236 — tells neighbors only that a subnet lives on a router. It cannot tell them that the prefix is an SRv6 locator, how the 128 bits divide into Block, Node, and Function, or what hardware limits the router has when parsing extension headers.

RFC 9352 adds four pieces to each router's Link-State Packet (LSP):

| Advertisement | Where it sits | RFC 9352 | What it tells the domain |
|---|---|---|---|
| **SRv6 Capabilities** | Sub-TLV 25 in Router Capability TLV 242 | §2 | Router supports SRv6, plus capability flags such as the Operations, Administration, and Maintenance (OAM) O-bit |
| **SRv6 Node Maximum SID Depth (MSD)** | Sub-TLV 23 in TLV 242 (RFC 8491) | §4 | Hardware/software parser limits: types 41 (`SRH Max SL`), 42 (`SRH Max End Pop`), 44 (`SRH Max H.Encaps`), and 45 (`SRH Max End D`) |
| **SRv6 Locator** | Top-level TLV 27 | §7 | The router's `/48` locator, metric, and algorithm (`0` = Shortest Path First, SPF), carrying nested **SRv6 End SID** (sub-TLV 5) and **SID Structure** (sub-sub-TLV 1) |
| **SRv6 End.X SID** | Sub-TLV 43 in Extended IS Reachability TLV 22 | §8.1 | One adjacency SID per active neighbor link, with flags (`B` Backup, `S` Set, `P` Persistent), algorithm, weight, and SID Structure |

Every router also advertises its locator prefix in standard **IPv6 Reachability TLV 236** (RFC 9352 §7.1). That dual advertisement lets a network migrate incrementally: legacy IPv6 routers ignore TLV 27, install the `/48` from TLV 236, and still forward SRv6 packets across the core toward the router that owns the locator.

The **Maximum SID Depth (MSD)** values matter because hardware routers parse headers in a fixed-size front-end buffer. If a headend or controller pushes an SRH with 8 segments, a router advertising `SRH Max SL = 5` cannot process it at line rate.

## Endpoint behaviors: End and End.X

When a router receives an IPv6 packet whose destination address matches one of its own local SIDs, it executes the behavior bound to that SID instead of doing a plain destination lookup:

- **`End` (Endpoint, RFC 8986 §4.1):** the SRv6 equivalent of a Node-SID. If `Segments Left > 0`, the router decrements `Segments Left` by 1, copies `Segment List[Segments Left]` into the IPv6 destination address, and forwards the packet using its normal IPv6 Forwarding Information Base (FIB). If `Segments Left == 0` and no upper-layer payload is locally deliverable (or the router is not the final destination), it drops the packet and sends an Internet Control Message Protocol for IPv6 (ICMPv6) Parameter Problem.
- **`End.X` (Endpoint with Layer 3 cross-connect, RFC 8986 §4.2):** the SRv6 equivalent of an Adjacency-SID. It performs the same `Segments Left` decrement and destination-address update, then forwards the packet **directly out one specific neighbor interface**, bypassing the IPv6 FIB completely. That lets a sender force traffic across a high-metric link that shortest-path routing would never choose.

## Inside the Segment Routing Header (RFC 8754)

An IPv6 header holds only one 128-bit destination address. To carry an explicit multi-hop path, RFC 8754 defines the **Segment Routing Header (SRH)** as an IPv6 Routing Extension Header (`Next Header = 43` in the preceding IPv6 header, `Routing Type = 4`).

```figure
type: header
title: Segment Routing Header (RFC 8754 §2) with a segment list and optional TLVs
fields:
  - {name: Next Header, bits: 8, about: "Type of the header that follows the SRH"}
  - {name: Hdr Ext Len, short: HEL, bits: 8, about: "SRH length in 8-byte units, not counting the first 8 bytes"}
  - {name: Routing Type, bits: 8, value: 4, about: "4 means Segment Routing Header"}
  - {name: Segments Left, short: SL, bits: 8, highlight: true, about: "Index of the active segment; counts down toward 0"}
  - {name: Last Entry, bits: 8, about: "Index of the first segment in the list"}
  - {name: Flags, bits: 8, about: "Unused; sent as 0"}
  - {name: Tag, bits: 16, about: "Optional label grouping packets that share a property"}
  - {name: "Segment List [0]", bits: 128, about: "The final segment of the path (the list is stored in reverse order)"}
  - {name: "Segment List [1]", bits: 128, about: "The segment before the final one"}
  - {name: "Segment List [n]", bits: 128, about: "The first segment of the path, at index Last Entry"}
  - {name: Optional TLVs, bits: var, about: "Type-Length-Value extras, such as the HMAC signature"}
```

Every field in the 8-byte fixed header plus segment list has an exact job:

- **Next Header (8 bits):** identifies the header immediately following the SRH — `58` for ICMPv6, `6` for Transmission Control Protocol (TCP), `41` for an encapsulated inner IPv6 packet, or `4` for an encapsulated inner IPv4 packet.
- **Hdr Ext Len (8 bits):** length of the SRH in **8-octet units, excluding the first 8 octets**. Because each 128-bit SID is 16 bytes (two 8-octet units), an SRH with *k* segments and no optional TLVs has `Hdr Ext Len = 2 × k`. A 2-SID SRH has `Hdr Ext Len = 4` (total 40 bytes); a 3-SID SRH has `Hdr Ext Len = 6` (total 56 bytes).
- **Routing Type (8 bits):** always **`4`** for SRv6. (Routing Type 0 was deprecated by RFC 5095 because of source-routing amplification attacks.)
- **Segments Left (8 bits):** index of the **currently active segment** in `Segment List[]`, counting down toward `0` as the packet progresses.
- **Last Entry (8 bits):** index of the **first** segment in the path (zero-based, so `k - 1` for *k* segments). Because `Segment List[]` is stored in **reverse order**, `Segment List[0]` is always the final segment and `Segment List[Last Entry]` is the first.
- **Flags (8 bits):** currently unused (must be zero on transmit and ignored on receipt).
- **Tag (16 bits):** optional class marker grouping packets that share properties (such as a traffic-engineering policy class).
- **Optional TLVs:** variable-length metadata after the segment list, such as the **Hash-based Message Authentication Code (HMAC) TLV (Type 5, RFC 8754 §2.1.2)** that cryptographically signs the SRH so border routers can verify who inserted it.

## Tracing a packet hop by hop

Suppose host `h1` (`2001:db8:1::10`) sends an ICMPv6 echo to `h2` (`2001:db8:2::10`) through two waypoints: `r3`'s `End` SID (`fc00:0:3::`) and `r4`'s `End` SID (`fc00:0:4::`). The reversed segment list has 3 entries: `[0] = 2001:db8:2::10`, `[1] = fc00:0:4::`, `[2] = fc00:0:3::`. `Last Entry = 2`, `Hdr Ext Len = 6` (56 bytes total).

```mermaid
sequenceDiagram
  participant h1
  participant r1 as r1 (transit)
  participant r3 as r3 (End)
  participant r4 as r4 (End)
  participant h2
  h1->>r1: DA=fc00:0:3:: · SL=2
  Note over r1: Not local SID, LPM fc00:0:3::/48<br/>SRH untouched
  r1->>r3: DA=fc00:0:3:: · SL=2
  Note over r3: End: SL 2→1, DA=List[1]
  r3->>r4: DA=fc00:0:4:: · SL=1
  Note over r4: End: SL 1→0, DA=List[0]
  r4->>h2: DA=2001:db8:2::10 · SL=0
```

Notice three subtle rules in that sequence:

1. **Transit routers never inspect the SRH (RFC 8754 §4.3.1).** On `r1`, `fc00:0:3::` is not a local SID, so `r1` forwards purely on `fc00:0:3::/48` in its IPv6 FIB without parsing extension headers.
2. **Final hosts ignore an SRH with `Segments Left = 0` (RFC 8200 §4.4).** Even if `h2` knows nothing about SRv6, RFC 8200 requires every IPv6 stack to skip any Routing Header whose `Segments Left` is `0` and deliver the inner payload normally.
3. **Return paths are independent.** Unless `h2` also has an SRv6 policy, its echo replies follow normal shortest-path IPv6 routing back to `h1`, producing an asymmetric path.

## Endpoint flavors: popping and decapsulating the SRH

In the trace above, `h2` still received a 56-byte SRH with `Segments Left = 0`. Some firewalls drop IPv6 Routing Headers, and leaking internal router SIDs out to customer hosts exposes topology. RFC 8986 §4.16 defines three optional **flavors** for `End` and `End.X` SIDs that control when the SRH or outer header is removed:

- **Penultimate Segment Popping (PSP):** when the penultimate segment decrements `Segments Left` from `1` to `0`, it strips the SRH immediately before forwarding to the final destination — the SRv6 analogue of Penultimate Hop Popping (PHP) in Multiprotocol Label Switching (MPLS).
- **Ultimate Segment Popping (USP):** the final segment itself strips the SRH when `Segments Left == 0` before continuing to process the next header.
- **Ultimate Segment Decapsulation (USD):** the final segment strips both the outer IPv6 header and its SRH, then looks up the inner IP packet (similar to decapsulation behaviors like `End.DT6`).

## Headend behaviors: H.Insert, H.Encaps, and H.Encaps.Red

The **headend** is the node — a router or a Linux host — that steers a packet into an SRv6 path. RFC 8986 §5 defines two main families:

```mermaid
block-beta
  columns 4
  A1["H.Insert:"]:1 B1["Original IPv6<br/>dst=SID 1"]:1 C1["SRH<br/>NH=58/6/17"]:1 D1["Original Payload"]:1
  A2["H.Encaps:"]:1 B2["Outer IPv6<br/>dst=SID 1"]:1 C2["SRH<br/>NH=41 or 4"]:1 D2["Full Inner IPv6/IPv4"]:1
  A3["H.Encaps.Red (1 SID):"]:1 B3["Outer IPv6<br/>dst=SID 1 · NH=41/4"]:1 C3["(No SRH)"]:1 D3["Full Inner IPv6/IPv4"]:1
```

- **`H.Insert` (inline insertion):** splices an SRH directly into the original IPv6 packet, saving 40 bytes and requiring no decapsulation SID at the destination. However, it works **only for IPv6** whose final destination is already routable in the core. Moreover, RFC 8200 §4 forbids *transit* routers from inserting extension headers into packets they did not originate (it breaks Path Maximum Transmission Unit (MTU) Discovery and IPsec integrity), so `H.Insert` is valid only at the originating source host (RFC 8754 §4.1).
- **`H.Encaps` (outer encapsulation, RFC 8986 §5.1):** wraps the entire original packet — IPv4 or IPv6 — inside a new 40-byte outer IPv6 header plus an SRH (`Next Header = 41` for IPv6-in-IPv6 or `4` for IPv4-in-IPv6, RFC 2473). The core never needs routes to the inner addresses, and the inner Hop Limit (or Time to Live, TTL) is untouched across the core.
- **`H.Encaps.Red` (reduced encapsulation, RFC 8986 §5.2):** an optimization of `H.Encaps` that omits the first SID from the SRH (placing it only in the outer IPv6 destination address). When a policy has **only one SID**, `H.Encaps.Red` omits the SRH completely, cutting overhead to a flat 40 bytes.

## What goes wrong and how you'd see it

- **Locator defined locally but not advertised in the Interior Gateway Protocol (IGP):** the router shows its own locator `Up`, yet remote routers have no `/48` route for it. Packets destined to that router's SIDs drop at the first transit hop with ICMPv6 Destination Unreachable.
- **Missing local `seg6local` entry in the kernel FIB:** remote routers route the `/48` to the right router, so packets arrive on its ingress link, but the router has no local `End` instruction to decrement `Segments Left` — packets loop or drop silently.
- **`seg6_enabled = 0` on a Linux interface:** Linux disables SRH processing on every interface by default as a security measure. Packets carrying `Next Header = 43` arrive in a packet capture on ingress and vanish with no outgoing packet.
- **Maximum Transmission Unit (MTU) black hole:** a 40-byte outer IPv6 header plus a 2-SID 40-byte SRH adds **80 bytes** to every packet. A 1500-byte inner packet with Don't Fragment (DF) set swells to 1580 bytes; if any underlay link has a 1500-byte MTU and ICMPv6 Packet Too Big is blocked or untranslated, small pings succeed while large transfers stall.
- **Traceroute showing `*` at transit hops:** when Hop Limit expires at a router while the packet's active destination is an intermediate SID rather than the final host, some `traceroute` clients ignore the ICMPv6 Time Exceeded reply because the embedded destination doesn't match the target being probed.

## Check your understanding

1. A router owns locator `fc00:0:4::/48` with a 32/16/16/0 bit split. In the SID `fc00:0:4:2::`, which bits identify the domain, the router, and the local instruction?

   <details class="deeper"><summary>Answer</summary>

   `fc00:0000` (32 bits) is the Locator Block shared by the domain, `0004` (16 bits) is the Locator Node identifying `r4`, and `0002` (16 bits) is the Function opcode meaningful only on `r4`.

   </details>

2. Why does RFC 9352 advertise each SRv6 locator in standard IPv6 Reachability TLV 236 in addition to SRv6 Locator TLV 27?

   <details class="deeper"><summary>Answer</summary>

   So legacy IPv6-only routers in the core that do not understand TLV 27 still install the `/48` locator route and forward SRv6 packets toward the owning router by normal IPv6 longest-prefix match.

   </details>

3. An SRH carries 3 segments and no optional TLVs. What are its `Hdr Ext Len`, `Last Entry`, and total byte length?

   <details class="deeper"><summary>Answer</summary>

   `Hdr Ext Len = 6` (three 16-byte SIDs = 48 bytes = six 8-octet units, excluding the first 8 bytes), `Last Entry = 2` (zero-based index of the first segment), and total length = `8 + 48 = 56` bytes.

   </details>

4. Why does RFC 8200 allow `H.Insert` on an originating Linux host but forbid transit routers from using it?

   <details class="deeper"><summary>Answer</summary>

   RFC 8200 §4 prohibits intermediate nodes from inserting extension headers into packets they did not originate, because growing a packet mid-flight breaks Path MTU Discovery (ICMPv6 Packet Too Big returns to the original sender) and invalidates end-to-end IPsec Authentication Headers.

   </details>

## Where you'll see this

- `srv6-locators-sids-locator`: configuring 32/16/16/0 locators in Zebra.
- `srv6-locators-sids-isis-sids`: inspecting RFC 9352 TLV 27, sub-TLV 43, `End`, and `End.X` in IS-IS and Linux.
- `srv6-locators-sids-srh-forwarding`: capturing the SRH on the wire as `Segments Left` counts down `2 → 1 → 0`.
- `srv6-host-steering-h-insert`: symmetric `H.Insert` from Linux hosts.
- `srv6-host-steering-h-encaps-dt6` and `srv6-host-steering-h-encaps-dx4`: `H.Encaps` wrapping unrouted IPv6 and IPv4 packets.
- `srv6-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
