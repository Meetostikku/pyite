# Shift-and-forward on the wire: zero SRH, 56 bytes saved

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story, and `srv6-reading-usid-compression` the story of micro-SIDs (uSIDs), many short instructions
packed into one address. The first two labs of this series, `srv6-usid-f3216-locator` and
`srv6-usid-udt6-decap`, programmed the routers. No traffic has used a micro-SID yet.

**The problem this lab solves.** Written as classic SIDs, a path of three hops and a final
decapsulation adds 96 bytes to every packet, most of them for the Segment Routing Header (SRH). The
point of micro-SIDs is to make that header unnecessary. Packing alone doesn't do it, though: the
headend also has to leave out the copy of the first SID that plain encapsulation writes into the
header.

**Where it came from.** The two savings come from different standards. Reduced encapsulation was
defined for full-length SIDs in Request for Comments (RFC) 8986, and compression in RFC 9800.
"Reduced encapsulation (`H.Encaps.Red`) and 56-byte savings" below shows how they combine, and how
Linux got each one.

**Where this lab fits.** This is the last of three labs in the `srv6-usid` series: `h1` sends
traffic over the north path in a single carrier, and you watch the address shift on the wire. After
it comes `srv6-troubleshooting`, the module's troubleshooting lab.

## Before you start

- `srv6-usid-udt6-decap`: Format 32-bit Block / 16-bit uSID (F3216) `uN` routes on `r1`–`r5`, and the static `uDT6` decapsulation Segment Identifier (SID) `fc00:0:5:fe06::/64` on `r5` (in the name, DT means decapsulation followed by a table lookup).
- From the labs before it: a carrier is one IPv6 address that holds the shared block and up to six uSIDs, and a uN route shifts a router's own uSID out of that address.

## Scenario

All five routers now run F3216 micro-SIDs (uSIDs) with the NEXT Compressed SID (NEXT-C-SID) flavor. `r5` has its `/64` `uDT6` decapsulation SID (`fc00:0:5:fe06::/64`) ready. Traffic from `h1` to `h2` still follows the cheaper south path through `r4`.

In this lab you steer `h1 → h2` across all three north hops (`r2 → r3 → r5`). The whole path fits in a **single 128-bit Internet Protocol version 6 (IPv6) destination address, with no Segment Routing Header (SRH)**. Then you watch the destination address shift left on the wire.

| Node | Role | Incoming outer destination | Action |
|------|------|----------------------------|--------|
| `h1` | Site A headend (wraps the packet and writes the path) | `2001:db8:2::10` (inner) | `encap.red` → `fc00:0:2:3:5:fe06::` |
| `r2` | North hop 1 (`uN`) | `fc00:0:2:3:5:fe06::` | shift left 16 b → `fc00:0:3:5:fe06::` |
| `r3` | North hop 2 (`uN`) | `fc00:0:3:5:fe06::` | shift left 16 b → `fc00:0:5:fe06::` |
| `r5` | East edge (`uDT6`) | `fc00:0:5:fe06::` | strip outer IPv6 → deliver to `h2` |

## Concepts for this lab

The previous labs deployed the `/48` `uN` shift-and-forward routes on `r1`–`r5` and a `/64` `uDT6` decapsulation route on `r5`. This lab sends traffic into them. `h1` pushes a policy (a route that says which segments the matching traffic visits) with a single uSID carrier, using reduced encapsulation, and you capture shift-and-forward live on the wire. For the full compression and multi-carrier walkthrough, see `srv6-reading-usid-compression`.

### Reduced encapsulation (`H.Encaps.Red`) and 56-byte savings

**Plain `H.Encaps`.** `H.Encaps` (RFC 8986 §5.1) wraps the packet in a new IPv6 header with its own SRH. The RFC allows leaving the SRH out when there is only one SID and no flags or Type-Length-Value (TLV) fields. But Linux's implementation (`encap seg6 mode encap`) always writes one: 24 bytes for a single SID.

**Reduced `H.Encaps.Red`.** **`H.Encaps.Red`** (RFC 8986 §5.2; Linux `mode encap.red`) puts the first SID only in the outer IPv6 destination address, and leaves it out of the SRH. Here the whole compressed path fits in **one** 128-bit uSID carrier (`fc00:0:2:3:5:fe06::`). So nothing is left for the SRH, and Linux leaves it out entirely. (It would still write one to carry a Hash-based Message Authentication Code (HMAC).) The packet leaves `h1` with a bare **40-byte outer IPv6 header**: `Next Header = 41`, IPv6-in-IPv6 as in RFC 2473.

