# SRv6 micro-SIDs (uSID) and NEXT-C-SID compression

Classic Segment Routing over IPv6 (SRv6) solves Multiprotocol Label Switching (MPLS) state in the core, yet it carries a steep tax on every packet: each Segment Identifier (SID) is a full 128-bit Internet Protocol version 6 (IPv6) address. This lesson explains why that 16-byte-per-hop overhead hurts real networks, how Request for Comments (RFC) 9800 compresses six instructions into a single IPv6 address, and how routers execute shift-and-forward without a Segment Routing Header (SRH).

## The cost of 128-bit SIDs

Compare the header bytes added to a customer packet across three forwarding planes for a Traffic Engineering (TE) path with *N* hops:

| Path depth | MPLS (4 B/label) | Classic SRv6 (`H.Encaps`, 40 B + 8 B SRH + 16 B/SID) | Format 32-bit Block / 16-bit uSID (F3216) (`H.Encaps.Red`, 1 carrier ≤ 6 uSIDs) |
|---|---|---|---|
| 1 hop (Virtual Private Network, VPN, only) | 8 bytes (2 labels) | 40 bytes (`H.Encaps.Red`, no SRH) | 40 bytes (no SRH) |
| 3 hops | 12 bytes | 96 bytes (`40 + 8 + 48`) | 40 bytes (saves 56 bytes) |
| 6 hops | 24 bytes | 144 bytes (`40 + 8 + 96`) | 40 bytes (saves 104 bytes) |
| 8 hops | 32 bytes | 176 bytes (`40 + 8 + 128`) | 80 bytes (`40 + 8 + 2 × 16` SRH, 2 carriers) |

Look closely at what classic SRv6 repeats inside a 6-SID SRH:

```text
Segment List[5] = fc00:0000:0002:0000:0000:0000:0000:0000
Segment List[4] = fc00:0000:0003:0000:0000:0000:0000:0000
Segment List[3] = fc00:0000:0005:fe06:0000:0000:0000:0000
```

Every single 128-bit entry repeats the exact same 32-bit domain Locator Block (`fc00:0000`) and 64 bits of trailing zeros! That repetition creates two problems in production:

1. **Maximum Transmission Unit (MTU) erosion:** 100+ bytes of outer headers shrink the payload left for customer frames and force fragmentation or lower Transmission Control Protocol (TCP) Maximum Segment Size (MSS).
2. **Hardware parser limits:** merchant-silicon Application-Specific Integrated Circuits (ASICs) inspect only a fixed header depth (often 128–192 bytes) to hash flows for Equal-Cost Multi-Path (ECMP) routing and enforce Access Control Lists (ACLs). A deep uncompressed SRH pushes the inner TCP or User Datagram Protocol (UDP) ports past the parser window, breaking load balancing and firewall matching.

## Packing six instructions into one address: F3216

RFC 9800 (**Compressed SRv6 Segment List Encoding**) removes the repetition by packing multiple short **Compressed SIDs (C-SIDs)** — commonly called **micro-SIDs (uSIDs)** — into one standard 128-bit IPv6 address called a **C-SID container** (or **uSID carrier**).

The most widely deployed layout is **Format 32-bit Block / 16-bit uSID (F3216)**:

```mermaid
block-beta
  columns 7
  B["Block (32 b)<br/>fc00:0000"]:1
  U1["Slot 1 (16 b)<br/>0002 (r2)"]:1
  U2["Slot 2 (16 b)<br/>0003 (r3)"]:1
  U3["Slot 3 (16 b)<br/>0005 (r5)"]:1
  U4["Slot 4 (16 b)<br/>fe06 (uDT6)"]:1
  U5["Slot 5<br/>0000"]:1
  U6["Slot 6<br/>0000"]:1
```

The 32-bit Locator Block (`fc00:0000`) appears **once**, leaving 96 bits for up to **six** 16-bit uSID slots (`6 × 16 = 96`). In standard IPv6 notation, that entire four-instruction program — "go to `r2`, then `r3`, then `r5`, then decapsulate into table `main`" — is one ordinary IPv6 address: **`fc00:0:2:3:5:fe06::`**.

Because the entire program fits inside one 128-bit address, the headend uses **reduced encapsulation (`H.Encaps.Red`, RFC 8986 §5.2)** and transmits **no SRH at all**: just a 40-byte outer IPv6 header (`Next Header = 41` for IPv6 or `4` for IPv4) wrapping the inner packet.

