# H.Encaps and End.DX4: IPv4 across an IPv6-only core

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. In `srv6-host-steering-h-encaps-dt6` two Linux gateway hosts wrapped IPv6 packets in a new
outer header, to carry subnets the core doesn't route. This lab carries the older Internet Protocol
version 4 (IPv4) the same way.

**The problem.** A backbone that runs only IPv6 keeps no IPv4 routing state and no Multiprotocol Label Switching (MPLS) in its core routers. But the customers at the edge still send IPv4.

Running both protocols everywhere would solve it, at the price of two sets of addresses, two routing tables and two sets of filters on every core router. Carrying the older protocol as cargo keeps that work at the edge. Inserting a Segment Routing Header (SRH) into the original packet is not an option here: it goes after an IPv6 header, and an IPv4 packet has none. According to its source (version 6.8, read and not tested), Linux refuses to create an inline-mode route for an IPv4 prefix at all.

**Where it came from.** Linux needed two steps to carry IPv4 this way. Its first SRv6 release, 4.10, was followed by 4.14,
which added the wrapping of IPv4 packets
([Linux 4.14 changes](https://kernelnewbies.org/Linux_4.14)).

**Where this lab fits.** This is the last of three labs in the `srv6-host-steering` series: the same
wrapping, with IPv4 inside. `srv6-reading-vpn-and-services` and the `srv6-l3vpn-*` labs come next,
where routers do it for whole customer networks, with separate routing tables.

## Before you start

- `srv6-host-steering-h-encaps-dt6`: `H.Encaps` outer encapsulation and `End.DT6` table lookup on `h1` and `h2`.
- IPv4 basics: addresses and prefixes, the header's hop counter, and the flag that tells routers not to split a packet.

## Scenario

`app1` and `app2` now reach each other over Internet Protocol version 6 (IPv6) through `H.Encaps` and `End.DT6`. Both servers also run older Internet Protocol version 4 (IPv4) workloads (`192.168.1.10/24` and `192.168.2.10/24`). The core routers (`r1`–`r4`) have **no IPv4 at all**. In this lab you carry IPv4 across the IPv6-only Segment Routing over IPv6 (SRv6) core using `H.Encaps` and `End.DX4` (Endpoint with Decapsulation and IPv4 Cross-Connect) Segment Identifiers (SIDs). A cross-connect hands every unwrapped packet to one fixed next hop. You steer forward traffic south via `r3` and return traffic north via `r2`.

| Node | Role | App-side IPv4 | SRv6 `End.DX4` SID |
|------|------|---------------|--------------------|
| `app1` | Site A server | `eth1` `192.168.1.10/24` | — |
| `h1` | Site A SRv6 host | `eth2` `192.168.1.1/24` | `fc00:0:10::d4` → `192.168.1.10` |
| `r2`, `r3` | North / south transit | none (IPv6-only) | `fc00:0:2::`, `fc00:0:3::` (`End`) |
| `h2` | Site B SRv6 host | `eth2` `192.168.2.1/24` | `fc00:0:20::d4` → `192.168.2.10` |
| `app2` | Site B server | `eth1` `192.168.2.10/24` | — |

## Concepts for this lab

The previous lab used `H.Encaps` (`Next Header = 41`) and `End.DT6` to tunnel unrouted IPv6 subnets across the core. This lab carries IPv4 (`Next Header = 4`) across the same IPv6-only core, using `End.DX4`. For a full comparison of SRv6 decapsulation behaviors, see `srv6-reading-vpn-and-services`.

### Carrying IPv4 across an IPv6-only core

**The fix.** **`H.Encaps`** (Request for Comments (RFC) 8986 §5.1) works the same way for IPv4 payloads. `app1`'s packet (`192.168.1.10 → 192.168.2.10`) arrives at `h1`. Linux matches the IPv4 route `192.168.2.0/24 encap seg6 mode encap`. It wraps the untouched IPv4 packet inside a 40-byte outer IPv6 header plus an SRH. The SRH says **`Next Header = 4`**: an IPv4 packet follows (IPv4-in-IPv6, RFC 2473).

RFC 8986 says the behavior is valid for any kind of Layer 3 traffic, and that is what you pay the outer header for ([§5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1)).

Some outer fields differ from the IPv6 case. The one you can see here is the outer Hop Limit. For an IPv6 packet, Linux copies the inner
Hop Limit. For IPv4, it takes the IPv6 default for the route, 64 here (`ip6_dst_hoplimit()` in
`net/ipv6/seg6_iptunnel.c`). We pinged from `app1` with `-t 40` and captured every link. The inner
Time to Live (TTL) read 40 inside the tunnel all the way to `h2`. The outer Hop Limit read 63 on `h1–r1`
(`h1`'s own forwarding took one off), then 62, 61 and 60. `h2` forwarded the decapsulated packet to
`app2` with TTL 39.

This is closer to the tunnel rules than the IPv6 case was: RFC 2473 §6.3 wants the outer Hop Limit set
independently of the packet inside. An application can lower its TTL without shortening the tunnel's reach.

Two more fields have no IPv6 original to copy, and there the default costs you something. We read both
in the kernel source (version 6.8) and didn't test them:

- **Traffic Class is set to 0.** If the application marks its IPv4 packets as urgent, the mark stays on
  the inner header. The core reads only the outer one, so there the packet looks like any other.
- **Flow Label**, the field routers use to spread flows over equal paths, **is 0** unless the flow label setting is changed to compute one. RFC 8754 §5.5 says a source
  node must compute it from the inner packet for traffic entering from outside the domain, and should for
  traffic inside it. It warns that without one, a router would likely send everything between two edge
  nodes over the same link.

```mermaid
block-beta
  columns 4
  A["Outer IPv6 (40 B)<br/>dst=fc00:0:3::"]:1
  B["SRH (40 B)<br/>NH=4, SL=1"]:1
  C["Inner IPv4 (20 B)<br/>192.168.1.10 → .2.10"]:1
  D["ICMP payload"]:1
```

`r1`–`r4` forward only on the outer IPv6 locator prefixes (`fc00:0:3::/48` and `fc00:0:20::/48`). So none of the core routers needs an IPv4 address or an IPv4 routing table. Each direction also has its own SID list. Forward IPv4 traffic can ride south via `r3` while return traffic rides north via `r2`.

### `End.DX4` versus `End.DT4` (RFC 8986 §4.5 vs §4.7)

When the packet comes out of the tunnel, someone has to decide where it goes next. You can decide that packet by packet, with a routing table, or once, when you create the SID. At the egress node, RFC 8986 defines two IPv4 decapsulation behaviors:

| Behavior | RFC 8986 | What it does after stripping outer IPv6 + SRH | When to use it |
|---|---|---|---|
| **`End.DT4`** | §4.7 | Look up the inner IPv4 destination in a specific Virtual Routing and Forwarding (VRF) IPv4 table | Multi-subnet Layer 3 Virtual Private Network (L3VPN) where one SID serves an entire VRF |
| **`End.DX4`** | §4.5 | Forward the inner IPv4 packet **straight to one fixed IPv4 next hop (Layer 3 adjacency)**, without looking up the packet's own destination in an IPv4 Forwarding Information Base (FIB) | Dedicated per-neighbor or per-appliance cross-connect (for example, a specific Customer Edge router or firewall) |

Step through the two IPv4 decapsulation behaviors on `h2`.

```show
title: End.DT4 looks up a table; End.DX4 sends to one neighbor
text: Step through the same decapsulated IPv4 packet with each behavior.
simplifies: h2 is pictured with an IPv4 table for the End.DT4 case; this lab uses End.DX4 only.
tables:
  "h2 after stripping the outer headers":
    columns: [behavior, decision]
    rows: []
simulate:
  - caption: With End.DT4, h2 looks up 192.168.2.10 in a VRF IPv4 table. One SID can serve every subnet in that table.
    tables: {"h2 after stripping the outer headers": {set: [[End.DT4, "IPv4 lookup in a VRF table"]]}}
    send: [{path: [h2, app2], label: "IPv4 via lookup", color: "#e8590c"}]
  - caption: With End.DX4, h2 doesn't look up the packet's own destination. It hands the packet straight to the fixed next hop 192.168.2.10 out eth2. One SID means one neighbor.
    tables: {"h2 after stripping the outer headers": {set: [[End.DX4, "nh4 192.168.2.10 dev eth2"]]}}
    send: [{path: [h2, app2], label: "IPv4 cross-connect", color: "#2b8a3e"}]
```

On `h2`, `nf-srv6 dx4 fc00:0:20::d4 192.168.2.10 eth2` installs `seg6local action End.DX4 nh4 192.168.2.10 dev eth2`. When a packet arrives for `fc00:0:20::d4`, `h2`:

1. checks `Segments Left == 0` and `Next Header == 4`, dropping inner IPv6 packets or a non-zero `SL`;
2. strips the 80 bytes of outer IPv6 header and SRH;
3. sends the inner IPv4 packet straight to `192.168.2.10` out `eth2`, without looking up the packet's own destination.

That saves a second lookup and isolates a single appliance. The cost is one SID per next hop, instead of one SID per VRF.

**The same choice existed in MPLS.** RFC 8986 calls End.DX4 (Decapsulation and IPv4 Cross-Connect) the equivalent of a VPN label per customer router. End.DT4 (Decapsulation and Specific IPv4 Table Lookup) is the equivalent of a label per customer table. If you know that trade-off, this is the same one with longer numbers.

**On Linux there's a practical difference too.** According to the ip-route manual, End.DT4 takes only a VRF's table, so a VRF device has to exist first. End.DX4 needs just a next hop, which suits a small gateway host with one server behind it.

**What a mistake looks like.** A cross-connect does exactly what it was told. If the server moves to a new address, nothing recalculates the SID. The tunnel keeps working and the packets keep going to the old neighbor, with no routing table entry that looks wrong. Check the next hop inside the SID's own route.

### Overhead and Maximum Transmission Unit (MTU) arithmetic

With a 2-SID SRH (`[r3, h2 End.DX4]`), `H.Encaps` adds **80 bytes** to every inner IPv4 packet:

| Part | Bytes |
|---|---|
| Outer IPv6 header | 40 |
| SRH fixed header | 8 |
| Two SIDs | `2 × 16 = 32` |
| **Total** | **80** |

Take a full-size 1500-byte IPv4 packet with the Don't Fragment (DF) bit set. It becomes **1580 bytes** on the underlay, too big for a standard 1500-byte Ethernet link. So operators do one of two things:

- They set the underlay MTU above the largest customer packet plus the worst-case SRv6 overhead their policies can add. The right value depends on the links, the platforms and the longest SID list. RFC 8754 §5.3 recommends this one.
- They rely on Path MTU Discovery (PMTUD) and Transmission Control Protocol (TCP) Maximum Segment Size (MSS) clamping.

In `tcpdump` on `r3`, you will recognize IPv4-in-SRv6 at once: `IP 192.168.1.10 > 192.168.2.10` sits directly after `RT6 (...)`.

<details class="deeper"><summary>Going deeper: `End.DX4` in the RFC and in Linux, and what happens to a too-big IPv4 packet</summary>

RFC 8986 §4.5 binds an `End.DX4` (Endpoint with Decapsulation and IPv4 Cross-Connect) SID to a Layer 3 adjacency, or a set of them. If an SRH is
present, `Segments Left` must be 0 (otherwise ICMPv6 Parameter Problem, code 0). If the next
header is 4, the node removes the outer IPv6 header with all its extension headers and forwards
the exposed IPv4 packet to that adjacency. Any other next header is handled as for `End`
(§4.1.1), so an IPv6 inner packet sent to an `End.DX4` SID is not forwarded.

Linux implements "to that adjacency" with a route lookup, but on the configured `nh4` address
(`192.168.2.10`) rather than on the packet's destination. In this lab the two are the same host,
so you can't tell them apart. If you pointed `nh4` at a router instead, every packet would go to
that router whatever its IPv4 destination, which is the point of a cross-connect. The classic use
is one SID per Customer Edge router: the SRv6 equivalent of a per-Customer-Edge label in an MPLS
Virtual Private Network (VPN).

**A too-big IPv4 packet.** With the DF bit set, a 1500-byte IPv4 packet becomes
1580 bytes after encapsulation. Under the tunnel rules of RFC 2473 §7.2 the encapsulating node
drops it and reports the smaller usable MTU to the original sender, with an Internet Control
Message Protocol (ICMP) "unreachable, packet too big" message to `app1`. If that message is filtered anywhere, the sender never learns the
limit and large packets silently disappear while pings succeed: the classic MTU black hole.

With DF clear, RFC 2473 §7.2 has the encapsulator wrap the packet first and then fragment the
*IPv6* tunnel packet, so the exit point (`h2`) reassembles it before decapsulating.

**What Linux does.** The measured run below shows no error reaching the sender. The kernel source
(version 6.8) offers an explanation, which we didn't trace on a live system. The packet is wrapped as it
comes in, before the step where an IPv4 router would compare it with the MTU and complain.

When the
wrapped packet turns out too big, the kernel does send an ICMPv6 Packet Too Big, but to the outer
source address ([ip6_output.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/ip6_output.c)). That is the headend itself, the node that added the outer header. RFC 2473 §8.3 says the headend should turn such an error into
an IPv4 one for the original sender, with the tunnel headers subtracted. We found no code for that in
the kernel's SRv6 encapsulation file.

</details>

Step through the arithmetic with two packets, a small one and a full-size one with Don't Fragment set.

```show
title: 1500 + 80 = 1580
text: Step through a small and a full-size IPv4 packet entering the tunnel.
simplifies: The core links are pictured with a 1500-byte MTU; ICMP errors are not shown.
start:
  ports: {r1:eth2: {text: MTU 1500, tone: warn}}
simulate:
  - caption: "An 84-byte ping becomes 164 bytes: 40 outer IPv6, 8 SRH header, 32 for two SIDs."
    send: [{path: [app1, h1, r1, r3], label: "164 bytes", color: "#e8590c"}]
  - caption: A 1500-byte IPv4 packet with DF set becomes 1580 bytes and can't leave r1 on a 1500-byte link. Without working Packet Too Big feedback, large transfers stall.
    send: [{path: [app1, h1, r1, r3], label: "1580 bytes, DF", color: "#e8590c", drop: "exceeds MTU 1500"}]
```
```show
title: "1580 measured, then the 1500-byte edge"
text: "A throwaway run of this lab with the solutions in: app1 pings app2 with Don't Fragment set while tcpdump watches h1 eth1. Then h1 eth1 and r1 eth3 were set to MTU 1500 and the ping repeated."
scene:
  type: terminal
  host: app1
  prompt: "app1$"
  from: "throwaway run of srv6-host-steering-h-encaps-dx4 solved: ping -M do -s, tcpdump on h1 eth1"
simplifies: "Ping output trimmed to its reply and loss lines; the tcpdump sizes are given in the captions. The lab's links really run at MTU 9500, which is why the first two pings pass."
simulate:
  - caption: "At the lab's MTU 9500 both pass. tcpdump on h1 eth1 showed IPv6 payload lengths 124 and 1540: add the 40-byte outer header and the packets on the wire were 164 and 1580 bytes."
    run:
      cmd: "ping -c1 -M do -s 56 192.168.2.10; ping -c1 -M do -s 1472 192.168.2.10"
      out: |
        64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=2.39 ms
        1 packets transmitted, 1 received, 0% packet loss, time 0ms
        1480 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=0.322 ms
        1 packets transmitted, 1 received, 0% packet loss, time 0ms
      hl: {"1480 bytes": info}
  - caption: "With MTU 1500 on h1 eth1 and r1 eth3: -s 1392 is a 1420-byte IPv4 packet, 1500 bytes once wrapped (payload 1460 in tcpdump). It still fits."
    run:
      cmd: "ping -c1 -M do -s 1392 192.168.2.10"
      out: |
        1400 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=0.891 ms
        1 packets transmitted, 1 received, 0% packet loss, time 0ms
      hl: {"0% packet loss": ok}
  - caption: "One byte more makes 1501 on the wire. The ping just fails: no reply and no error printed on app1, and tcpdump on h1 eth1 saw no tunnel packet at all. The same for -s 1472."
    run:
      cmd: "ping -c1 -M do -s 1393 192.168.2.10"
      out: |
        1 packets transmitted, 0 received, 100% packet loss, time 0ms
      hl: {"100% packet loss": bad}
```


## Carrying IPv4 without an egress routing lookup

Each direction has its own `H.Encaps` SID list. So you can steer forward IPv4 traffic south via `r3` (`fc00:0:3::`) and return IPv4 traffic north via `r2` (`fc00:0:2::`). That shows both `r2` and `r3` carrying IPv4 traffic without any IPv4 route to the sites.

Step through one IPv4 echo request going south and its reply coming back north.

```show
title: IPv4-over-SRv6 with H.Encaps and End.DX4 across an IPv6-only core
text: Step through forward IPv4 riding south via r3 to h2's End.DX4 SID, and the reply riding north via r2 to h1's End.DX4 SID. After Task 1, run Steady ping app1 → app2 IPv4 (H.Encaps + End.DX4, 15 s) in Tests and use Live.
live: {link: "r1:eth2", filter: "ip6 proto 43", label: "IPv4-in-SRv6", color: "#e8590c"}
simulate:
  - caption: "app1 sends a plain IPv4 echo request for 192.168.2.10 to its gateway h1. No core router has any IPv4 route."
    send:
      - {from: app1, to: h1, label: "IPv4 192.168.1.10 > .2.10", color: "#1c7ed6", pdu: {proto: IPv4 ICMP echo request, Src: 192.168.1.10, Dst: 192.168.2.10}, tag: [Src, Dst]}
  - caption: "h1's IPv4 route for 192.168.2.0/24 says H.Encaps. h1 wraps the IPv4 packet in an outer IPv6 header and an SRH for r3's End SID, then h2's End.DX4 SID. r1 forwards on the outer destination address, fc00:0:3::, like any IPv6 packet."
    send:
      - {from: h1, to: r1, label: "Outer dst fc00:0:3:: SL=1", color: "#e8590c", pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:3::", Segments Left: 1, Inner: "192.168.1.10 > 192.168.2.10"}, tag: [Outer Dst, Segments Left]}
      - {from: r1, to: r3, label: "Outer dst fc00:0:3:: SL=1", color: "#e8590c", at: 0.6, pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:3::", Segments Left: 1, Inner: "192.168.1.10 > 192.168.2.10"}, tag: [Outer Dst, Segments Left]}
  - caption: "r3 runs End. The outer destination address becomes h2's End.DX4 SID, fc00:0:20::d4, with Segments Left 0, and r4 routes it to h2."
    send:
      - {from: r3, to: r4, label: "Outer dst fc00:0:20::d4 SL=0", color: "#2b8a3e", pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:20::d4", Segments Left: 0, Inner: "192.168.1.10 > 192.168.2.10"}, new: [Outer Dst, Segments Left], tag: [Outer Dst, Segments Left]}
      - {from: r4, to: h2, label: "Outer dst fc00:0:20::d4 SL=0", color: "#2b8a3e", at: 0.6, pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:20::d4", Segments Left: 0, Inner: "192.168.1.10 > 192.168.2.10"}, tag: [Outer Dst, Segments Left]}
  - caption: "End.DX4 on h2 strips the IPv6 headers and sends the IPv4 packet straight to the one next hop bound to the SID, 192.168.2.10, without looking up the packet's own destination."
    send:
      - {from: h2, to: app2, label: "End.DX4, to 192.168.2.10", color: "#1c7ed6", pdu: {proto: IPv4 ICMP echo request, Src: 192.168.1.10, Dst: 192.168.2.10}, tag: [Src, Dst]}
  - caption: "The reply uses h2's own policy, which lists r2's End SID, so it goes north through r2 to h1's End.DX4 SID, fc00:0:10::d4. Each direction picks its own path."
    send:
      - {path: [app2, h2, r4, r2, r1, h1, app1], label: "Return via r2 (north)", color: "#c2255c", pdu: {proto: IPv6 + SRH + IPv4, SID list: "fc00:0:2::, fc00:0:10::d4", Inner: "192.168.2.10 > 192.168.1.10"}, tag: [SID list]}
```

**Predict.** The card shows the outer destination at each hop, but not the outer source. In a capture on `r3` while `app1` pings `192.168.2.10`, what will the outer IPv6 source address be: `app1`'s IPv6 address, `h1`'s, or `r1`'s? (Nothing in this lab sets a tunnel source on `h1`.)

**Task 1.** Configure `End.DX4` cross-connect SIDs (`fc00:0:10::d4 → 192.168.1.10` on `h1`, `fc00:0:20::d4 → 192.168.2.10` on `h2`) and IPv4 `H.Encaps` policies steering forward traffic via `r3` (`fc00:0:3::`) and return traffic via `r2` (`fc00:0:2::`).

```bash on:h1
nf-srv6 dx4 fc00:0:10::d4 192.168.1.10 eth2
nf-srv6 encap 192.168.2.0/24 fc00:0:3::,fc00:0:20::d4
nf-srv6 show
```

```vendors
ios-xr:
  cmd: |
    # Show locally allocated SRv6 service SIDs (such as End.DT4/End.DX4):
    show segment-routing srv6 sid
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

```bash on:h2
nf-srv6 dx4 fc00:0:20::d4 192.168.2.10 eth2
nf-srv6 encap 192.168.1.0/24 fc00:0:2::,fc00:0:10::d4
nf-srv6 show
```

Verify IPv4 connectivity from `app1` to `app2`. Confirm that `r2` still has no IPv4 route to either site, only its management network (`172.20.20.0/24` on `eth0`). Then capture on `r3` while running **Steady ping app1 → app2 IPv4** in **Tests**:

```bash on:app1
ping -c3 -W1 192.168.2.10
```

```on:r2
show ip route
```

```bash on:r3
tcpdump -ni any -c 2 ip6 proto 43
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]fc00:0:20::d4, [1]fc00:0:3::) IP 192.168.1.10 > 192.168.2.10: ICMP echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:20::d4: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]fc00:0:20::d4, [1]fc00:0:3::) IP 192.168.1.10 > 192.168.2.10: ICMP echo request
```

### What happened

`h1` matched `192.168.2.0/24` in its IPv4 FIB (`encap seg6 mode encap`). It wrapped `192.168.1.10 → 192.168.2.10` inside an outer IPv6 header plus an SRH (`Next Header = 4`, IPv4), and sent it into the IPv6-only core. The outer destination is `fc00:0:3::`. The outer source is `2001:db8:1::10`, `h1`'s own address on `eth1`: with no tunnel source set, Linux uses the outgoing interface's address (see the previous lab's fold). `h1` builds the outer header, so the source is one of `h1`'s addresses, not `app1`'s.

`r3` decremented `segleft` `1 → 0` and rewrote the destination address to `fc00:0:20::d4`. `r4` delivered it to `h2`. `h2`'s `End.DX4` stripped the outer 80 bytes (40-byte IPv6 + 40-byte SRH) and handed the raw IPv4 packet straight to `192.168.2.10` out `eth2`.

The IPv4 TTL tells the same story as the Hop Limit in the IPv6 tunnel of the last lab. `app1` sends `ttl 64`.

Inside the tunnel, captured on `r3` with `tcpdump -v`, the inner header still says `ttl 64`. Linux on `h1` encapsulates without decrementing it, although RFC 8986 §5.1 lists that decrement as a headend step. `app2` receives `ttl 63`: the one decrement `h2` makes when `End.DX4` forwards the inner packet. The core routers only ever decrement the outer IPv6 Hop Limit.

```figure
type: stack
title: app1's IPv4 ping to app2, hop by hop through the SRv6 tunnel
note: "Encapsulation from RFC 8986 §5.1 and §4.5; values from a capture in this lab."
layers:
  - {name: Outer IPv6, bytes: 40, group: added by h1}
  - {name: SRH, bytes: 40, group: added by h1, about: "8 fixed bytes plus two 16-byte SIDs; Next Header 4"}
  - {name: Inner IPv4, bytes: 20, group: app1's packet}
  - {name: ICMP echo, bytes: 64, group: app1's packet}
hops:
  - {at: "app1 → h1", values: {Inner IPv4: "ttl 64"}, drop: [Outer IPv6, SRH]}
  - {at: "h1 → r1 → r3", values: {Outer IPv6: "dst fc00:0:3::", SRH: "SL 1", Inner IPv4: "ttl 64"}}
  - {at: "r3 → r4 → h2", values: {Outer IPv6: "dst fc00:0:20::d4", SRH: "SL 0", Inner IPv4: "ttl 64"}}
  - {at: "h2 → app2", values: {Inner IPv4: "ttl 63"}, drop: [Outer IPv6, SRH]}
```

The replies followed the north path via `r2` (`fc00:0:2::`) to `h1`'s `End.DX4` SID, `fc00:0:10::d4`. That is why `r2` saw only Echo Replies, while its `show ip route` still listed nothing but the management network on `eth0`.

Step through both directions of the IPv4 ping, each steered by its own policy.

```show
title: IPv4 south via r3, replies north via r2
text: Step through app1's echo request and app2's reply, both inside IPv6.
simplifies: Hop Limits are not shown. Neither r2 nor r3 has any IPv4 route.
simulate:
  - caption: h1 wraps app1's IPv4 packet in IPv6 with an SRH through r3's End SID and h2's End.DX4 SID.
    send:
      - path: [app1, h1, r1, r3]
        label: "dst fc00:0:3:: SL 1"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv4, Outer Src: "2001:db8:1::10", Outer Dst: "fc00:0:3::", SRH Next Header: 4 (IPv4), Segments Left: 1, "List [0]": "fc00:0:20::d4", Inner: "192.168.1.10 > 192.168.2.10"}
        tag: [Outer Dst, Segments Left]
  - caption: r3 runs End; h2's End.DX4 SID is now the destination. r4 forwards it to h2.
    send:
      - path: [r3, r4, h2]
        label: "dst fc00:0:20::d4 SL 0"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:20::d4", Segments Left: 0}
        new: [Outer Dst, Segments Left]
        tag: [Outer Dst, Segments Left]
  - caption: h2's End.DX4 strips 80 bytes and hands the IPv4 packet straight to 192.168.2.10 out eth2.
    send: [{path: [h2, app2], label: "IPv4", color: "#e8590c", pdu: {proto: IPv4, Src: "192.168.1.10", Dst: "192.168.2.10"}}]
  - caption: h2's own policy sends the reply through r2's End SID, so r2 carries IPv4 replies with no IPv4 route to either site.
    send:
      - path: [app2, h2, r4, r2, r1, h1, app1]
        label: "reply via r2"
        color: "#c2255c"
        pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:2::", "List [0]": "fc00:0:10::d4", Inner: "192.168.2.10 > 192.168.1.10"}
        tag: [Outer Dst]
```

```quiz
question: "`show ip route` on r2 lists no route to 192.168.1.0/24 or 192.168.2.0/24, yet r2 carries the IPv4 replies. How?"
choices:
  - text: "The replies are inside IPv6; r2 forwards on the outer destination, a SID in its own or a remote locator"
    correct: true
    why: "The core only needs IPv6. The IPv4 packet is payload until h1's End.DX4 unwraps it."
  - text: "r2 learns IPv4 routes temporarily from the SRH"
    why: "Nothing installs IPv4 routes; the SRH carries IPv6 SIDs only."
  - text: "The replies bypass r2"
    why: "h2's policy deliberately sends them through r2's End SID."
```

```quiz
question: "Why use End.DX4 rather than End.DT4 on h2 in this lab?"
choices:
  - text: "There is exactly one IPv4 neighbor, app2, so a cross-connect with no lookup is enough"
    correct: true
    why: "End.DX4 binds the SID to one next hop. End.DT4 suits a VRF with many subnets behind one SID."
  - text: "Because End.DT4 can't carry IPv4"
    why: "End.DT4 is an IPv4 behavior; it looks up a table instead of cross-connecting."
  - text: "Because End.DX4 keeps the outer header"
    why: "Both strip the outer header and SRH."
```

```quiz
question: "What value does the SRH's Next Header carry for these packets?"
choices:
  - text: "4, an encapsulated IPv4 packet"
    correct: true
    why: "H.Encaps of IPv4 puts the IPv4 header right after the SRH."
  - text: "41, an encapsulated IPv6 packet"
    why: "41 was the previous lab's End.DT6 tunnel carrying IPv6."
  - text: "58, ICMPv6"
    why: "58 appears with H.Insert of an IPv6 ping; here the payload is IPv4."
```

## Summary

- H.Encaps can wrap any kind of Layer 3 traffic, so IPv4 can cross a core that runs only IPv6. The
  SRH's Next Header is 4, which says an IPv4 packet follows.
- H.Insert is not an option for IPv4, because the SRH goes after an IPv6 header and an IPv4 packet has
  none.
- The core routers forward only on the outer locator prefixes, so none of them needs an IPv4 address
  or an IPv4 routing table.
- End.DT4 looks the inner destination up in a table, so one SID serves a whole VRF. End.DX4 sends
  everything to one fixed next hop, at the cost of one SID per next hop.
- A cross-connect doesn't follow changes. If the server moves to a new address, the packets keep going
  to the old neighbor.
- With two SIDs the tunnel adds 80 bytes, so a full-size 1500-byte packet becomes 1580 bytes and no
  longer fits a 1500-byte link.
- You gave each direction its own SID list, and app1 reached app2 over IPv4 with requests going south
  through r3 and replies north through r2.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| H.Encaps | Wrapping the untouched packet in an outer IPv6 header plus an SRH | Carrying IPv4 across an IPv6-only core |
| IPv4-in-IPv6 | An IPv4 packet carried behind IPv6 headers, marked by Next Header 4 | Carrying IPv4 across an IPv6-only core |
| Outer Hop Limit | The tunnel header's hop counter, 64 here for IPv4 payloads | Carrying IPv4 across an IPv6-only core |
| End.DT4 | Decapsulate, then look the inner destination up in a specific IPv4 table | End.DX4 versus End.DT4 (RFC 8986 §4.5 vs §4.7) |
| End.DX4 | Decapsulate, then send the packet to one fixed IPv4 next hop | End.DX4 versus End.DT4 (RFC 8986 §4.5 vs §4.7) |
| Cross-connect | Forwarding straight to a fixed neighbor without looking up the packet's own destination | End.DX4 versus End.DT4 (RFC 8986 §4.5 vs §4.7) |
| Encapsulation overhead | The bytes the tunnel adds: 40 for IPv6, 8 for the fixed SRH, 16 per SID | Overhead and Maximum Transmission Unit (MTU) arithmetic |
| MTU black hole | Large packets silently disappear while pings succeed | Overhead and Maximum Transmission Unit (MTU) arithmetic |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-host-steering-h-encaps-dx4
```

## Security lens

- `End.DX4` skips the egress host's IPv4 routing table and hands packets straight to `app2`. So any attacker who can reach `fc00:0:20::d4` can send spoofed IPv4 traffic directly to `app2`, past any IPv4 ingress controls on `h2`.
- Notice it: `ip -6 route show | grep seg6local` lists active decapsulation SIDs, and `tcpdump -ni eth2 ip` on `h2` shows decapsulated IPv4 packets delivered to `app2`.
- Stop it: block external access to the SRv6 locator block (`fc00:0::/32`) at the domain edge and apply egress firewall rules on `app2`'s interface (`eth2`) after decapsulation.

## Further consideration

1. Suppose a second server `app3` (`192.168.2.20`) plugs into `h2`'s `eth2` local area network (LAN). Can `h2`'s `End.DX4` SID (`fc00:0:20::d4`, `nh4 192.168.2.10`) deliver packets to `app3`? Which SRv6 endpoint behavior would you use instead, and when is `End.DX4` worth the extra per-neighbor SID state?
2. `H.Encaps` with 2 SIDs adds 80 bytes (40-byte outer IPv6 + 40-byte SRH) to every IPv4 packet from `app1`. Suppose `app1` sends a 1500-byte IPv4 packet with the DF bit set across a 1500-byte core link. What happens, and what would `h1` have to do with an Internet Control Message Protocol for IPv6 (ICMPv6) Packet Too Big so that `app1` learns the limit?

## Reference

- [RFC 2473, §7](https://www.rfc-editor.org/rfc/rfc2473.html): generic packet tunneling in IPv6 (`Next Header = 4` for IPv4-in-IPv6); §7, packet size and fragmentation at an IPv6 tunnel entry
- [RFC 8986 §4.5, §4.7, §5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5): `End.DX4`, `End.DT4`, and `H.Encaps` behaviors
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `encap seg6 mode encap` and `seg6local`; `End.DX4` itself is listed in iproute2's [`ip/iproute_lwtunnel.c`](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/ip/iproute_lwtunnel.c), not in the man page
- [Linux net/ipv6/seg6_local.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv6/seg6_local.c): `input_action_end_dx4_finish` routes on `nh4` (Going deeper)
- [RFC 2473 §6.3, §7.2, §8.3](https://www.rfc-editor.org/rfc/rfc2473.html#section-6.3): outer Hop Limit independent of the inner packet; IPv4 packets too big for the tunnel; turning a tunnel error into an IPv4 one
- [RFC 8754 §5.3, §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.3): a larger MTU inside the domain; a Flow Label computed from the inner packet
- [Linux 4.14 changes](https://kernelnewbies.org/Linux_4.14), Kernel Newbies: IPv4 encapsulation and local SID behaviors
- [Linux 4.10 changes](https://kernelnewbies.org/Linux_4.10), Kernel Newbies: the first IPv6 Segment Routing support
- [Linux net/ipv6/ip6_output.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/ip6_output.c): the size check when forwarding, and where its ICMPv6 error goes
- [Linux net/ipv6/seg6_iptunnel.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c): `seg6_do_srh_encap()` copies the inner Hop Limit into the outer header (IPv6) or uses `ip6_dst_hoplimit()` (IPv4); `seg6_input()` encapsulates before forwarding
