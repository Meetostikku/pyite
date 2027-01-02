# H.Encaps and End.DT6: carrying unrouted IPv6 subnets

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. In `srv6-host-steering-h-insert` two Linux gateway hosts wrote a Segment Routing Header (SRH)
into their own packets, to pin them to one path.

**The problem this lab solves.** Inserting a header only works when the core can route the packet's
real destination. Behind the gateway hosts sit application subnets that the core routers have never
heard of, and it would be better to keep it that way. The answer is a tunnel: wrap the whole packet
in a new outer header at one end, and unwrap it at the other. "Why `H.Insert` fails for unrouted
subnets" below steps through the failure first.

**Where it came from.** Request for Comments (RFC) 8986, the SRv6 instruction set that defines both behaviors, was edited by Clarence Filsfils and Pablo Camarillo of Cisco. Tunneling itself is much
older. RFC 2473, by Alex Conta and Stephen Deering, set the general rules for IPv6 tunnels in
December 1998, and RFC 8986 still points to it for the outer header and the hop count.

**Where this lab fits.** This is the second of three labs in the `srv6-host-steering` series. It
carries IPv6 subnets with `H.Encaps` and `End.DT6`. `srv6-host-steering-h-encaps-dx4` then carries
IPv4 across the same IPv6-only core.

## Before you start

- `srv6-host-steering-h-insert`: symmetric `H.Insert` policies on `h1` and `h2`, and why inline insertion needs a destination the core can route.
- Tunneling in general: a whole packet carried as the payload of another, with an outer header added at one end and removed at the other.
- Routing tables in Linux: a host can hold several, and a lookup is always made in one of them.

## Scenario

`h1` and `h2` now steer their own Internet Protocol version 6 (IPv6) traffic across `r3` in both directions. Behind them sit two application servers, `app1` (`2001:db8:10::10/64`) and `app2` (`2001:db8:20::10/64`). Their subnets are **not routed** in the core (`r1`–`r4`). In this lab you tunnel `app1 ↔ app2` across the Segment Routing over IPv6 (SRv6) core using `H.Encaps` and `End.DT6` Segment Identifiers (SIDs). In the behavior names, DT means decapsulation followed by a table lookup, and DX means decapsulation followed by a cross-connect to a fixed next hop.

| Node | Role | App-side IPv6 subnet | SRv6 locator / SID |
|------|------|----------------------|--------------------|
| `app1` | Site A server | `eth1` `2001:db8:10::10/64` | — |
| `h1` | Site A SRv6 host | `eth2` `2001:db8:10::1/64` | `fc00:0:10::d6` (`End.DT6`) |
| `r3` | South transit | — | `fc00:0:3::` (`End`) |
| `h2` | Site B SRv6 host | `eth2` `2001:db8:20::1/64` | `fc00:0:20::d6` (`End.DT6`) |
| `app2` | Site B server | `eth1` `2001:db8:20::10/64` | — |

## Concepts for this lab

The previous lab used `H.Insert` to splice a Segment Routing Header (SRH) into IPv6 packets whose destinations the core already routed. This lab wraps packets in a new outer header (`H.Encaps`) and unwraps them at the far end (`End.DT6`), for subnets the core doesn't know. For the full walkthrough of service decapsulation, see `srv6-reading-vpn-and-services`.

### Why `H.Insert` fails for unrouted subnets

None of `r1`–`r4` has a route to `2001:db8:10::/64` or `2001:db8:20::/64`. Suppose `h1` inserted an inline SRH aimed at `r3` (`fc00:0:3::`). `r3` would run `End` and put `2001:db8:20::10` back into the IPv6 destination address. Then it would find no matching prefix in its Forwarding Information Base (FIB). It would drop the packet with an Internet Control Message Protocol for IPv6 (ICMPv6) Destination Unreachable error.

Step through H.Insert trying to carry `app1`'s packet, and where it dies.

```show
title: H.Insert needs a routable final destination
text: Step through an inserted SRH for app2's address reaching r3.
simplifies: Hypothetical; this lab uses H.Encaps. The core has no route for 2001:db8:20::/64.
simulate:
  - caption: Suppose h1 inserted an SRH into app1's packet with r3's End SID active. The core routes it to r3 by fc00:0:3::/48.
    send: [{path: [app1, h1, r1, r3], label: "dst fc00:0:3:: SL 1", color: "#e8590c"}]
  - caption: r3 runs End and puts the real destination, 2001:db8:20::10, back into the header. r3 has no route for 2001:db8:20::/64 and drops it.
    send: [{path: [r3, r4], label: "dst 2001:db8:20::10", color: "#e8590c", drop: "no route at r3"}]
```

**`H.Encaps`** (RFC 8986 §5.1) solves this by keeping the core unaware of tenant subnets. The node that adds the outer header is the headend; here h1 plays that part for app1, and h2 for app2. The lesson's analogy is a "BGP-free core", a core that runs no Border Gateway Protocol (BGP) and holds no tenant routes.