## Shift-and-forward: the NEXT-C-SID algorithm (RFC 9800 §4.1)

RFC 9800 standardizes two compression flavors:

- **NEXT Compressed SID (NEXT-C-SID, uSID):** each router consumes its own 16-bit uSID from Slot 1, shifts the remaining 80 bits left by 16 bits, and zero-fills Slot 6. It requires **no SRH** for up to six uSIDs and is what Linux and FRRouting (FRR) implement.
- **REPLACE Compressed SID (REPLACE-C-SID):** keeps a pointer in the SRH and overwrites a single 16-bit slot in the IPv6 destination address without shifting. It always needs an SRH even for short lists.

Trace **`fc00:0:2:3:5:fe06::`** across `r1 → r2 → r3 → r5` under NEXT-C-SID. Every router advertises its `/48` locator (`fc00:0:2::/48` on `r2`) in Intermediate System to Intermediate System (IS-IS) with the **micro-Node (`uN`)** behavior (`End` with the NEXT-C-SID flavor):

```mermaid
sequenceDiagram
  participant h1
  participant r1 as r1 (transit)
  participant r2 as r2 (uN /48)
  participant r3 as r3 (uN /48)
  participant r5 as r5 (uDT6 /64)
  h1->>r1: dst = fc00:0:2:3:5:fe06:: (no SRH)
  Note over r1: LPM fc00:0:2::/48 → forward to r2
  r1->>r2: dst = fc00:0:2:3:5:fe06::
  Note over r2: uN shift left 16 b → fc00:0:3:5:fe06::
  r2->>r3: dst = fc00:0:3:5:fe06::
  Note over r3: uN shift left 16 b → fc00:0:5:fe06::
  r3->>r5: dst = fc00:0:5:fe06::
  Note over r5: /64 uDT6 beats /48 uN → decap to h2
```

Think of a uSID carrier like a stack of sticky notes pasted onto the front of an envelope: each router peels off the top note (`0002`, then `0003`), exposing the next router's address underneath, and forwards the envelope using ordinary IPv6 Longest-Prefix Match (LPM). Notice two critical details:

1. **Why `uN` is a `/48` route, not a `/128`:** in classic SRv6, `r2`'s local `End` SID is an exact `/128` (`fc00:0:2::/128`). In uSID, the bottom 80 bits of an arriving packet carry the *remaining* uSIDs (`:3:5:fe06::`), which vary from packet to packet. Only a `/48` local route (`fc00:0:2::/48`) matches every carrier whose Slot 1 is `0002`.
2. **Legacy IPv6 routers work unmodified:** `r1` is not in the uSID list, so it matches `fc00:0:2::/48` in its plain IPv6 Forwarding Information Base (FIB) and forwards to `r2` without ever knowing the address is a compressed program.

## How /64 local functions beat /48 uN, and Global vs Local ID Blocks

When `fc00:0:5:fe06::` arrives at `r5`, two routes on `r5` overlap it:

- `fc00:0:5::/48` — `r5`'s `uN` shift-and-forward route;
- **`fc00:0:5:fe06::/64`** — `r5`'s **`uDT6`** decapsulation route.

By standard IPv6 LPM, `/64` beats `/48`. Instead of shifting `fe06` into Slot 1 (which would produce `fc00:0:fe06::` and drop), `r5` executes `uDT6`: it strips the 40-byte outer IPv6 header and looks up the inner IPv6 destination in the target Virtual Routing and Forwarding (VRF) or `main` table.

To prevent local function IDs from ever colliding with router node IDs inside the same `/32` block, F3216 splits the 16-bit uSID space into two ranges:

- **Global ID Block (GIB, `0x0001–0xDFFF`):** globally unique node `uN` IDs across the domain (up to 57,343 routers in one block, such as `0001`–`0005`).
- **Local ID Block (LIB, `0xE000–0xFFFF`):** node-local functions such as `uA` (micro-adjacency), dynamic Border Gateway Protocol (BGP) `uDT4`/`uDT6`/`uDT46` service SIDs (`0xE000–0xFDFF`), and explicit static SIDs (`0xFE00–0xFFFF`, such as `fe06`).

## Paths longer than six uSIDs: multi-carrier chaining