| Forwarding plane (3 hops + decap) | Outer header bytes | SRH present? |
|---|---|---|
| Classic Segment Routing over IPv6 (SRv6) (`H.Encaps`, 3 SIDs) | 96 bytes (`40 + 8 + 3 × 16`) | Yes (`ip6 proto 43`) |
| F3216 uSID (`H.Encaps.Red`, 1 carrier) | **40 bytes** | **No** (`ip6 proto 41`) |

That saves **56 bytes on every packet**, more than half the encapsulation overhead. It also keeps the inner IPv6 and transport headers 56 bytes closer to the start of the frame. That can matter for hardware that reads only the start of a packet to hash or filter; RFC 8754 §5.5 mentions transit nodes that cannot compute a 5-tuple (addresses, ports and protocol) beyond the SRH.

**What you give up.** An SRH is also a record. With plain encapsulation, the packet still carries its full segment list when it arrives, so any capture shows the planned path. RFC 8754 offers the reduced form for a source that doesn't need the whole list preserved ([RFC 8754 §4.1.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.1.1)).

A single uSID carrier goes further, because each router overwrites its own number. By the time this packet leaves r3, nothing in it says it ever passed r2. To reconstruct a path you need captures at several points, or the policy on the headend. In this lab, comparing the captures at r2 and r3 does that job.

**Not a uSID feature.** The reduced form was defined for full-length SIDs in RFC 8986, and Linux got it as a separate patch (see the fold below). Reduced encapsulation and compression save different things. Reduced encapsulation drops the copy of the first SID, and compression makes six instructions count as one SID. Only together do they make the SRH disappear on a path like this one.

<details class="deeper"><summary>Going deeper: two Linux patches, six weeks apart</summary>

