# Inside the SRH: watching Segments Left count down

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. In the first two labs of this series each router carved out its locator
(`srv6-locators-sids-locator`) and flooded it, with its own SIDs, in Intermediate System to
Intermediate System (IS-IS) (`srv6-locators-sids-isis-sids`). No packet has used a SID yet.

**The problem this lab solves.** An IPv6 header has room for one destination address. A path through
several waypoints needs a list, carried in the packet, and a way for each waypoint to find the next
entry. SRv6 carries it in an extension header, the Segment Routing Header (SRH).

**Where it came from.** The SRH is Request for Comments (RFC) 8754, from March 2020. It is a
routing header, and letting the sender choose the route has a bad history in IPv6: the section
"Why a host may do this here, and not on the Internet" tells it, and what the SRH does differently.

**Where this lab fits.** This is the last of three labs in the `srv6-locators-sids` series: a host
steers its packets through two End SIDs, and you watch the header change hop by hop. The
`srv6-host-steering-*` labs come next, where hosts and routers steer traffic in other ways.

## Before you start

- `srv6-locators-sids-isis-sids`: every router floods its SRv6 locator and programs its own `End` instruction (`fc00:0:3::`, `fc00:0:4::`) on `r1`–`r4`.
- The IPv6 header: its destination address, its Next Header field and its Hop Limit.
- How traceroute works: each probe expires one hop further along, and the router there sends back an error.

## Scenario

Every router now advertises its `/48` Segment Routing over IPv6 (SRv6) locator in Intermediate System to Intermediate System (IS-IS) and has its local `End` Segment Identifier (SID) programmed in Linux. Traffic between `h1` and `h2` still follows the cheaper north path through `r2`. In this lab you steer `h1 → h2` onto the south path through `r3` and `r4` and watch the Internet Protocol version 6 (IPv6) Segment Routing Header (SRH) change hop by hop. In the table, m20 means an IS-IS metric of 20.

| Node | Role | Key address / SID | Link to next hop |
|------|------|-------------------|------------------|
| `h1` | Site A host | `2001:db8:1::10/64` | `eth1` → `r1` |
| `r1` | West edge (transit) | `fc00:0:1::/48` | `eth2` → `r3` (m20) |
| `r3` | South transit (`End`) | `fc00:0:3::` | `eth2` `2001:db8:0:4::/127` → `r4` |
| `r4` | East edge (`End`) | `fc00:0:4::` | `eth2` `2001:db8:0:4::1/127` ← `r3`, `eth3` → `h2` |
| `h2` | Site B host | `2001:db8:2::10/64` | `eth1` → `r4` |

## Concepts for this lab

The earlier labs defined `32/16/16/0` locators in Zebra and flooded them in IS-IS. Every router can now reach the remote `/48` locators and run its own `End` SID. This lab puts a multi-hop SRH on the wire. You trace how transit routers, endpoints and the destination host each handle it. For the full field-by-field guide, see `srv6-reading-sids-and-srh`.

### The Segment Routing Header (RFC 8754)

**The problem.** An IPv6 header holds only one destination address. A path through several waypoints needs a list.

**The fix.** RFC 8754 §2 defines the **SRH** as an IPv6 Routing Extension Header. The IPv6 header says one follows with `Next Header = 43`, and the SRH itself says `Routing Type = 4`. Think of it as a stack of boarding passes stapled inside the packet. The IPv6 destination address always holds the *current* leg. The SRH carries the full itinerary in **reverse order**, plus a 1-byte counter called **Segments Left (`SL`)** that points to the active entry.

**What reverse order gives you.** `Segments Left` counts *down* toward `0`. The final destination sits at `Segment List[0]`, and the first hop at `Segment List[Last Entry]`. After decrementing `SL`, a router reads `Segment List[SL]` directly, with no extra pointer arithmetic. RFC 8754 §2 fixes the order but doesn't say why it was chosen (the fold below compares an older header).

<details class="deeper"><summary>Going deeper: the older header counted down too</summary>