What if a TE path needs **8** micro-SIDs — more than the 6 slots in one F3216 carrier? The headend places **two** 128-bit carriers inside an SRH (`Last Entry = 1`, `Segments Left = 1`): Carrier 1 holds uSIDs 1–6 and Carrier 2 holds uSIDs 7–8.

At each of hops 1–5, `uN` sees non-zero bits in Slots 2–6 (`bits 48–127 != 0`), so it simply shifts left and forwards without touching the SRH. At hop 6, after shifting, Slots 2–6 are **all zeros** (**End-of-Container**). Seeing all zeros in bits 48–127 tells the router that Carrier 1 is empty, so it falls back to classic `End` behavior: it decrements `Segments Left` (`1 → 0`), copies Carrier 2 (`Segment List[0]`) into the IPv6 destination address, and forwards to hop 7.

## What goes wrong and how you'd see it

- **Missing `/64` local decapsulation SID on the egress router:** the packet arrives at `r5` as `fc00:0:5:fe06::`, matches `fc00:0:5::/48` (`uN`) instead, shifts to `fc00:0:fe06::`, finds no route for `fc00:0:fe06::/48`, and drops.
- **Using standard `H.Encaps` instead of `H.Encaps.Red`:** even with a single uSID carrier, standard `H.Encaps` still appends a 24-byte SRH (`Next Header = 43`), throwing away part of the header savings.
- **GIB/LIB collision:** assigning a node ID from the LIB range (`fe06`) to a router in the same `/32` block causes `fc00:0:fe06::/48` to be routable, so a misconfigured `uDT6` would silently forward packets to the wrong router instead of dropping them.
- **Blind perimeter firewalls:** because a single-carrier uSID packet has **no SRH** (`ip6 proto 41` or `4`, never `ip6 proto 43`), border filters that only block IPv6 Routing Header Type 4 let external attackers inject arbitrary 6-hop uSID paths into your core. Perimeter Access Control Lists (ACLs) must drop all traffic targeting the entire uSID block (`fc00:0::/32` or `5f00::/16`).

## Check your understanding

1. A 3-hop TE path uses classic `H.Encaps` versus F3216 uSID with `H.Encaps.Red`. How many bytes of outer header does each add, and how many bytes does uSID save?

   <details class="deeper"><summary>Answer</summary>

   Classic `H.Encaps` adds `40 + 8 + 3 × 16 = 96` bytes. F3216 uSID with `H.Encaps.Red` fits all 3 hops plus the decap function in one 128-bit address with no SRH, adding only 40 bytes — saving **56 bytes** per packet.

   </details>

2. Why must `r2`'s `uN` route in the forwarding table be a `/48` (`fc00:0:2::/48`) rather than a `/128`?

   <details class="deeper"><summary>Answer</summary>

   Because bits 48–127 of an arriving uSID carrier hold the remaining downstream uSIDs (such as `:3:5:fe06::`), which change per path. A `/128` would never match; a `/48` matches any carrier whose active Slot 1 is `0002`.

   </details>

3. When `fc00:0:5:fe06::` arrives at `r5`, why does `r5` decapsulate the packet instead of shifting `fe06` into Slot 1?

   <details class="deeper"><summary>Answer</summary>

   `r5` has a more-specific `/64` route (`fc00:0:5:fe06::/64`) programmed as `uDT6`. By IPv6 longest-prefix match, `/64` beats `r5`'s `/48` `uN` route, so `r5` decapsulates instead of shifting.

   </details>

4. Why is blocking `Next Header = 43` (Routing Header) at the network edge no longer sufficient once uSIDs are deployed?

   <details class="deeper"><summary>Answer</summary>

   A single-carrier uSID path up to 6 hops carries no SRH at all — its outer IPv6 `Next Header` is `41` or `4`. An attacker can still source-route across your core unless the border blocks the entire uSID Locator Block (`fc00:0::/32` or `5f00::/16`).

   </details>

## Where you'll see this

- `srv6-usid-f3216-locator`: configuring F3216 locators, IS-IS advertisement, and `/48` `uN` shift-and-forward routes.
- `srv6-usid-udt6-decap`: installing a `/64` `uDT6` static micro-SID on `r5` to override `/48` `uN`.
- `srv6-usid-shift-and-forward`: watching `fc00:0:2:3:5:fe06::` shift left on the wire across `r2` and `r3` with zero SRH bytes.