Think of a courier pouch. The sorting offices read only the label on the pouch, so the letter inside can carry any address at all, even one they have never heard of. The gain is that a new application subnet needs a change on two hosts and none on the four routers. The price is 80 bytes on every packet, plus a pair of settings that must agree: the last segment one host writes has to be a SID the other host really holds.

RFC 8986 says this behavior is commonly used for virtual private networks carrying IPv4 and IPv6 ([§5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1)). For the outer header and the hop count it points to RFC 2473, the general rules for IPv6 tunnels.

When `app1`'s packet (`2001:db8:10::10 → 2001:db8:20::10`) arrives at `h1`, Linux matches the route `2001:db8:20::/64 encap seg6 mode encap`. It wraps the whole inner IPv6 packet, Hop Limit untouched (see "Inner versus outer Hop Limit" below), inside two new headers:

- a fresh 40-byte outer IPv6 header, with `Next Header = 43` (an SRH follows);
- a 40-byte SRH, with `Next Header = 41` (an IPv6 packet follows: IPv6-in-IPv6, RFC 2473).

The final segment in the SRH is `h2`'s decapsulation SID, **`fc00:0:20::d6`**. The core can route it: it sits inside `fc00:0:20::/48`, which Intermediate System to Intermediate System (IS-IS) already carries.

```mermaid
flowchart LR
  A["app1<br/>Inner IPv6"] --> H1["h1 (H.Encaps)<br/>+ Outer IPv6 + SRH<br/>NH=41, SL=1"]
  H1 --> R3["r3 (End)<br/>SL 1 → 0<br/>DA=fc00:0:20::d6"]
  R3 --> H2["h2 (End.DT6)<br/>Strip 80 B<br/>Lookup table 254"]
  H2 --> B["app2<br/>Inner IPv6"]
```

Here is one of `app1`'s echo requests along the whole path, as captured in this lab (inner Hop Limits from `tcpdump -v`). Only the outer header and the SRH change in the core. The inner packet rides through untouched:

```figure
type: stack
title: app1's ping to app2, hop by hop through the SRv6 tunnel
note: "Encapsulation from RFC 8986 §5.1 and §4.6; values from a capture in this lab."
layers:
  - {name: Outer IPv6, bytes: 40, group: added by h1}
  - {name: SRH, bytes: 40, group: added by h1, about: "8 fixed bytes plus two 16-byte SIDs"}
  - {name: Inner IPv6, bytes: 40, group: app1's packet}
  - {name: ICMPv6 echo, bytes: 64, group: app1's packet}
hops:
  - {at: "app1 → h1", values: {Inner IPv6: "hlim 64"}, drop: [Outer IPv6, SRH]}
  - {at: "h1 → r1 → r3", values: {Outer IPv6: "dst fc00:0:3::", SRH: "SL 1", Inner IPv6: "hlim 64"}}
  - {at: "r3 → r4 → h2", values: {Outer IPv6: "dst fc00:0:20::d6", SRH: "SL 0", Inner IPv6: "hlim 64"}}
  - {at: "h2 → app2", values: {Inner IPv6: "hlim 63"}, drop: [Outer IPv6, SRH]}
```

The capture also shows the outer header's Flow Label, the field routers use to spread flows over equal paths, equal to the inner one (`0x011ec` in one run). With `net.ipv6.seg6_flowlabel` at its default, Linux copies it from the inner packet (Going deeper below).

**Whose address is on the outside?** The outer source matters because errors go back to it, and because a border filter may check it. RFC 8986 has the operator configure one address for this, for example a loopback. The core routers in this lab do that. The two hosts don't, so Linux asks for a source address on the outgoing interface, where its source address selection prefers a public address (see seg6_iptunnel.c in the Reference). The manual page recommends setting one anyway, since picking an address each time may slow things down ([ip-sr(8)](https://man7.org/linux/man-pages/man8/ip-sr.8.html)).

### How `End.DT6` decapsulates (RFC 8986 §4.6)

**`End.DT6`** stands for **Endpoint with Decapsulation and Specific IPv6 Table Lookup**. When the packet reaches `h2`, its destination `fc00:0:20::d6` matches a local `End.DT6` SID (`encap seg6local action End.DT6 table 254`). `h2` then works in three steps:

1. **Check.** `Segments Left` must be `0`, because decapsulation must be the last segment in the list. `Next Header` must be `41`, because the inner packet must be IPv6.
   - If Segments Left is not 0, RFC 8986 has the node drop the packet and send an ICMPv6 Parameter Problem with code 0.
   - If the next header is something else, the RFC sends the packet to its general upper-layer rule (§4.1.1), which answers with Parameter Problem code 4 unless local configuration allows that header type.
   - `h2` runs Linux, which by its [source code (version 6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c) drops the packet without sending anything.
2. **Strip.** `h2` removes the 40-byte outer IPv6 header and the 40-byte SRH, 80 bytes in all.
3. **Look up.** `h2` looks up the inner destination (`2001:db8:20::10`) in Linux routing table `254` (`main`). It matches the connected subnet `2001:db8:20::/64 dev eth2`, decrements the inner Hop Limit by 1, and delivers the inner packet to `app2`.

**Why must it be the last segment?** RFC 8986 makes this a firm rule ("MUST") for the SID but does not say why. The lesson's own reasoning: the outer header is gone afterwards, and the segment list with it.

**Table or neighbor?** There are two ways to finish a tunnel for IPv6. End.DT6 looks the inner address up in a table, so one SID covers every subnet in that table and new subnets need no new SID. Its sibling End.DX6 (Decapsulation and IPv6 Cross-Connect) skips the table and sends everything to one set of adjacencies, in the simplest case one neighbor.

RFC 8986 calls the first the equivalent of a per-VRF (Virtual Routing and Forwarding) label in a Multiprotocol Label Switching (MPLS) virtual private network, one per customer table, and the second the equivalent of a per-CE (customer edge) label, one per customer-edge attachment ([§4.4, §4.6](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.4)). The next lab uses the IPv4 version of the second kind.

**Which table?** A provider would point the SID at one customer's table. This lab points it at the host's main table. The RFC describes that case too: it's plain IPv6-in-IPv6 decapsulation, with no customer separation. That is simple, but it lets the tunnel reach every subnet the host can reach, as the Security lens points out.

<details class="deeper"><summary>Going deeper: the outer header H.Encaps builds, and End.DT6 with no SRH at all</summary>

RFC 8986 §5.1 writes `H.Encaps` as six steps: push an IPv6 header with its own SRH; set the outer
source address to the headend's configured address and the outer destination to the first SID;
set the outer Payload Length, Traffic Class, Hop Limit and Flow Label as RFC 2473 and RFC 6437
describe; set the outer Next Header; decrement the inner Hop Limit, or the IPv4 Time to Live (TTL); and send. On
`h1` that gives:

| Outer field | Value on `r1–r3` | Where it comes from |
|---|---|---|
| Source | `2001:db8:1::10` | `h1`'s interface address (no `tunsrc` set) |
| Destination | `fc00:0:3::` | first SID, `Segment List[1]` |
| Next Header | 43 | the SRH follows |
| Hop Limit | 62 | copied from the inner packet's 64, then one off on `h1` and one on `r1` |
| SRH Next Header | 41 | an IPv6 packet follows |
| Payload Length | SRH + inner packet | the outer header's own 40 bytes are not counted |
| Traffic Class | the inner packet's | copied by Linux; RFC 2473 §6.4 defaults to zero and allows copying |

The Flow Label matters for load balancing. A core router that hashes the outer header sees the
same outer source and destination on every packet of every app flow, so without a per-flow Flow
Label all tunneled traffic would take one equal-cost path. That's why RFC 8754 §5.5 says the source node MUST impose a Flow Label computed from the inner packet for packets that cross domain borders, and SHOULD do so for packets that stay inside the domain.

The headend is the source of the outer
header, so it chooses that Flow Label; RFC 6438 describes using the Flow Label this way for
load balancing in tunnels. Linux's `net.ipv6.seg6_flowlabel`
sysctl chooses: `-1` sets it to zero, `0` (the default) copies an inner IPv6 Flow Label, and `1`
computes a hash of the inner flow.

On the far end, RFC 8986 §4.6 splits `End.DT6` in two. If an SRH is present, `Segments Left`
must be 0, or the packet is dropped with ICMPv6 Parameter Problem code 0. Then, if the next
header is 41, the outer header and all its extension headers are removed and the inner packet is
looked up in the SID's table. Because the second part only cares about the next header, the same
SID also works for a packet with *no* SRH, whose destination is the `End.DT6` SID itself. That is
the `H.Encaps.Red` single-SID case.

</details>

Step through the End.DT6 steps on `h2` as the paragraphs above describe them.

```show
title: End.DT6 on h2
text: Step through h2 checking, stripping and looking up an arriving encapsulated packet.
simplifies: Only h2's processing is shown; the core forwarding is in the trace after the task.
tables:
  "h2: fc00:0:20::d6 (End.DT6 table 254)":
    columns: [step, result]
    rows: []
simulate:
  - caption: A packet arrives whose destination is h2's End.DT6 SID. h2 checks Segments Left is 0, since decapsulation must be the last segment.
    send: [{path: [r4, h2], label: "dst fc00:0:20::d6", color: "#2b8a3e"}]
    tables: {"h2: fc00:0:20::d6 (End.DT6 table 254)": {set: [[check, "Segments Left 0"]]}}
  - caption: h2 strips the outer IPv6 header and SRH, 80 bytes, exposing app1's untouched packet.
    tables: {"h2: fc00:0:20::d6 (End.DT6 table 254)": {set: [[strip, "80 bytes removed"]]}}
  - caption: h2 looks up 2001:db8:20::10 in table 254, matches its connected subnet on eth2, and forwards the inner packet to app2.
    send: [{path: [h2, app2], label: "dst 2001:db8:20::10", color: "#e8590c"}]
    tables: {"h2: fc00:0:20::d6 (End.DT6 table 254)": {set: [[lookup, "2001:db8:20::/64 dev eth2"]]}}
```
```show
title: "The routes that do it, on h2"
text: "This lab's run with the solutions in: ip -6 route show on h2. Two lines send traffic into the tunnel, one takes it out."
scene:
  type: terminal
  host: h2
  prompt: "h2$"
  from: "srv6-host-steering-h-encaps-dt6 solved: ip -6 route show on h2"
simplifies: "Connected and link-local routes are trimmed. h1 holds the mirror image: its End.DT6 SID is fc00:0:10::d6."
simulate:
  - caption: "The way out: replies to app1's subnet are wrapped (mode encap) with two segments, r3's End SID and then h1's End.DT6 SID."
    run:
      cmd: ip -6 route show
      out: |
        2001:db8:10::/64  encap seg6 mode encap segs 2 [ fc00:0:3:: fc00:0:10::d6 ] dev eth1 metric 1024
        fc00:0:20::d6  encap seg6local action End.DT6 table main dev eth1 metric 1024
        2001:db8:20::/64 dev eth2 proto kernel metric 256
      hl: {"mode encap": info}
  - caption: "The way in: fc00:0:20::d6 is not an address on h2, it is a local SID. A packet sent to it gets End.DT6: strip the outer header and SRH, then look the inner packet up in table main (table 254)."
    run:
      cmd: ip -6 route show
      out: |
        2001:db8:10::/64  encap seg6 mode encap segs 2 [ fc00:0:3:: fc00:0:10::d6 ] dev eth1 metric 1024
        fc00:0:20::d6  encap seg6local action End.DT6 table main dev eth1 metric 1024
        2001:db8:20::/64 dev eth2 proto kernel metric 256
      hl: {"seg6local action End.DT6 table main": ok}
  - caption: "In table main, app2's address 2001:db8:20::10 matches the connected subnet on eth2, so the inner packet goes straight to app2."
    run:
      cmd: ip -6 route show
      out: |
        2001:db8:10::/64  encap seg6 mode encap segs 2 [ fc00:0:3:: fc00:0:10::d6 ] dev eth1 metric 1024
        fc00:0:20::d6  encap seg6local action End.DT6 table main dev eth1 metric 1024
        2001:db8:20::/64 dev eth2 proto kernel metric 256
      hl: {"2001:db8:20::/64 dev eth2": ok}
```


### Inner versus outer Hop Limit and reading `tcpdump`

`H.Encaps` builds an outer tunnel, which RFC 2473 §6.3 calls a "single-hop virtual link": however many routers it crosses, the inner packet should see one hop. So the core routers (`r1`, `r3`, `r4`) decrement only the **outer** IPv6 Hop Limit. What about the **inner** one? RFC 8986 §5.1 has the headend decrement it, and the decapsulating node decrements it again when it forwards the inner packet.

In this lab only the second happens. Linux on the headend leaves the inner Hop Limit alone: a capture of `app1`'s request on `h2` `eth1` shows the inner header still at `hlim 64`. The decapsulating host takes one off. So `app1` sees `ttl=63` on replies (`64 - 1`), even though the packet crossed six physical hops.

Where does the outer Hop Limit start? For an IPv6 packet, Linux copies the inner Hop Limit into the
outer header (`seg6_do_srh_encap()` in `net/ipv6/seg6_iptunnel.c`: `hdr->hop_limit =
inner_hdr->hop_limit`). The encapsulation runs as the packet comes in, before forwarding, so `h1` then
forwards the new outer packet like any router and takes one off it. A ping from `app1` with `-t 40`
makes both counters easy to tell apart. We captured it on every link:

| Link | Outer Hop Limit | Inner Hop Limit |
|---|---|---|
| `app1` → `h1` | (no outer header) | 40 |
| `h1` → `r1` | 39 | 40 |
| `r1` → `r3` | 38 | 40 |
| `r3` → `r4` | 37 | 40 |
| `r4` → `h2` | 36 | 40 |
| `h2` → `app2` | (no outer header) | 39 |

With the usual 64, the outer header reaches `r3` with 62: 64 copied, one off on `h1`, one off on
`r1`. Decapsulation doesn't write the outer value back into the inner header; `h2` only forwards the
inner packet and takes one off. A packet that `h1` originates itself, such as `ping` run on `h1`,
takes the output path instead and leaves `h1` with an outer Hop Limit of 64.

Linux and the RFCs differ here in two ways:

| Step | What the RFC says | What Linux does in this lab |
|---|---|---|
| Inner Hop Limit at the headend | take one off (RFC 8986 §5.1) | leaves it alone |
| Outer Hop Limit | should be set independently of the inner one (RFC 2473 §6.3) | copies the inner one |

The RFC's reason for the second is to hide the tunnel's length from the inner packet, and still have a looping tunnel packet expire quickly. Copying weakens the first part. An application that sends with a very low Hop Limit, as traceroute does on purpose, gives the outer header that same low number. By our reading, which we did not test, the packet then runs out inside the core and the error goes to the outer source, the headend. The application may see only a gap.

In `tcpdump`, compare `H.Encaps` with `H.Insert`. Right after `RT6 (len=4, type=4, segleft=..., [0]fc00:0:20::d6, [1]fc00:0:3::)` you now see a **second** header, `IP6 2001:db8:10::10 > 2001:db8:20::10`, before `ICMP6, echo request`. That second header is the inner packet, riding inside an IPv6-in-IPv6 tunnel.

### What 80 bytes do to a full-size packet

The arithmetic is short: 40 for the outer header, 8 for the fixed part of the SRH, 32 for two SIDs. On a 1500-byte core link the largest inner packet that fits is 1420 bytes. The tunnel rules say what should happen to a bigger one. The headend drops it and sends the application an ICMPv6 Packet Too Big message giving the smaller size, unless the packet is no larger than 1280 bytes, which every IPv6 link must carry. In that case it wraps the packet and splits the result into fragments ([RFC 2473 §7.1](https://www.rfc-editor.org/rfc/rfc2473.html#section-7.1)).

It's better not to get that far. RFC 8754 recommends a larger Maximum Transmission Unit (MTU) inside the domain than at its edges ([§5.3](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.3)), and this lab's links run at 9500 bytes, the [Containerlab](https://containerlab.dev/manual/network/#link-mtu) default, so a normal packet never gets near the limit. The next lab measures what a link that is too small does.

## Tunneling unrouted IPv6 with `H.Encaps` and `End.DT6`

`app1` and `app2` sit on subnets the core has never heard of. A ping from `app1` (`2001:db8:10::10`) to `app2` (`2001:db8:20::10`) before Task 1 fails immediately. The fix is to hide the app addresses inside an outer header the core can route.

<details class="deeper"><summary>Going deeper: H.Encaps vs H.Encaps.Red, and Linux table 254</summary>

- **Reduced Encapsulation (`H.Encaps.Red`, RFC 8986 §5.2):** Linux's `H.Encaps` (`encap seg6 mode encap`) always inserts an SRH, even for a 1-SID policy.
  - RFC 8986 §5.1 allows leaving it out when there is one segment and no flags, tag or Type-Length-Value (TLV) fields are needed.
  - `H.Encaps.Red` leaves the first SID out of the SRH and puts it only in the outer IPv6 destination. So a 1-SID tunnel carries **no SRH at all** (unless a Hashed Message Authentication Code (HMAC) is requested), saving 24 bytes per packet.
  - With the two segments of this lab it would save 16 bytes, one SID, at a cost: the first SID is no longer in the list, so a capture past the first waypoint doesn't show it.
  - Andrea Mayer added it to Linux in 2022 as mode encap.red. You will use `H.Encaps.Red` in the Layer 3 Virtual Private Network (L3VPN) and micro-SID series.
- **Linux `End.DT6 table 254`:** `nf-srv6 end <sid> dt6` installs `action End.DT6 table 254` (Linux `main` table). Local loopback addresses live in table `255` (`local`), so `table 254` forwards cleanly to downstream subnets (`app1`, `app2`).
- **Outer source address:** Linux picks the outgoing interface address (`2001:db8:1::10` on `h1 eth1`) unless overridden with `ip sr tunsrc set <addr>`.

</details>

Step through the tunnel Task 1 builds: app1's packet rides inside an outer IPv6 header that the core can route.

```show
title: H.Encaps + End.DT6 tunnels unrouted IPv6 (app1 to app2) via r3
text: Step through h1 wrapping app1's packet in an outer IPv6 header and SRH for [r3, h2's End.DT6]. After Task 1, run Steady ping app1 → app2 IPv6 (H.Encaps + End.DT6, 15 s) in Tests and use Live.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "IPv6-in-IPv6 SRH", color: "#e8590c"}
simulate:
  - caption: "app1 sends a plain IPv6 packet for app2 to h1. No core router has a route for 2001:db8:20::/64, so it can't travel as it is."
    send:
      - {from: app1, to: h1, label: "Inner: app1 to app2", color: "#1c7ed6", pdu: {proto: ICMPv6 echo request, Src: "2001:db8:10::10", Dst: "2001:db8:20::10"}, tag: [Src, Dst]}
  - caption: "h1 matches its H.Encaps route and wraps the whole packet in a new outer IPv6 header plus an SRH listing r3's End SID and h2's End.DT6 SID. The outer destination address, fc00:0:3::, is routable, so r1 forwards it toward r3."
    send:
      - {from: h1, to: r1, label: "Outer dst fc00:0:3:: SL=1", color: "#e8590c", pdu: {proto: IPv6 + SRH + IPv6, Outer Src: "2001:db8:1::10", Outer Dst: "fc00:0:3::", Segments Left: 1, Inner Dst: "2001:db8:20::10"}, tag: [Outer Dst, Segments Left]}
      - {from: r1, to: r3, label: "Outer dst fc00:0:3:: SL=1", color: "#e8590c", at: 0.6, pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "fc00:0:3::", Segments Left: 1, Inner Dst: "2001:db8:20::10"}, tag: [Outer Dst, Segments Left]}
  - caption: "r3 runs End. Segments Left drops to 0 and the outer destination address becomes h2's End.DT6 SID, fc00:0:20::d6, inside h2's locator fc00:0:20::/48, which IS-IS carries. r4 routes on it like any address."
    send:
      - {from: r3, to: r4, label: "Outer dst fc00:0:20::d6 SL=0", color: "#2b8a3e", pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "fc00:0:20::d6", Segments Left: 0, Inner Dst: "2001:db8:20::10"}, new: [Outer Dst, Segments Left], tag: [Outer Dst, Segments Left]}
      - {from: r4, to: h2, label: "Outer dst fc00:0:20::d6 SL=0", color: "#2b8a3e", at: 0.6, pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "fc00:0:20::d6", Segments Left: 0, Inner Dst: "2001:db8:20::10"}, tag: [Outer Dst, Segments Left]}
  - caption: "The destination address is h2's own End.DT6 SID. h2 strips the outer header and SRH, looks up the inner destination address in its main table and sends the original packet out to app2."
    send:
      - {from: h2, to: app2, label: "Decap (End.DT6), to app2", color: "#1c7ed6", pdu: {proto: ICMPv6 echo request, Src: "2001:db8:10::10", Dst: "2001:db8:20::10"}, tag: [Src, Dst]}
```

**Predict.** The card follows `app1`'s request. Task 1 also installs a mirror policy on `h2`. For `app2`'s echo reply, which host wraps it, which host unwraps it, and which SID will be the last one in its SRH?

**Task 1.** On `h1` and `h2`, allocate `End.DT6` decapsulation SIDs (`fc00:0:10::d6` on `h1`, `fc00:0:20::d6` on `h2`) and install `H.Encaps` policies steering `2001:db8:20::/64` and `2001:db8:10::/64` through `r3` (`fc00:0:3::`).

```bash on:h1
nf-srv6 end fc00:0:10::d6 dt6
nf-srv6 encap 2001:db8:20::/64 fc00:0:3::,fc00:0:20::d6
nf-srv6 show
```

```vendors
ios-xr:
  cmd: |
    # On a PE router, End.DT6 is allocated per VRF from a locator:
    router bgp 65000
     vrf TENANT-A
      address-family ipv6 unicast
       segment-routing srv6 locator MAIN alloc mode per-vrf
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

```bash on:h2
nf-srv6 end fc00:0:20::d6 dt6
nf-srv6 encap 2001:db8:10::/64 fc00:0:3::,fc00:0:10::d6
nf-srv6 show
```

Test IPv6 connectivity from `app1` to `app2`. Then capture the encapsulated packet on `r3`, while running **Steady ping app1 → app2 IPv6 (H.Encaps + End.DT6, 15 s)** in **Tests**:

```bash on:app1
ping -6 -c3 -W1 2001:db8:20::10
```

```bash on:r3
tcpdump -ni any -c 2 ip6 proto 43
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]fc00:0:20::d6, [1]fc00:0:3::) IP6 2001:db8:10::10 > 2001:db8:20::10: ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:20::d6: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]fc00:0:20::d6, [1]fc00:0:3::) IP6 2001:db8:10::10 > 2001:db8:20::10: ICMP6, echo request
```

### What happened

Right after `RT6 (...)` sits a **second** `IP6` header (`Next Header = 41`, IPv6-in-IPv6 per RFC 2473). It carries the untouched `2001:db8:10::10 > 2001:db8:20::10` packet. None of `r1`–`r4` ever needed a route to `2001:db8:20::/64`. They forwarded purely on `fc00:0:3::/48` and `fc00:0:20::/48`.

The reply runs the same steps in mirror. `h2` wraps it with the SID list `fc00:0:3::,fc00:0:10::d6`, so it also crosses `r3`, and its last segment is `h1`'s `End.DT6` SID. `h1` unwraps it and hands it to `app1`.

Notice the ping reply's `ttl=63` on `app1`. The core routers decremented only the *outer* Hop Limit. Of the two hosts, only the decapsulating one (`h1`, for the reply) took one off the inner header.

Step through the tunnel you built, with the outer and inner headers at each stage.

```show
title: app1 to app2 through H.Encaps and End.DT6
text: Step through app1's packet being wrapped on h1, crossing r3, and unwrapped on h2.
simplifies: The reply, which uses h2's mirror policy, is not shown. Hop Limits are the outer header's unless marked inner.
simulate:
  - caption: app1 sends a plain IPv6 packet. h1 wraps it in an outer IPv6 header plus a two-SID SRH. RFC 8986 says the headend decrements the inner Hop Limit here; Linux in this lab leaves it at 64.
    send:
      - path: [app1, h1]
        label: "inner only"
        color: "#e8590c"
        pdu: {proto: IPv6, Src: "2001:db8:10::10", Dst: "2001:db8:20::10", Next Header: 58 (ICMPv6)}
      - path: [h1, r1, r3]
        label: "dst fc00:0:3:: SL 1"
        color: "#2b8a3e"
        at: 0.8
        pdu: {proto: IPv6 + SRH + IPv6, Outer Src: "2001:db8:1::10", Outer Dst: "fc00:0:3::", SRH Next Header: 41 (IPv6), Segments Left: 1, "List [0]": "fc00:0:20::d6", Inner Dst: "2001:db8:20::10"}
        tag: [Outer Dst, Segments Left]
  - caption: r3 runs End, so h2's End.DT6 SID becomes the outer destination. The core never looks at the inner addresses.
    send:
      - path: [r3, r4, h2]
        label: "dst fc00:0:20::d6 SL 0"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "fc00:0:20::d6", Segments Left: 0, Inner Dst: "2001:db8:20::10"}
        new: [Outer Dst, Segments Left]
        tag: [Outer Dst, Segments Left]
  - caption: h2 runs End.DT6, strips 80 bytes and forwards the inner packet to app2, decrementing the inner Hop Limit from 64 to 63.
    send:
      - path: [h2, app2]
        label: "inner only"
        color: "#e8590c"
        pdu: {proto: IPv6, Src: "2001:db8:10::10", Dst: "2001:db8:20::10"}