Linux got the reduced form in July 2022, about six weeks before the shift itself, which came in September 2022 ([kernel commit for the reduced form](https://github.com/torvalds/linux/commit/b07c8cdbe918aa17da864da9a89b22afaed0393e); [commit for the shift](https://github.com/torvalds/linux/commit/848f3c0d47694924536e2894cb349613201321c6)).

</details>

Step through the three ways h1 could encapsulate the same Echo Request.

```show
title: H.Encaps versus H.Encaps.Red on h1
text: Step through the outer headers h1 builds for one ping to h2, with classic SIDs, with one carrier in plain H.Encaps, and with one carrier in H.Encaps.Red.
tables:
  "Outer bytes h1 adds":
    columns: [mode, SRH, total]
    rows: []
simulate:
  - caption: Classic SRv6 with plain H.Encaps. Three full SIDs need an SRH of 8 + 3 × 16 bytes, so the packet carries 96 bytes of extra header.
    tables: {"Outer bytes h1 adds": {set: [[classic H.Encaps, "56", "96"]]}}
    send: [{path: [h1, r1], label: "IPv6 + SRH (3 SIDs)", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:2::", Next Header: 43 (Routing), Segments Left: 2, Overhead: 96 bytes}, tag: [Next Header, Overhead]}]
  - caption: One uSID carrier with plain H.Encaps (mode encap). An SRH is still written, holding just the carrier, which wastes 24 bytes.
    tables: {"Outer bytes h1 adds": {set: [[uSID H.Encaps, "24", "64"]]}}
    send: [{path: [h1, r1], label: "IPv6 + SRH (1 carrier)", color: "#f08c00", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:2:3:5:fe06::", Next Header: 43 (Routing), Segments Left: 0, Overhead: 64 bytes}, tag: [Next Header, Overhead]}]
  - caption: One uSID carrier with H.Encaps.Red (mode encap.red). The carrier goes only in the destination address, no SRH is written, and Next Header is 41 (IPv6).
    tables: {"Outer bytes h1 adds": {set: [[uSID H.Encaps.Red, none, "40"]]}}
    send: [{path: [h1, r1], label: "IPv6 only", color: "#2b8a3e", pdu: {proto: IPv6 outer, Src: "2001:db8:1::10", Dst: "fc00:0:2:3:5:fe06::", Next Header: 41 (IPv6), Overhead: 40 bytes}, tag: [Next Header, Overhead]}]
```

### Hop-by-hop shift-and-forward and multi-carrier chaining

Follow one Echo Request across the backbone:

1. `h1` wraps `2001:db8:1::10 → 2001:db8:2::10` in the outer destination `fc00:0:2:3:5:fe06::`.
2. `r1` is not in the carrier. It simply matches `fc00:0:2::/48` and forwards to `r2`.
3. `r2` matches its `/48` `uN` route. It copies the bits after its own uSID (bits 48–127) 16 bits to the left and zero-fills the last 16 bits. That gives **`fc00:0:3:5:fe06::`**. It decrements the Hop Limit and forwards to `r3`.
4. `r3` repeats the 16-bit shift, giving **`fc00:0:5:fe06::`**, and forwards to `r5`.
5. `r5` matches `fc00:0:5:fe06::/64` (`uDT6`). It strips the 40-byte outer header and delivers the untouched inner packet to `h2`.

<details class="deeper"><summary>Going deeper: the carrier at r2, bit by bit (RFC 9800 §4.1.1)</summary>

RFC 9800 calls the uSID carrier a *compressed SID container*. It is an ordinary 128-bit IPv6 address with three parts:

- the Locator-Block, shared by every router;
- the active uSID (the Locator-Node and Function);
- an Argument holding the rest of the path.

With F3216 the Locator-Block is 32 bits and each uSID is 16 bits, so the Argument is `128 − 32 − 16 = 80` bits. That is room for `floor((128 − 32) / 16) = 6` uSIDs per carrier, counting the active one.

```figure
type: header
title: "The destination address r2 receives, fc00:0:2:3:5:fe06::"
note: "Container layout from RFC 9800 §4.1 (NEXT-C-SID flavor), with F3216 lengths; values from this lab's tcpdump on r2."
fields:
  - {name: Locator-Block, bits: 32, value: "fc00:0000", about: "32 bits: the same for every router in this SRv6 domain"}
  - {name: Active uSID (Locator-Node and Function), short: Active uSID, bits: 16, value: "0002", highlight: true, about: "r2's uN: the /48 route fc00:0:2::/48 matches here"}
  - {name: Argument, bits: 80, value: "0003 0005 fe06 0000 0000", about: "the rest of the path, in the order it will be used; zeros pad the end"}
```

What `r2` does with it follows the RFC's pseudocode for End with the NEXT-C-SID flavor, lines `N01` to `N08`:

1. **`N01`:** the Argument (bits 48–127) is `0003 0005 fe06 0000 0000`, not zero, so there is a next uSID in this carrier.
2. **`N02`–`N03`:** if the Hop Limit were 1 or less, `r2` would discard the packet and send an Internet Control Message Protocol (ICMP) Time Exceeded to the outer source, `h1`. It is the same expiry a `traceroute` provokes.
3. **`N05`–`N06`:** copy the 80-bit Argument into bits 32–111, right after the Locator-Block, and set bits 112–127 to zero. `0002` is overwritten, everything moves left by one uSID, and the address becomes `fc00:0000:0003:0005:fe06:0000:0000:0000`, written `fc00:0:3:5:fe06::`.
4. **`N07`–`N08`:** decrement the Hop Limit and look the new destination up in the IPv6 Forwarding Information Base (FIB). `fc00:0:3::/48` points to `r3`.

When the Argument is zero, the carrier is used up. That is the End-of-Container case below, and only then does the router read the SRH. While the Argument is non-zero, `Segments Left` in any SRH stays as it is (the RFC's note under `N09`). The RFC also requires every implementation to support exactly this 32-bit block and 16-bit uSID combination. Other lengths are optional.

At `r5` the shifts have left `fc00:0:5:fe06::`. Both `fc00:0:5::/48` (`r5`'s uN) and `fc00:0:5:fe06::/64` (its uDT6) match, and longest-prefix match picks the `/64`. So `fe06` is read as `r5`'s decapsulation function, not as one more node to shift to.

**What an error message can still tell you.** An ICMP error carries a copy of the packet that caused it. Here the copy's destination is whatever was left of the program at that moment, so on its own it looks like a stranger's packet. RFC 9800 gives the headend a way back: apply the known behavior of each SID to the copy, again and again, until the next step would be to open the payload ([RFC 9800 §9.4](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.4)). The headend wrote the list, so it can do that. A monitoring tool that didn't write it can't, unless it knows the SIDs too.

**Why the inner packet survives.** Transmission Control Protocol (TCP) and ICMP version 6 (ICMPv6) checksums cover the IPv6 destination address. Rewriting an address in flight would normally break them. It doesn't here, because only the *outer* address is shifted, and the ping's checksum was computed over the inner addresses. If h1 had put its ping directly behind the carrier, with no inner header, it would have had to compute the checksum with the address the ultimate destination will receive ([RFC 9800 §6.5](https://www.rfc-editor.org/rfc/rfc9800.html#section-6.5)).

</details>

**More than 6 uSIDs.** What if a Traffic Engineering (TE) path needs **more than 6** micro-SIDs? The headend puts Carrier 1 in the outer IPv6 destination. It puts Carrier 2, and any further carriers, inside an SRH. The router that owns Carrier 1's last uSID receives an address with only zeros after its own uSID: the **end of the container** (End-of-Container in the cards). With nothing to shift, it runs plain `End` (RFC 9800 §4.1). It decrements `Segments Left` and copies Carrier 2 into the destination address. Routers before it never read the SRH.

Each carrier is a complete address with its own copy of the block, so the second one costs 16 bytes, plus 8 for the SRH that now has to exist. RFC 9800 treats the containers as independent of each other ([RFC 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1)).

So compression has a step in it: on this layout the sixth instruction is free and the seventh costs 24 bytes. If a path sits just over the edge, ask whether every waypoint is needed. A stop on the way that the shortest path would have used anyway adds nothing.

Step through two carriers on this lab's north path. The path is short enough for one carrier, so the split here is made up to show the handover.

```show
title: End-of-Container hands over to carrier 2
text: Step through carrier 1 (fc00:0:2:3::) in the destination address and carrier 2 (fc00:0:5:fe06::) waiting in the SRH.
tables:
  "Outer header":
    columns: [field, value]
    rows:
      - [destination, "fc00:0:2:3::"]
      - [Segments Left, "1"]
      - ["List [0]", "fc00:0:5:fe06::"]
simulate:
  - caption: h1 puts carrier 1 in the destination and carrier 2 in an SRH with Segments Left 1. r1 forwards on fc00:0:2::/48 as usual.
    send: [{path: [h1, r1, r2], label: "fc00:0:2:3::", color: "#2b8a3e", pdu: {proto: IPv6 + SRH, Dst: "fc00:0:2:3::", Segments Left: 1, "List [0]": "fc00:0:5:fe06::"}, tag: [Dst, Segments Left]}]
  - caption: r2 finds 0003 after its own uSID, so it shifts and forwards. It never reads the SRH.
    tables: {"Outer header": {set: [[destination, "fc00:0:3::"]]}}
    send: [{path: [r2, r3], label: "fc00:0:3::", color: "#2b8a3e", pdu: {proto: IPv6 + SRH, Dst: "fc00:0:3::", Segments Left: 1}, new: [Dst], tag: [Dst, Segments Left]}]
  - caption: At r3 every slot after 0003 is zero, which is End-of-Container. r3 acts as plain End, sets Segments Left to 0 and copies carrier 2 into the destination address.
    tables: {"Outer header": {set: [[destination, "fc00:0:5:fe06::"], [Segments Left, "0"]]}}
    send: [{path: [r3, r5], label: "fc00:0:5:fe06::", color: "#1971c2", pdu: {proto: IPv6 + SRH, Dst: "fc00:0:5:fe06::", Segments Left: 0}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}]
  - caption: r5's /64 uDT6 route matches and r5 removes the outer header and the SRH, then delivers the inner packet to h2.
    send: [{path: [r5, h2], label: "2001:db8:2::10", color: "#1971c2"}]
```

## Three hops and a service decap in 40 bytes

<details class="deeper"><summary>Going deeper: why encap.red instead of nf-srv6 encap</summary>

`nf-srv6 encap` uses Linux `mode encap` (`H.Encaps`), which always inserts a 24-byte SRH even for a 1-SID policy. Calling `ip -6 route replace ... encap seg6 mode encap.red` omits the SRH for single-carrier uSID lists, showing the full 56-byte header savings on the wire.

In the kernel (`seg6_do_srh_encap_red()` in `net/ipv6/seg6_iptunnel.c`), the reduced mode works like this: with more than one segment it builds the SRH minus the first SID; with exactly one segment it skips the SRH unless an HMAC is configured. In both modes the outer source address is the namespace-wide `ip sr tunsrc` address or, if none is set, one chosen by normal source-address selection (`ip-route(8)` covers the mode; [ip-sr(8)](https://man7.org/linux/man-pages/man8/ip-sr.8.html) covers the tunnel source, whose default is an address of the egress interface).

**Load balancing without reading deep.** RFC 8754 §5.5 says an SR source node MUST set the outer IPv6 **Flow Label** from the inner packet when it encapsulates traffic from outside the domain, and SHOULD set one for traffic inside it, so core routers can spread flows across equal-cost paths by hashing the outer header alone. Linux controls this with the `net.ipv6.seg6_flowlabel` sysctl: the default 0 copies the inner IPv6 flow label (and uses 0 for IPv4 payloads), 1 computes a hash of the inner flow, and -1 sets it to zero (`seg6-sysctl` documentation).

That default has a side effect worth knowing. If the inner packets arrive with a Flow Label of 0, the outer ones get 0 too, and IPv4 packets always do. A core that hashes on the outer header then has only the two outer addresses to tell flows apart. All flows on one policy share those.

</details>

**Predict.** One Internet Control Message Protocol for IPv6 (ICMPv6) Echo Request travels `r1 → r2 → r3 → r5`. On `r2`, `tcpdump` prints it twice, in on `eth1` and out on `eth2`, each time with an outer and an inner source and destination. Which of those four addresses will differ between the two lines? And which way will `h2`'s Echo Reply travel back to `h1`: north or south?

**Task 1.** On `h1`, install the reduced-encapsulation uSID policy steering `2001:db8:2::10/128` into carrier `fc00:0:2:3:5:fe06::` and verify reachability.

```bash on:h1
ip -6 route replace 2001:db8:2::10/128 encap seg6 mode encap.red segs fc00:0:2:3:5:fe06:: dev eth1
ip -6 route show 2001:db8:2::10
ping -6 -c3 -W1 2001:db8:2::10
```

```vendors
ios-xr:
  cmd: |
    segment-routing traffic-eng
     segment-list NORTH-USID
      srv6
       index 10 sid fc00:0:2:3:5:fe06::
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

Watch shift-and-forward live on `r2` and `r3` while running **Steady ping h1 → h2 (15 s, uSID capture)** in **Tests**:

```bash on:r2
tcpdump -ni any -c 2 ip6 proto 41
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:2:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
eth2 Out IP6 2001:db8:1::10 > fc00:0:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
```

```bash on:r3
tcpdump -ni any -c 2 ip6 proto 41
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
eth2 Out IP6 2001:db8:1::10 > fc00:0:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
```

### Reading the `tcpdump` lines

`H.Encaps.Red` leaves the SRH out, so `tcpdump ip6 proto 43` prints nothing. Filtering on `ip6 proto 41` captures the bare IPv6-in-IPv6 tunnel directly. On `r2`, compare `eth1 In` (`> fc00:0:2:3:5:fe06::`) with `eth2 Out` (`> fc00:0:3:5:fe06::`): that is the 16-bit left shift, live.

Notice what does *not* change across `r2` and `r3`. The outer source address (`2001:db8:1::10`) and the entire inner IPv6 header (`2001:db8:1::10 > 2001:db8:2::10`) stay untouched until `r5` strips the outer 40-byte header. And `h2` has no steering policy, so its Echo Reply comes back unsteered, along the cheaper south path (`r5–r4–r1`).

**If the ping had failed.** The capture also tells you where to look, because each router leaves its mark on the address:

- The packet arrives at r2 and doesn't leave: r2 has no shift route, or no route to the next number.
- It reaches r5 correctly shifted, and nothing comes out toward h2: the path is fine, and the decapsulation is the problem.
- It never reaches r2 at all: the carrier starts with a number that isn't r2's, or the policy on h1 didn't match.

Step through the fields `tcpdump` prints at each hop, and the reply's unsteered return.

```show
title: Only the outer destination changes
text: Step through one Echo Request with the outer and inner addresses at each egress interface, then its Echo Reply.
simulate:
  - caption: r2 egress eth2. Only the outer destination changed; the outer source and the whole inner header are as h1 built them.
    send: [{path: [r1, r2, r3], label: "fc00:0:3:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6 in IPv6, Outer Src: "2001:db8:1::10", Outer Dst: "fc00:0:3:5:fe06::", Next Header: 41 (IPv6), Inner Src: "2001:db8:1::10", Inner Dst: "2001:db8:2::10"}, new: [Outer Dst], tag: [Outer Dst]}]
  - caption: r3 egress eth2. Again only the outer destination moved by one uSID.
    send: [{path: [r3, r5], label: "fc00:0:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6 in IPv6, Outer Src: "2001:db8:1::10", Outer Dst: "fc00:0:5:fe06::", Next Header: 41 (IPv6), Inner Src: "2001:db8:1::10", Inner Dst: "2001:db8:2::10"}, new: [Outer Dst], tag: [Outer Dst]}]
  - caption: r5 strips the outer header and h2 receives the original packet.
    send: [{path: [r5, h2], label: "echo request", color: "#1971c2", pdu: {proto: ICMPv6 Echo Request, Src: "2001:db8:1::10", Dst: "2001:db8:2::10"}, tag: [Src, Dst]}]
  - caption: h2 has no steering policy, so its Echo Reply is plain IPv6 and follows the cheaper south path through r4.
    send: [{path: [h2, r5, r4, r1, h1], label: "echo reply (south)", color: "#c2255c", pdu: {proto: ICMPv6 Echo Reply, Src: "2001:db8:2::10", Dst: "2001:db8:1::10"}, tag: [Src, Dst]}]
```

### What happened

Only the outer destination changed. `ip6 proto 43` (SRH) would see **zero packets**: the entire 3-hop north TE path plus the `uDT6` decapsulation fit inside a single 40-byte outer IPv6 header (`Next Header = 41`).

- `r2` shifted `fc00:0:2:3:5:fe06::` left 16 bits, to `fc00:0:3:5:fe06::`.
- `r3` shifted it left 16 bits, to `fc00:0:5:fe06::`.
- `r5` matched `fc00:0:5:fe06::/64` (`uDT6`), stripped the 40-byte outer header and delivered the packet to `h2`.

Compared with classic SRv6, that saves **56 bytes per packet**. The reply went south because steering belongs to one headend and one direction.

Step through the Echo Request you captured, one router at a time, then h2's reply.

```show
title: uSID shift-and-forward across r2, r3 and r5 (zero SRH)
text: Step through the outer destination address shifting left by 16 bits at each router, with no SRH. After Task 1, run Steady ping h1 → h2 (15 s, uSID capture) in Tests and use Live on r2–r3.
live: {link: "r2:eth2", filter: "ip6 proto 41", label: "uSID dst fc00:0:3:5:fe06::", color: "#e8590c"}
simulate:
  - caption: "h1 wraps its Echo Request for h2 in one outer IPv6 header with encap.red. The whole program, r2 then r3 then r5's uDT6, sits in the outer destination address fc00:0:2:3:5:fe06::, and there is no SRH."
    send:
      - {from: h1, to: r1, label: "dst fc00:0:2:3:5:fe06::", color: "#e8590c", pdu: {proto: IPv6 in IPv6, Outer Src: "2001:db8:1::10", Outer Dst: "fc00:0:2:3:5:fe06::", Next Header: 41 (IPv6), Inner Dst: "2001:db8:2::10"}, tag: [Outer Dst]}
  - caption: "r1 is plain transit. The destination address matches r2's /48 uN route, fc00:0:2::/48, so r1 forwards out its egress interface toward r2 unchanged."
    send:
      - {from: r1, to: r2, label: "dst fc00:0:2:3:5:fe06::", color: "#e8590c", pdu: {proto: IPv6 in IPv6, Outer Dst: "fc00:0:2:3:5:fe06::", Next Header: 41 (IPv6)}, tag: [Outer Dst]}
  - caption: "r2 owns uSID 0002. Its uN route shifts the 16-bit uSIDs after the block left by one, so the destination address becomes fc00:0:3:5:fe06::, and r2 forwards out egress interface eth2 by r3's locator."
    send:
      - {from: r2, to: r3, label: "dst fc00:0:3:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6 in IPv6, Outer Dst: "fc00:0:3:5:fe06::", Next Header: 41 (IPv6)}, new: [Outer Dst], tag: [Outer Dst]}
  - caption: "r3 owns the next uSID, 0003, and shifts again. The destination address is now fc00:0:5:fe06::, which leaves r3's egress interface eth2 for r5."
    send:
      - {from: r3, to: r5, label: "dst fc00:0:5:fe06::", color: "#1c7ed6", pdu: {proto: IPv6 in IPv6, Outer Dst: "fc00:0:5:fe06::", Next Header: 41 (IPv6)}, new: [Outer Dst], tag: [Outer Dst]}
  - caption: "On r5, fc00:0:5:fe06:: matches the /64 uDT6 route, longer than the /48 uN route. r5 strips the 40-byte outer header and looks up the inner destination address, 2001:db8:2::10, delivering h2's original packet."
    send:
      - {from: r5, to: h2, label: "inner dst 2001:db8:2::10", color: "#1c7ed6", pdu: {proto: ICMPv6 Echo Request, Src: "2001:db8:1::10", Dst: "2001:db8:2::10"}, tag: [Src, Dst]}
  - caption: "h2 has no steering policy, so its Echo Reply is plain IPv6 and takes the IS-IS shortest path, south through r4."
    send:
      - {path: [h2, r5, r4, r1, h1], label: "Echo reply (south SPF)", color: "#c2255c", pdu: {proto: ICMPv6 Echo Reply, Src: "2001:db8:2::10", Dst: "2001:db8:1::10"}, tag: [Src, Dst]}
```

```quiz
question: "h1 uses `mode encap` instead of `mode encap.red` with the same single carrier. What does `tcpdump ip6 proto 43` on r2 show?"
choices:
  - text: "Packets appear, because plain H.Encaps writes a 24-byte SRH holding the carrier"
    correct: true
    why: "Only the reduced form leaves the SRH out; plain H.Encaps always adds one."
  - text: "Nothing, because uSID never uses an SRH"
    why: "uSID can travel with an SRH; it's encap.red with one carrier that avoids it."
  - text: "Nothing, because r2 removes the SRH before forwarding"
    why: "A uN router shifts the destination address; it doesn't remove the SRH."
```

```quiz
question: "Why does the Echo Reply from h2 cross r4 and not r3 and r2?"
choices:
  - text: "h2 has no uSID policy, so the reply is plain IPv6 and follows the IS-IS shortest path, south through r4"
    correct: true
    why: "Steering is per headend and per direction; only h1 installed a carrier route."
  - text: "r5 reverses the uSID program for the reply"
    why: "SRv6 has no automatic reverse path; the reply is a new packet with its own route lookup."
  - text: "The north path is blocked for replies by the uDT6 SID"
    why: "uDT6 only decapsulates packets addressed to it; it doesn't block anything."
```

```quiz
question: "In a two-carrier path, when does a router copy carrier 2 into the destination address?"
choices:
  - text: "When, after its own uSID, all remaining slots of the current carrier are zero (End-of-Container)"
    correct: true
    why: "It then behaves as plain End: decrement Segments Left and load the next carrier from the SRH."
  - text: "At every hop, as each router reads the SRH"
    why: "Routers in the middle of a carrier only shift; they never look at the SRH."
  - text: "Only at the egress router before decapsulation"
    why: "The handover happens at the router owning the last uSID of carrier 1, which may be anywhere on the path."
```

## Summary

- One uSID carrier in the outer destination address holds the whole north path and the decapsulation, so the packet crosses the core with a 40-byte outer header and no SRH.
- Plain H.Encaps always writes an SRH in Linux. H.Encaps.Red puts the first SID only in the destination address, and with a single carrier nothing is left for the SRH.
- Compared with classic SRv6 on this path, that saves 56 bytes on every packet. It takes both techniques, reduced encapsulation and compression, to make the SRH disappear.
- Your captures on r2 and r3 showed the outer destination moving left by 16 bits at each router. The outer source and the whole inner header stayed the same.
- r1 is not in the carrier and only forwards. r5 matches its /64, strips the outer header and delivers the inner packet to h2.
- The reply came back along the south path, because steering belongs to one headend and one direction.
- A path of more than six uSIDs needs a second carrier in an SRH. The router at the end of the first container copies the next carrier into the destination address.
- The price is the lost record: each router overwrites its own number, so you need captures at several points, or the policy on the headend, to reconstruct the path.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| H.Encaps | Wraps the packet in a new IPv6 header with its own SRH; Linux writes the SRH even for one SID | Reduced encapsulation (H.Encaps.Red) and 56-byte savings |
| H.Encaps.Red | Reduced encapsulation: the first SID goes only in the outer destination address, not in the SRH | Reduced encapsulation (H.Encaps.Red) and 56-byte savings |
| uSID carrier | One 128-bit IPv6 address with the shared block, the active uSID and the rest of the path | Hop-by-hop shift-and-forward and multi-carrier chaining |
| Argument | The 80 bits after the active uSID, which hold the rest of the path | Hop-by-hop shift-and-forward and multi-carrier chaining |
| Shift-and-forward | Copy the bits after a router's own uSID 16 bits to the left, zero-fill the end and forward | Hop-by-hop shift-and-forward and multi-carrier chaining |
| End of the container | Only zeros after a router's own uSID, so it runs plain End | Hop-by-hop shift-and-forward and multi-carrier chaining |
| Segments Left | The SRH field that plain End decrements when it copies in the next carrier | Hop-by-hop shift-and-forward and multi-carrier chaining |
| Flow Label | The outer IPv6 header field that lets core routers spread flows without reading deeper | Three hops and a service decap in 40 bytes |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-shift-and-forward
```

## Security lens

- `encap.red` with a single uSID carrier sends no SRH (`ip6 proto 41` instead of `proto 43`). So monitoring or firewall rules that only inspect `ip6 proto 43` are completely blind to uSID-steered traffic.
- Notice it: `tcpdump -ni any 'ip6 and dst net fc00:0::/32'` captures all uSID traffic regardless of whether an SRH is present.
- Stop it: enforce perimeter filtering on the entire SRv6 locator block (`fc00:0::/32` or `5f00::/16`) rather than relying on IPv6 extension-header filters alone.

## Further consideration

1. Steering here belongs to `h1` alone, so the reply went south. What would `h2` need to send its replies north through `r3` and `r2`? Which uSIDs would its carrier hold, and what is missing on `r1` today?
2. Six 16-bit uSIDs inside a bare 40-byte IPv6 header cost 40 bytes in total. Six 4-byte Multiprotocol Label Switching (MPLS) labels cost 24 bytes, and six uncompressed 128-bit SRv6 SIDs cost 144. At what stack depth does uSID become competitive with MPLS on Maximum Transmission Unit (MTU) and parser cost?

## Reference

- [RFC 9800 §4.1, §4.1.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1.1): NEXT-C-SID container structure, `floor((128 − block) / uSID length)` uSIDs per container, shift-and-forward and its End with NEXT-C-SID pseudocode `N01`–`N08` (Hop Limit decrement), fallback to `End` when the argument is zero, mandatory 32-bit block and 16-bit CSID (compressed SID, written C-SID elsewhere in this lesson) support (Going deeper: the carrier at r2)
- [RFC 8986 §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.2): `H.Encaps` (SRH may be omitted for one segment) and reduced encapsulation `H.Encaps.Red`
- [RFC 8754 §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.5): flow label on the outer header for load balancing
- [ip-route(8)](https://github.com/iproute2/iproute2/blob/main/man/man8/ip-route.8.in): `encap seg6 mode encap | encap.red`, tunnel source address selection
- [Linux `net/ipv6/seg6_iptunnel.c`](https://github.com/torvalds/linux/blob/master/net/ipv6/seg6_iptunnel.c): `seg6_do_srh_encap()` always writes an SRH; `seg6_do_srh_encap_red()` skips it for one segment without HMAC
- [Linux seg6 sysctl documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_flowlabel`
- [RFC 8754 §4.1.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.1.1): the reduced SRH, for a source that doesn't need the whole list preserved
- [RFC 9800 §6.5, §9.4](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.4): checksums over the final destination address; recovering the destination from an ICMP error
- [Linux commit b07c8cdbe918](https://github.com/torvalds/linux/commit/b07c8cdbe918aa17da864da9a89b22afaed0393e), Andrea Mayer, July 2022: H.Encaps.Red support (fold in Reduced encapsulation)
- [Linux commit 848f3c0d4769](https://github.com/torvalds/linux/commit/848f3c0d47694924536e2894cb349613201321c6), Andrea Mayer, September 2022: NEXT-C-SID for End (fold in Reduced encapsulation)
- [ip-sr(8)](https://man7.org/linux/man-pages/man8/ip-sr.8.html): tunnel source address default