The older Type 0 header also counted down, yet listed its addresses in travel order, so routers had
to subtract to find the next one ([RFC 2460 §4.4](https://www.rfc-editor.org/rfc/rfc2460.html#section-4.4)).
It was deprecated in December 2007 ([RFC 5095 §1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1)).

</details>

**What it costs.** The list never gets shorter on the way. Every link carries all 56 bytes of this lab's SRH, including the entries already used. The benefit is that any capture shows the whole plan: where the packet has been, where it is, and what's left.

**The fixed part.** The first 8 bytes of the SRH carry four more fields:

- `Hdr Ext Len`: the SRH length in 8-octet units, not counting the first 8 bytes. `N` SIDs give `2 × N`, and `8 + 16 × N` bytes in total.
- `Last Entry`: the index of the first segment, `N - 1`. It never changes.
- `Flags`.
- `Tag`: an optional 16-bit value for grouping packets of one class.

One bit of the flags has a meaning: the O-flag, which asks endpoints to report on the packet for monitoring ([RFC 9259 §2.1](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.1)). Nothing in this lab sets it.

<details class="deeper"><summary>Going deeper: when the O-flag got its meaning</summary>

The SRH's O-flag has had its meaning since 2022
([RFC 9259 §2.1](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.1)).

</details>

```figure
type: header
title: Segment Routing Header as h1 sends it, three segments
note: "Layout from RFC 8754 §2."
fields:
  - {name: Next Header, bits: 8, value: 58, about: "58 means an Internet Control Message Protocol for IPv6 (ICMPv6) message follows"}
  - {name: Hdr Ext Len, short: HEL, bits: 8, value: 6, about: "SRH length in 8-byte units, not counting the first 8 bytes"}
  - {name: Routing Type, bits: 8, value: 4, about: "4 means Segment Routing Header"}
  - {name: Segments Left, short: SL, bits: 8, value: 2, highlight: true, about: "Index of the active segment; counts down 2, 1, 0"}
  - {name: Last Entry, bits: 8, value: 2, about: "Index of the last list entry, which holds the path's first segment"}
  - {name: Flags, bits: 8, value: 0, about: "One flag is defined, the O-flag (RFC 9259); the other bits are unused, sent as 0 and ignored on receipt"}
  - {name: Tag, bits: 16, value: 0, about: "Optional label grouping packets that share a property"}
  - {name: "Segment List [0]", bits: 128, value: "2001:db8:2::10", about: "Final destination, h2"}
  - {name: "Segment List [1]", bits: 128, value: "fc00:0:4::", about: "r4 End segment"}
  - {name: "Segment List [2]", bits: 128, value: "fc00:0:3::", about: "r3 End segment, the first one used"}
```

Key fields you will read in `tcpdump` (`RT6 (...)`):

| `tcpdump` field | Meaning | Value on `r1–r3` here |
|---|---|---|
| `len=6` | `Hdr Ext Len`: SRH length in 8-octet units excluding the first 8 bytes (`2 × 3` SIDs = 6 → 56 bytes total) | `6` |
| `type=4` | `Routing Type`: `4` identifies SRv6 (Type 0 was deprecated by RFC 5095) | `4` |
| `segleft=2` | `Segments Left`: index of the active segment, counting down `2 → 1 → 0` | `2` entering `r3`, `1` leaving `r3` |
| `last-entry=2` | `Last Entry`: zero-based index of the *first* segment in the path (`3 - 1 = 2`) | `2` (never changes) |
| `[0]`, `[1]`, `[2]` | Reversed `Segment List[]`: `[0]` is `h2`, `[1]` is `r4`, `[2]` is `r3` | `[0]2001:db8:2::10`, `[1]fc00:0:4::`, `[2]fc00:0:3::` |

### Transit, endpoint, and final-host rules

Say `h1` sends a packet to `2001:db8:2::10` with the inline SRH `[fc00:0:3::, fc00:0:4::]`. It writes `Segment List[2] = fc00:0:3::`, `Segment List[1] = fc00:0:4::` and `Segment List[0] = 2001:db8:2::10`. It sets `SL = 2` and `Last Entry = 2`, and copies `fc00:0:3::` into the IPv6 destination address. Three different roles then handle the packet.

**Transit routers ignore the SRH (RFC 8754 §4.2).** `r1` is not in the segment list. It sees that `fc00:0:3::` is not one of its own SIDs. It matches `fc00:0:3::/48` in its IPv6 Forwarding Information Base (FIB) and forwards the packet south to `r3`. It never parses the Routing Header.

That isn't just laziness, it's a rule. Only the node named in the destination address may look inside a routing header ([RFC 8754 §4.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.2)). It's what lets SRv6 cross routers that have never heard of it. It also means a transit router can't warn you about a bad segment list. The error comes from the first *endpoint* that reads it.

**Endpoint routers advance the pointer (RFC 8986 §4.1).** On `r3`, the destination `fc00:0:3::` matches a local `End` SID (`seg6local action End`). Because `SL > 0`, `r3` decrements `SL` (`2 → 1`). It copies `Segment List[1]` (`fc00:0:4::`) into the IPv6 destination address, looks up `fc00:0:4::/48` and forwards to `r4`. `r4` runs the same `End` steps: `SL` goes `1 → 0`, the destination becomes `2001:db8:2::10`, and `r4` delivers the packet to `h2`.

What if a plain `End` SID receives a packet with `SL = 0`? RFC 8986 §4.1 then stops processing the SRH and hands the next header to the router itself. §4.1.1 accepts only the types that local configuration allows, typically Internet Control Message Protocol for IPv6 (ICMPv6), so the SID can be pinged. Anything else gets an ICMPv6 Parameter Problem, code 4.

The Linux routers here behave differently: their End action drops every packet that arrives with nothing left in the list ([ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html)). So don't read a failed ping to a SID as a dead router.

**Final hosts ignore `Segments Left = 0` (RFC 8200 §4.4).** Any standard IPv6 host skips a Routing Header whose `Segments Left` is `0`. It hands the ICMPv6 Echo Request inside to its own stack.

Linux adds a condition of its own. In the [6.8 source](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c), a host drops any packet for its own address that carries an SRH, even a used-up one, unless its seg6_enabled setting is on. The lab images turn it on, so you won't see that here. On an ordinary Linux server you might: the request arrives in a capture and no reply ever leaves.

Which way the reply travels is the **Predict** below.

In production, **Penultimate Segment Pop (PSP)** (RFC 8986 §4.16.1) lets the next-to-last endpoint strip the SRH before forwarding. Here that is `r4`, where `SL` drops `1 → 0`. Internal SIDs then never reach customer hosts.

RFC 8986 has a different reason in mind: the last router has fewer bytes to parse and remove, and its forwarding chip can more easily reach the headers behind ([§4.16.1.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.3)). The price is that a capture on the last link no longer shows the path. For learning, leaving the header on is an advantage, and that's what this lab does.

### Why a host may do this here, and not on the Internet

Letting a sender choose the route is an old idea with a bad history. IPv6's first version of it, the Type 0 Routing Header, let one packet bounce between two routers many times over, and the traffic loaded the whole path between them. It was deprecated for that reason ([RFC 5095 §1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1)).

The SRH in this lab could be abused the same way. What makes it acceptable is the boundary around it. RFC 8754 treats everyone outside the SR domain as untrusted and wants packets for the domain's SIDs dropped at the edge. A host *inside* may write its own SRH, and that's the role h1 plays here. An operator who doesn't fully trust such a host can have the first switch check a keyed hash of the list, the Hashed Message Authentication Code (HMAC) ([§5.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.2)).

## How the Segment Routing Header steers a packet

Left alone, IS-IS sends `h1`'s traffic north through `r2`, the cheaper path. To use the south path, `h1` names the waypoints itself. It steers its packets for `h2` (`2001:db8:2::10`) through `[fc00:0:3::, fc00:0:4::]`: `r3`'s End SID, then `r4`'s.

**Predict.** After `h1` steers outbound packets through `[fc00:0:3::, fc00:0:4::]`, which path will the **Echo Reply** from `h2` back to `h1` take — north via `r2`, or south via `r3`? Why?

Once you have your answer, trace the packet before configuring `h1`: the destination address changes at each End SID while Segments Left counts down.

```show
title: SRH forwarding across r3 (End) and r4 (End) with SL countdown
text: Step through the destination address (DA) changing and Segments Left (SL) counting down 2 → 1 → 0 along the south path. After Task 1, run Steady ping h1 → h2 (20 s, SRH capture) in Tests and use Live to watch real SRH packets on r3–r4.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "SRH (SL=1)", color: "#e8590c"}
simulate:
  - caption: "h1 builds the SRH with three entries, h2's address at the bottom and r3's End SID on top. It puts the first segment, fc00:0:3::, in the destination address with Segments Left 2."
    send:
      - {from: h1, to: r1, label: "DA=fc00:0:3:: SL=2", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Segments Left: 2, Segment List: "fc00:0:3::, fc00:0:4::, h2"}, tag: [Dst, Segments Left]}
  - caption: "r1 is plain transit. fc00:0:3:: matches r3's locator, fc00:0:3::/48, so r1 forwards out eth2 without reading the SRH."
    send:
      - {from: r1, to: r3, label: "DA=fc00:0:3:: SL=2", color: "#e8590c", pdu: {proto: IPv6 + SRH, Dst: "fc00:0:3::", Segments Left: 2}, tag: [Dst, Segments Left]}
  - caption: "The destination is r3's own End SID. r3 lowers Segments Left to 1, copies the next segment, fc00:0:4::, into the destination address and forwards out eth2."
    send:
      - {from: r3, to: r4, label: "DA=fc00:0:4:: SL=1", color: "#2b8a3e", pdu: {proto: IPv6 + SRH, Dst: "fc00:0:4::", Segments Left: 1}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}
  - caption: "r4 runs End too. Segments Left reaches 0 and h2's own address becomes the destination, so r4 delivers it on its local network to h2."
    send:
      - {from: r4, to: h2, label: "DA=h2 SL=0", color: "#1c7ed6", pdu: {proto: IPv6 + SRH, Dst: "2001:db8:2::10", Segments Left: 0}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}
  - caption: "h2 answers. It has no SRv6 policy, so the echo reply is a plain IPv6 packet on the shortest path, north through r2."
    send:
      - {path: [h2, r4, r2, r1, h1], label: "Echo reply (north SPF)", color: "#c2255c", pdu: {proto: ICMPv6 echo reply, Src: "2001:db8:2::10", Dst: "2001:db8:1::10", SRH: none}}
```

**Task 1.** On `h1`, install an inline SRv6 policy for `2001:db8:2::10/128` via `[fc00:0:3::, fc00:0:4::]` using `nf-srv6 inline` (the next series compares inline insertion with outer encapsulation in depth). The nf-srv6 command is this lab's helper script around Linux's own route commands.

```bash on:h1
nf-srv6 inline 2001:db8:2::10/128 fc00:0:3::,fc00:0:4::
nf-srv6 show
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

```vendors
ios-xr:
  cmd: |
    segment-routing traffic-eng
     segment-list SOUTH-PATH
      srv6
       index 10 sid fc00:0:3::
       index 20 sid fc00:0:4::
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

Look at the traceroute output:

```text
 1  *
 2  *
 3  2001:db8:0:4::1  0.046 ms
 4  2001:db8:2::10  0.015 ms
```

Hop 3 is now `2001:db8:0:4::1` (`r4`'s south interface facing `r3`) instead of `2001:db8:0:3::1`.

Why do hops 1 and 2 show `*`? When the Hop Limit runs out at `r1` or `r3`, the packet's destination address is still a SID. At `r1` it is `fc00:0:3::`; at `r3` it is already the next one, `fc00:0:4::` (see the fold below). `traceroute` doesn't accept ICMPv6 Time Exceeded errors that quote a destination other than its target, `2001:db8:2::10`, as the stars here show. So it ignores hops 1 and 2, until `r4` rewrites the destination back to `2001:db8:2::10`.

<details class="deeper"><summary>Going deeper: which destination the Time Exceeded error quotes, and why Linux differs from the RFC</summary>

An ICMPv6 Time Exceeded error carries as much of the expired packet as fits (RFC 4443 §3.3), and
`traceroute` reads the quoted IPv6 header to decide whether the error belongs to its probe. So the
question is: what was the destination address when the Hop Limit ran out?

- **At `r1` (transit):** nothing was rewritten, so the quoted destination is `fc00:0:3::`.
- **At an `End` SID, by the RFC:** RFC 8986 §4.1 checks the Hop Limit *before* it decrements
  Segments Left and rewrites the destination, so the error would quote the SID that was active.
- **At an `End` SID, in Linux:** the kernel's `seg6local` `End` action first advances the
  segment and rewrites the destination, then hands the packet to the normal IPv6 forwarding path,
  which is where the Hop Limit is checked. The error from `r3` therefore quotes `fc00:0:4::`, and
  the error from `r4` quotes `2001:db8:2::10`, which matches the target. That is why hop 3 prints
  `r4`'s address and hop 2 prints `*`.

Either way the source of each error is one of the router's own addresses. Linux picks it from the
interface the probe arrived on (`2001:db8:0:4::1` on `r4`) unless the route back sets a preferred
source (`icmp6_send()` in `net/ipv6/icmp.c`).

Captured on `h1` during the traceroute (`tcpdump -nn -v -i eth1 "icmp6 and ip6[40]==3"`, lines
shortened), the three errors from `r1`, `r3` and `r4` in turn:

```text
2001:db8:1::1 > 2001:db8:1::10: ICMP6, time exceeded in-transit for fc00:0:3::
2001:db8:0:2::1 > 2001:db8:1::10: ICMP6, time exceeded in-transit for fc00:0:4::
2001:db8:0:4::1 > 2001:db8:1::10: ICMP6, time exceeded in-transit for 2001:db8:2::10
```

</details>

Step through why the first traceroute hops print `*`.

```show
title: Time Exceeded with the wrong destination inside
text: Step through traceroute probes expiring at r1 and r3 while the active destination is still a SID.
simplifies: Only the first two probes are shown; the replies follow normal routing back.
tables:
  "Probe expiring at":
    columns: [router, destination in the quoted packet, traceroute]
    rows: []
simulate:
  - caption: The first probe has Hop Limit 1 and expires at r1. Its destination is still fc00:0:3::, r3's End SID. r1 returns ICMPv6 Time Exceeded quoting that packet.
    send:
      - {path: [h1, r1], label: "dst fc00:0:3:: HL 1", color: "#e8590c"}
      - {path: [r1, h1], label: "Time Exceeded", color: "#c2255c", at: 0.8}
    tables: {"Probe expiring at": {set: [[r1, "fc00:0:3::", "* (ignored)"]]}}
  - caption: The second probe reaches r3 with one hop left. r3 runs End first, so the destination becomes fc00:0:4::, the next SID; then the Hop Limit expires. traceroute expected 2001:db8:2::10 in the quoted packet, so it ignores this one too.
    send: [{path: [h1, r1, r3], label: "HL 2", color: "#e8590c"}]
    tables: {"Probe expiring at": {set: [[r3, "fc00:0:4::", "* (ignored)"]]}}
  - caption: The third probe reaches r4 with one hop left. r4 runs End first, so the destination becomes 2001:db8:2::10; when the Hop Limit then expires, the quoted packet matches the target and traceroute prints r4's address.
    send: [{path: [h1, r1, r3, r4], label: "HL 3", color: "#e8590c"}]
    tables: {"Probe expiring at": {set: [[r4, "2001:db8:2::10", "2001:db8:0:4::1"]]}}
```

The same three probes as `traceroute` and a capture on `h1` saw them:

```show
title: "The quoted destination decides what traceroute prints"
text: Step through h1's traceroute, then the three Time Exceeded errors it received.
simplifies: Lines shortened; the capture shows only the three errors, not the probes.
scene: {type: terminal, host: "h1", prompt: "h1$", from: "srv6-locators-sids-srh-forwarding, traceroute and tcpdump on h1"}
simulate:
  - caption: "After Task 1, h1's traceroute to h2 prints stars for hops 1 and 2 and r4's address at hop 3."
    run:
      cmd: traceroute -n 2001:db8:2::10
      out: |
         1  *
         2  *
         3  2001:db8:0:4::1  0.046 ms
         4  2001:db8:2::10  0.015 ms
      hl: {"2001:db8:0:4::1": ok}
  - caption: "The errors did arrive. r1's quotes fc00:0:3::, r3's End SID, because nothing was rewritten yet."
    run:
      cmd: tcpdump -nn -v -i eth1 "icmp6 and ip6[40]==3"
      out: "2001:db8:1::1 > 2001:db8:1::10: ICMP6, time exceeded in-transit for fc00:0:3::"
      hl: {"for fc00:0:3::": bad}
  - caption: "r3's error quotes fc00:0:4::: Linux ran r3's End SID first (moving the destination on to the next SID in the list), and only then checked the Hop Limit."
    run:
      out: "2001:db8:0:2::1 > 2001:db8:1::10: ICMP6, time exceeded in-transit for fc00:0:4::"
      hl: {"for fc00:0:4::": bad}
  - caption: "r4's error quotes h2's address, the target traceroute is waiting for, so hop 3 prints."
    run:
      out: "2001:db8:0:4::1 > 2001:db8:1::10: ICMP6, time exceeded in-transit for 2001:db8:2::10"
      hl: {"for 2001:db8:2::10": ok}
```

Capture live SRH packets on `r3`. Or open **Capture** on `r1–r3` and `r3–r4` with the **SRv6** preset while running **Steady ping h1 → h2 (20 s, SRH capture)** in **Tests**:

```bash on:r3
tcpdump -ni any -c 4 ip6 proto 43
```

Watch the same packet enter `r3` on `eth1` and leave on `eth2`:

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=6, type=4, segleft=2, last-entry=2, tag=0, [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::) ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:4::: RT6 (len=6, type=4, segleft=1, last-entry=2, tag=0, [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::) ICMP6, echo request
```

### What happened

`r1` never touched the SRH. It forwarded the packet for `fc00:0:3::` south to `r3` purely by longest-prefix match on `fc00:0:3::/48`. On `r3`, the kernel matched `fc00:0:3::` (`seg6local action End`). It decremented `segleft` from `2` to `1`, copied `[1]fc00:0:4::` into the IPv6 destination address, and forwarded out `eth2`.

On `r4`, `fc00:0:4::` repeated the `End` step (`segleft` `1 → 0`, destination `2001:db8:2::10`) and delivered to `h2`. `h2` has no SRv6 policy, so its Echo Replies have no SRH. They return over the north shortest path (`h2 → r4 → r2 → r1 → h1`). The path is asymmetric, which is normal in Segment Routing: each direction is steered on its own, and an unsteered direction follows normal routing.

Step through the whole capture you just read, hop by hop, then the reply.

```show
title: Segments Left 2, 1, 0, and an asymmetric reply
text: Step through the echo request from h1 through r3 and r4 to h2, then h2's reply.
simplifies: Hop Limit and checksums are not shown. The SRH stays attached to the final hop because no PSP flavor is configured.
tables:
  "SRH as it leaves each node":
    columns: [node, destination, segleft]
    rows: []
simulate:
  - caption: h1 inserts the SRH with segleft 2 and destination fc00:0:3::.
    send: [{path: [h1, r1], label: "dst fc00:0:3:: SL 2", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Segments Left: 2, Last Entry: 2, "List [2]": "fc00:0:3::", "List [1]": "fc00:0:4::", "List [0]": "2001:db8:2::10"}, tag: [Dst, Segments Left]}]
    tables: {"SRH as it leaves each node": {set: [[h1, "fc00:0:3::", "2"]]}}
  - caption: r1 is a transit router. It forwards by fc00:0:3::/48 out eth2 without parsing the SRH.
    send: [{path: [r1, r3], label: "dst fc00:0:3:: SL 2", color: "#e8590c"}]
    tables: {"SRH as it leaves each node": {set: [[r1, "fc00:0:3::", "2"]]}}
  - caption: "r3's seg6local End matches. segleft goes to 1, [1] fc00:0:4:: becomes the destination, and r3 forwards out eth2."
    send: [{path: [r3, r4], label: "dst fc00:0:4:: SL 1", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:4::", Segments Left: 1, Last Entry: 2}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}]
    tables: {"SRH as it leaves each node": {set: [[r3, "fc00:0:4::", "1"]]}}
  - caption: r4 repeats End. segleft goes to 0 and h2's own address is the destination. h2 skips the SRH and answers.
    send: [{path: [r4, h2], label: "dst h2 SL 0", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Segments Left: 0, Last Entry: 2}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}]
    tables: {"SRH as it leaves each node": {set: [[r4, "2001:db8:2::10", "0"]]}}
  - caption: h2 has no SRv6 policy, so the echo reply takes the shortest path north, h2, r4, r2, r1, h1.
    send: [{path: [h2, r4, r2, r1, h1], label: "echo reply", color: "#c2255c"}]
```

<details class="deeper"><summary>Going deeper: trying an End.X cross-connect across r2–r3, and nf-srv6 ping</summary>

- **Manual `End.X` test:** Because Linux 6.8 drops `End.X` with link-local `fe80::` next hops, you can watch a real `End.X` override shortest-path routing across the metric-50 `r2–r3` link by adding a global `nh6` on `r2` (`ip -6 route replace fc00:0:2:e3::/128 encap seg6local action End.X nh6 2001:db8:0:5::1 dev eth3`) and testing `nf-srv6 inline 2001:db8:2::10/128 fc00:0:2:e3::,fc00:0:3::` on `h1` (restore `fc00:0:3::,fc00:0:4::` afterward so checks pass).
- **`nf-srv6 ping` vs `nf-srv6 inline`:** `nf-srv6 ping` uses Scapy `sr1()`, which matches replies against `sent.dst` (`fc00:0:3::`) instead of `2001:db8:2::10`, so it prints `no reply` even when the reply arrives. Use `nf-srv6 inline` with real `ping -6`.

</details>

```quiz
question: "The capture on r3 shows segleft=2 on eth1 In and segleft=1 on eth2 Out. What did r3 do in between?"
choices:
  - text: "Ran its End SID: decremented Segments Left and copied Segment List[1], fc00:0:4::, into the destination"
    correct: true
    why: "That's the End behavior; r3 then forwarded the packet by its route to fc00:0:4::/48."
  - text: "Removed one segment from the list"
    why: "The list never shrinks; last-entry stays 2. Only Segments Left and the destination change."
  - text: "Nothing; r3 is a transit router"
    why: "fc00:0:3:: is r3's own End SID, so r3 is an endpoint here, not transit."
```

```quiz
question: "Why doesn't r1 need to understand the SRH to forward h1's steered packets?"
choices:
  - text: "The destination address is r3's SID, and r1 forwards it by the /48 route like any IPv6 packet"
    correct: true
    why: "Transit routers act on the destination only (RFC 8754 §4.2)."
  - text: "Because h1 tells r1 the path out of band"
    why: "There is no out-of-band signaling; the path is in the packet."
  - text: "Because r1 strips the SRH"
    why: "r1 leaves the SRH untouched; r3 and r4 read it."
```

```quiz
question: "How could you make h2's replies also go south through r3?"
choices:
  - text: "Give h2 (or r4) its own SRv6 policy toward h1 through r3's SID"
    correct: true
    why: "Steering is per direction. The return path needs its own headend and segment list."
  - text: "Nothing: replies retrace the request's SRH"
    why: "Replies are new packets with no SRH; they follow normal routing."
  - text: "Lower the metric of r1–r2"
    why: "That would push the reply further onto the north path, not the south."
```

## Summary

- The SRH is an IPv6 Routing Extension Header, type 4, that carries the full list of segments. The
  IPv6 destination address always holds the current one.
- The list is in reverse order, with the final destination at entry 0. Segments Left counts down
  toward 0 and points to the active entry.
- The list never gets shorter on the way, so every link carries all 56 bytes of this lab's SRH.
- A transit router forwards on the destination address and never looks inside the SRH. That is what
  lets SRv6 cross routers that have never heard of it.
- An End SID lowers Segments Left by one, copies that entry into the destination address and
  forwards the packet.
- A final host skips an SRH whose Segments Left is 0. Linux does so only when its seg6_enabled
  setting is on.
- You steered h1's packets south through r3 and r4, and h2's replies still came back north. Each
  direction is steered on its own.
- Hops 1 and 2 of the traceroute print stars because their errors quote a SID as the destination, not
  the address traceroute was asked for.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment Routing Header (SRH) | The IPv6 Routing Extension Header, type 4, that carries the list of segments | The Segment Routing Header (RFC 8754) |
| Segment List | The full itinerary in reverse order, with the final destination at entry 0 | The Segment Routing Header (RFC 8754) |
| Segments Left | The counter that points to the active entry and counts down toward 0 | The Segment Routing Header (RFC 8754) |
| Last Entry | The index of the first segment, one less than the number of SIDs; it never changes | The Segment Routing Header (RFC 8754) |
| Hdr Ext Len | The SRH length in 8-octet units, not counting the first 8 bytes | The Segment Routing Header (RFC 8754) |
| O-flag | The flag that asks endpoints to report on the packet for monitoring | The Segment Routing Header (RFC 8754) |
| Transit router | A router not named in the destination address; it forwards without reading the SRH | Transit, endpoint, and final-host rules |
| Endpoint router | The router whose own SID is the destination; it moves the packet to the next segment | Transit, endpoint, and final-host rules |
| Penultimate Segment Pop (PSP) | The next-to-last endpoint strips the SRH before forwarding | Transit, endpoint, and final-host rules |
| Type 0 Routing Header | IPv6's first sender-chosen route, deprecated because one packet could bounce between two routers many times | Why a host may do this here, and not on the Internet |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-locators-sids-srh-forwarding
```

## Security lens

- Any host that can reach `fc00:0:3::` can craft an SRH to steer packets across arbitrary internal routers and bypass firewalls or inspection points (source-routing abuse).
- Notice it: `tcpdump -ni eth3 ip6 proto 43` on an edge router reveals unexpected SRH packets arriving from untrusted hosts or external peers.
- Stop it:
  - Filter packets *to* `fc00:0::/32` (or `5f00::/16`, the block IANA reserved for SRv6 SIDs in [RFC 9602 §6](https://www.rfc-editor.org/rfc/rfc9602.html#section-6)) at every untrusted domain border (RFC 8754 §5.1).
  - Enable PSP so internal SRHs never leak out to customer hosts.
  - If you also filter by header, name IPv6 Routing Header Type 4 exactly. RFC 5095 warns against blocking every routing header ([§4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-4.2)). A header filter alone isn't enough, because a one-SID packet may carry no SRH at all.

## Further consideration

1. On `r4–h2`, the packet still carries the 56-byte SRH even though `segleft=0`. How does the RFC 8986 §4.16.1 PSP flavor let `r4` (where `SL` drops `1 → 0`) strip the SRH before sending the packet to `h2`, and what happens if `h2`'s firewall drops IPv6 Routing Headers?
2. A 3-SID SRH adds 56 bytes (`8 + 3 × 16`) to every packet, and a 6-SID policy adds 104 bytes. Where do Maximum Transmission Unit (MTU) black holes appear first in an SRv6 backbone, and how do hardware parser limits (`SRH Max SL` in `show isis segment-routing srv6 node`) constrain SID list depth?

## Reference

- [RFC 8200 §4.4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.4): IPv6 Routing Header handling when `Segments Left = 0`
- [RFC 4443 §3.3](https://www.rfc-editor.org/rfc/rfc4443.html#section-3.3): ICMPv6 Time Exceeded and the quoted packet
- Live capture from this lab (FRR 10.4, Dec 2026): the Task 1 traceroute's three Time Exceeded errors on `h1`, and the SRH on `r3`
- [Linux net/ipv6/icmp.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv6/icmp.c): `icmp6_send()` chooses the error's source address from the arriving interface (Going deeper)
- [RFC 8754 §2, §4.2, §4.3, §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-2): IPv6 Segment Routing Header (SRH) format, Routing Type 4, Segments Left processing, and domain security
- [RFC 8986 §4.1, §4.1.1, §4.16](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1): `End` endpoint behavior, the upper-layer header at an `End` SID, and the PSP/USP/USD flavors
- [Linux net/ipv6/seg6_local.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv6/seg6_local.c): `input_action_end_core` advances the segment, then hands the packet to IPv6 forwarding (Going deeper)
- [RFC 2460 §4.4](https://www.rfc-editor.org/rfc/rfc2460.html#section-4.4): the Type 0 header: addresses in travel order, Segments Left counting down
- [RFC 5095 §1, §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-1): December 2007: why Type 0 was deprecated; firewalls must not block all routing headers
- [RFC 8754 §4.1, §5.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.2): an SRH may be left out for a single segment; a host inside the domain adding an SRH, checked with an HMAC
- [RFC 8986 §4.16.1.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.3): the PSP use case and its benefits
- [RFC 9259 §2.1](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.1): June 2022: the O-flag
- [RFC 9602 §5, §6](https://www.rfc-editor.org/rfc/rfc9602.html#section-6): October 2024: 5f00::/16 assigned for SRv6 SIDs, so that packets can be filtered at the edges of an SR domain
- [ip-route(8), iproute2](https://man7.org/linux/man-pages/man8/ip-route.8.html): the End action only accepts packets with a non-zero Segments Left
- [Linux v6.8, net/ipv6/exthdrs.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c): an SRH for a local address is dropped unless the setting is on (read, not run)
- [RFC 8754](https://www.rfc-editor.org/rfc/rfc8754.html): the Segment Routing Header, March 2020 (Introduction)