```

```quiz
question: "Why don't r1 to r4 need a route to 2001:db8:20::/64?"
choices:
  - text: "They only ever see the outer header, whose destination is a SID inside a locator they know"
    correct: true
    why: "H.Encaps hides the tenant addresses inside the tunnel, the IPv6 version of a BGP-free core."
  - text: "Because h1 advertises the subnet to them"
    why: "Nothing advertises the application subnets into the core; they don't need to know."
  - text: "Because End.DT6 runs on every core router"
    why: "End.DT6 runs only on h2, the tunnel's end."
```

```quiz
question: "app1 sees replies from app2 with ttl=63. Why only 1 hop less than 64, though the path crosses five routers and hosts?"
choices:
  - text: "Core routers decrement only the outer header, and only the decapsulating host decrements the inner one"
    correct: true
    why: "RFC 2473 §6.3 models a tunnel as a single-hop virtual link, however many routers it crosses. RFC 8986 §5.1 also has the headend decrement the inner Hop Limit, but Linux's seg6 encapsulation in this lab doesn't, so one hop shows."
  - text: "Because SRv6 doesn't use Hop Limits"
    why: "Every IPv6 header has a Hop Limit; the core decrements the outer one."
  - text: "Because r3 restores the Hop Limit"
    why: "End decrements the outer Hop Limit and never touches the inner one."
```

```quiz
question: "What would happen if h2 had no End.DT6 SID for fc00:0:20::d6?"
choices:
  - text: "The packet would arrive at h2 with no instruction for that address, and the inner packet would never be unwrapped"
    correct: true
    why: "The SID is what tells h2 to decapsulate and look up the inner packet; without it h2 has nothing to do with the packet."
  - text: "r4 would decapsulate it instead"
    why: "Only the owner of the SID decapsulates; r4 just forwards to h2's locator."
  - text: "h1 would fall back to H.Insert"
    why: "Headends don't change behavior based on the far end; the packet would simply be lost."
```

## Summary

- H.Insert fails for subnets the core doesn't route: the last waypoint puts the original destination
  back into the header and then finds no route for it.
- H.Encaps wraps the whole packet in an outer IPv6 header and an SRH, so the core routers need no
  route to the application subnets.
- The last segment must be a SID that the far host really holds. End.DT6 on that host strips the
  outer headers and looks the inner destination up in an IPv6 table.
- End.DT6 covers every subnet in its table with one SID. End.DX6 skips the table and sends everything
  to one set of adjacencies.
- The core routers decrement only the outer Hop Limit, so app1 saw replies with a TTL of 63 although
  the packet crossed six physical hops.
- Linux differs from the RFCs in two ways: the headend leaves the inner Hop Limit alone, and it copies
  that value into the outer header.
- The tunnel adds 80 bytes, so on a 1500-byte core link the largest inner packet that fits is
  1420 bytes.
- You built a policy and a decapsulation SID on each host, and app1 reached app2 with no change on the
  four routers.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| H.Encaps | Wrapping the whole packet in an outer IPv6 header plus an SRH | Why H.Insert fails for unrouted subnets |
| Headend | The node that adds the outer header | Why H.Insert fails for unrouted subnets |
| Decapsulation SID | The last segment, which tells the far host to unwrap the packet | Why H.Insert fails for unrouted subnets |
| End.DT6 | Decapsulate, then look the inner destination up in a specific IPv6 table | How End.DT6 decapsulates (RFC 8986 §4.6) |
| End.DX6 | Decapsulate, then send everything to one set of adjacencies, with no table | How End.DT6 decapsulates (RFC 8986 §4.6) |
| Single-hop virtual link | A tunnel seen from the inner packet: one hop, however many routers it crosses | Inner versus outer Hop Limit and reading tcpdump |
| Outer Hop Limit | The tunnel header's hop counter, the only one the core routers decrement | Inner versus outer Hop Limit and reading tcpdump |
| Inner Hop Limit | The original packet's hop counter, untouched in the core | Inner versus outer Hop Limit and reading tcpdump |
| H.Encaps.Red | Encapsulation that puts the first SID only in the outer destination, not in the SRH | Tunneling unrouted IPv6 with H.Encaps and End.DT6 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-host-steering-h-encaps-dt6
```

## Security lens

- Anyone who can send packets to `h2`'s `End.DT6` SID (`fc00:0:20::d6`) can inject arbitrary inner IPv6 packets directly into `h2`'s routing table, bypassing core filters that only inspect outer headers.
- Notice it: `tcpdump -ni eth1 ip6 and dst host fc00:0:20::d6` on `h2` shows every outer source address hitting the decapsulation SID.
- Stop it: filter `fc00:0::/32` at the domain perimeter (RFC 8754 §5.1) and bind tenant `End.DT6` SIDs to isolated Virtual Routing and Forwarding (VRF) tables rather than the host's `main` table.

## Further consideration

1. In this lab, `r1` and `r4` route `fc00:0:10::/48` and `fc00:0:20::/48` to `h1` and `h2` statically. At data-center scale with hundreds of hypervisors, how would you advertise host locators dynamically (such as BGP on the host) without flooding individual `/128` SIDs?
2. Because `H.Encaps` hides the inner IPv6 header inside an outer tunnel, `app1` sees a six-hop path as one hop (`ttl=63`). What does this cost you with `traceroute` when a core link drops packets?

## Reference

- [Linux kernel SRv6 sysctls](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_flowlabel`
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `encap seg6 mode encap` and `seg6local action End.DT6`
- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473.html): generic packet tunneling in IPv6 (`Next Header = 41` for IPv6-in-IPv6)
- [RFC 6437 §3](https://www.rfc-editor.org/rfc/rfc6437.html#section-3): source nodes setting the IPv6 Flow Label; [RFC 6438](https://www.rfc-editor.org/rfc/rfc6438.html): the Flow Label for equal-cost multipath in tunnels
- [RFC 8986 §4.6, §5.1–§5.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.6): `End.DT6`, `H.Encaps` and `H.Encaps.Red` behaviors, with the End.DT6 pseudocode and the H.Encaps steps (Going deeper)
- [RFC 2473 §6.3, §6.4, §7.1](https://www.rfc-editor.org/rfc/rfc2473.html#section-6.3): Conta and Deering, December 1998: the tunnel as a single-hop virtual link; outer Hop Limit and Traffic Class; packets too big for the tunnel
- [RFC 8754 §5.1, §5.3, §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.3): filtering SID space at the domain edge; a larger MTU inside the domain; the source node's Flow Label
- [RFC 8986 §4.1.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1.1): upper-layer header rule
- [Containerlab link MTU](https://containerlab.dev/manual/network/#link-mtu): veth links default to 9500 bytes
- [RFC 8986 §4.4](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.4): End.DX6
- [ip-sr(8)](https://man7.org/linux/man-pages/man8/ip-sr.8.html): the tunnel source address and its default (an egress-interface address is chosen if none is set)
- [Linux net/ipv6/seg6_local.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c): End.DT6 and its checks, which drop without an ICMPv6 error; [addrconf.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/addrconf.c): source address selection
- [Linux commit b07c8cdbe918](https://github.com/torvalds/linux/commit/b07c8cdbe918aa17da864da9a89b22afaed0393e): Andrea Mayer, July 2022, H.Encaps.Red
- [Linux net/ipv6/seg6_iptunnel.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c): `seg6_do_srh_encap()` copies the inner Hop Limit into the outer header (IPv6) or uses `ip6_dst_hoplimit()` (IPv4); `seg6_input()` encapsulates before forwarding
