# H.Insert: inline SRH steering for native IPv6

## Introduction

**Where the module stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. The `srv6-locators-sids-*` labs built an SRv6 core and had a host put a segment list into its
own packets. This series asks what a host can do with SRv6 on its own.

**The problem.** In a typical Multiprotocol Label Switching (MPLS) network (this lesson's framing), path choice happens at the Provider Edge router. A server behind it could mark a packet as important, but it couldn't choose the path. To do that it would have needed an MPLS forwarding table, and something to fill it with labels.

The segment routing architecture leaves room for more. It says outright that hosts may be part of the segment routing domain, and that a controller can hand them the paths to use ([Request for Comments (RFC) 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1)). The host knows which application a packet belongs to. A router further along has to guess it from the headers.

**Where it came from.** The kernel's SRv6 source names David Lebrun of UCLouvain, a university in Belgium, as an author.
Linux 4.10 brought the first support, built from an early draft of the Segment Routing Header (SRH)
([Linux 4.10 changes](https://kernelnewbies.org/Linux_4.10)). Linux 4.14 added the local SID
behaviors and the wrapping of IPv4 packets
([Linux 4.14 changes](https://kernelnewbies.org/Linux_4.14)).

**Where it's used today.** Alibaba has described SRv6 running across its endpoints (containers,
hosts and gateways) as well as its network devices
([draft-matsushima-spring-srv6-deployment-status-15 §2.12](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt)).

**Where this lab fits.** This is the first of three labs in the `srv6-host-steering` series. Here
two Linux gateway hosts pin their traffic to one path by writing an SRH into their own packets. `srv6-host-steering-h-encaps-dt6` and `srv6-host-steering-h-encaps-dx4` then
wrap whole packets instead, to carry networks the core doesn't route.

## Before you start

- `srv6-locators-sids-srh-forwarding`: SRv6 locators, `End` instructions, and how `Segments Left` counts down inside the routing header.
- Linux routes in general: a route matches a destination prefix and says where the packet goes next.
- Network layers: an IPv6 header is followed by an upper-layer header, such as the one ping or a web connection uses.

## Scenario

Four FRRouting (FRR) routers (`r1`–`r4`) already run an Internet Protocol version 6 (IPv6)-only Segment Routing over IPv6 (SRv6) core. Intermediate System to Intermediate System (IS-IS) carries their locators, and each runs an `End` Segment Identifier (SID). Two Linux gateway hosts, `h1` and `h2`, connect to `r1` and `r4`. Native traffic between them takes the cheaper north path through `r2`. In this lab you pin both directions of `h1 ↔ h2` traffic onto the south path (`r3`) using inline Segment Routing Header (SRH) insertion. In the table, m10 and m20 are IS-IS metrics of 10 and 20.

| Node | Role | Underlay address | SRv6 locator / SID |
|------|------|------------------|--------------------|
| `h1` | Site A SRv6 host | `eth1` `2001:db8:1::10/64` | `fc00:0:10::/48` |
| `r1`, `r4` | Edge routers | `lo` `2001:db8:ffff::1`, `::4` | `fc00:0:1::/48`, `fc00:0:4::/48` |
| `r2` | North transit (m10) | `lo` `2001:db8:ffff::2/128` | `fc00:0:2::` (`End`) |
| `r3` | South transit (m20) | `lo` `2001:db8:ffff::3/128` | `fc00:0:3::` (`End`) |
| `h2` | Site B SRv6 host | `eth1` `2001:db8:2::10/64` | `fc00:0:20::/48` |

## Concepts for this lab

Everything you need for this series' first step is taught here. For the full background on SRv6 SIDs, SRH fields and headend behaviors, read `srv6-reading-sids-and-srh`.

### Why SRv6 can start directly on a Linux host

**The fix.** SRv6 uses plain IPv6 packets, so any Linux host can take part, with no extra daemons. It can be an SRv6 **headend**, which adds an SRH to packets, either inserted or in a new outer header. Or it can be an **endpoint**, which runs a local SID.

**How Linux does it.** The kernel builds SRv6 into its normal routing tables, with two kinds of route:

- An **`encap seg6`** route adds an SRH to every packet that matches its destination prefix. `mode inline` gives `H.Insert`; `mode encap` or `mode encap.red` give `H.Encaps`. Applications like `ping`, `curl` or a database client are steered without knowing SRv6 exists. The words "inline" and "encap" are Linux's own; the standards documents use the H names.
- An **`encap seg6local`** route binds a local `/128` SID to an endpoint behavior from RFC 8986 (`End`, `End.DT6`, `End.DX4`, and so on; DT stands for decapsulation with a table lookup, DX for decapsulation with a cross-connect).

By default, Linux silently drops an arriving packet that carries an SRH and is addressed to the node itself. Setting `net.ipv6.conf.<iface>.seg6_enabled=1` on the ingress interface accepts it; this lab turns it on for all hosts and routers. The helper script `nf-srv6` is a thin wrapper around `ip -6 route` and `ip route`, so you can add and inspect `seg6` and `seg6local` routes cleanly.

**The price.** A host that picks paths has to be told which paths exist, and has to be trusted. Every host now holds a small piece of the network's routing policy, and a stale one keeps sending traffic to a waypoint that has moved. The Security lens below looks at the trust side.

### `H.Insert` versus `H.Encaps`

A headend has two ways to steer a packet into an SRv6 path. RFC 8986 §5 standardizes the `H.Encaps` family. `H.Insert` is not in RFC 8986, but a host that builds an SRH into its *own* packets is simply a source node, the node that creates the packet, under RFC 8754 §4.1. The picture shows the difference: what sits behind the SRH, and whether there is one IPv6 header or two.

```mermaid
block-beta
  columns 4
  H1["H.Insert (inline):"]:1 A1["IPv6 (dst=fc00:0:3::)"]:1 B1["SRH (NH=58)"]:1 C1["ICMPv6 payload"]:1
  H2["H.Encaps (encap):"]:1 A2["Outer IPv6 (dst=fc00:0:3::)"]:1 B2["SRH (NH=41 or 4)"]:1 C2["Original IPv6 / IPv4 pkt"]:1
```

**`H.Insert` (`nf-srv6 inline`)** splices the SRH into the original IPv6 packet. It goes between the IPv6 header and the upper-layer payload: Internet Control Message Protocol for IPv6 (ICMPv6), Transmission Control Protocol (TCP) or User Datagram Protocol (UDP).

Step by step: `h1` sends an ICMPv6 Echo Request to `2001:db8:2::10`, with waypoint `fc00:0:3::`. Linux then:

1. puts the original destination, `2001:db8:2::10`, into `Segment List[0]`;
2. writes `fc00:0:3::` into `Segment List[1]`;
3. sets `Segments Left = 1` and `Last Entry = 1`;
4. moves `Next Header = 58` (ICMPv6) into the SRH;
5. rewrites the IPv6 header to `Next Header = 43` and `Destination Address = fc00:0:3::`.

The source address doesn't change, because there is no new header to fill in. Nor does the Hop Limit: each router takes one off it as usual, so the waypoints count as ordinary hops.

This saves 40 bytes per packet compared with encapsulation. It also needs **no decapsulation SID** on `h2`, because RFC 8754 tells a node to ignore the SRH when `Segments Left` is `0` and the packet is addressed to one of its own interface addresses ([§4.3.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.3.2)). RFC 8200 §4.4 gives the same rule for a Routing Header type a node doesn't recognize.

**`H.Encaps` (`nf-srv6 encap`)** leaves the original packet untouched instead. It seals it inside a brand-new 40-byte outer IPv6 header plus SRH, like putting a letter inside a courier pouch. You will build `H.Encaps` tunnels in the next two labs.

**What each one adds.** The SRH is 8 bytes plus 16 for every entry, and insertion spends one entry on the original destination:

| Path with one waypoint | Bytes added | Largest original packet on a 1500-byte link |
|---|---|---|
| H.Insert: waypoint, original destination | 8 + 32 = 40 | 1460 |
| H.Encaps: waypoint, decapsulation SID | 40 + 8 + 32 = 80 | 1420 |

A source that inserts its own SRH knows about those 40 bytes in advance. From the kernel source (version 6.8), such a route records the header size, and the route's Maximum Transmission Unit (MTU) calculation subtracts it, so programs on the host see a smaller limit from the start. We read that in the code and didn't test it. A router in the middle has no such way to warn the sender.

### Where the name comes from, and why the standard leaves it out

The IPv6 standard says that extension headers are "not processed, inserted, or deleted" by nodes along the path until the packet reaches the address in its destination field ([RFC 8200 §4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4)). A source that writes its own packet isn't on the path yet, so the rule doesn't touch it.

H.Insert was drawn up for the other case. A draft by the SRv6 authors defines it for packets in *transit* through a segment routing domain, for example to steer them around a failed link ([draft-filsfils-spring-srv6-net-pgm-insertion §1, §3.1](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt)). It limits this to packets the domain owns, meaning those that already have the domain's own outer header. The draft has expired, and RFC 8986 doesn't include it. So "H.Insert" here is a borrowed name: same bytes on the wire, but done by the packet's own source.

<details class="deeper"><summary>Going deeper: when the insertion draft expired</summary>

The draft that defines H.Insert for packets in transit expired in February 2024
([draft-filsfils-spring-srv6-net-pgm-insertion](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt)).

</details>

Linux doesn't check which case it is. In the [6.8 source](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c), which we read and did not test, a matching packet gets the SRH whether the host created it or is only forwarding it. Staying within the rule is up to whoever writes the route. This lab does it by matching one address, the other gateway host.

`H.Insert` has two strict limits:

- It works **only for IPv6** packets, and the original destination must be routable from the last waypoint. That waypoint puts `Segment List[0]` back into the destination, and from there the packet travels by normal routing (RFC 8986 §4.1).
- RFC 8200 §4 forbids *transit* routers from inserting extension headers into packets they did not originate.
  - Critics of insertion list Path MTU Discovery (PMTUD) and the IP Security (IPsec) Authentication Header among the harms ([draft-smith-6man-in-flight-eh-insertion-harmful §7](https://www.ietf.org/archive/id/draft-smith-6man-in-flight-eh-insertion-harmful-02.txt)).
  - That draft names both but leaves their text empty, so the reasons are this lesson's: a packet that grows mid-flight can exceed the MTU, and the Authentication Header covers fields that insertion changes ([RFC 4302 §3.3.3.1.2.1](https://www.rfc-editor.org/rfc/rfc4302.html#section-3.3.3.1.2.1)).
  - `h1` and `h2` originate their own packets, so source-node `H.Insert` is legal (RFC 8754 §4.1).

### Symmetric steering and reading `nf-srv6 show` / `tcpdump`

Segment Routing steers one direction at a time. Steering `h1 → h2` through `r3` leaves the `h2 → h1` replies on the cheaper north path through `r2`. A mirror `H.Insert` policy on `h2` pins both directions through `r3`. Stateful firewalls need that symmetry, because they expect to see both halves of a conversation.

The architecture was built this way on purpose. The path lives in the packet, and the state for it only at the node where the packet enters ([RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1)). Nothing in the core remembers which waypoint the first host chose, so nothing in the core can apply the same choice to the reply. You gain a core with no per-path state. In exchange, each direction needs a policy of its own, and a forgotten one produces no error: pings still work, over the other path.

Step through the difference the mirror policy on `h2` makes.

```show
title: One policy steers one direction
text: Step through an echo with a policy only on h1, then with the mirror policy on h2 as well.
simplifies: SRH details are left out here; What happened below shows them. The north path via r2 is the cheaper one for the Interior Gateway Protocol (IGP), IS-IS (metric 10 against 20).
simulate:
  - caption: With a policy only on h1, the echo request is steered through r3's End SID, on the south path.
    send: [{path: [h1, r1, r3, r4, h2], label: "request via r3", color: "#e8590c"}]
  - caption: h2 has no policy, so its reply takes the IGP's cheapest path back, north through r2. A stateful firewall on the south path would see only half the flow.
    send: [{path: [h2, r4, r2, r1, h1], label: "reply via r2", color: "#c2255c"}]
  - caption: With the mirror policy on h2, the reply is steered through r3 as well, and both directions share one path.
    send: [{path: [h2, r4, r3, r1, h1], label: "reply via r3", color: "#c2255c"}]
```

In `nf-srv6 show`, an inline policy looks like `2001:db8:2::10 encap seg6 mode inline segs 2 [ fc00:0:3:: :: ] dev eth1`. That is two segments. The `::` placeholder is the slot the kernel fills with the original destination.

In `tcpdump`, that single waypoint gives a 2-entry SRH (`[0]2001:db8:2::10`, `[1]fc00:0:3::`). It shows `len=4` (40 bytes in total: the 8-byte fixed header plus two 16-byte SIDs), `type=4`, `last-entry=1`, and `segleft=1` entering `r3`. Right after `RT6 (...)` comes `ICMP6, echo request` (`Next Header = 58`). There is no second IPv6 header.

## Inline insertion versus outer encapsulation

In the previous series, only `h1` steered, so the replies came back north. Here you steer **both** `h1 → h2` and `h2 → h1` through `r3`'s `End` SID (`fc00:0:3::`). Both directions then share the south path.

Step through an echo request and its reply when both hosts insert an SRH.

```show
title: Symmetric H.Insert steering via r3 (south path)
text: Step through both the echo request and the reply carrying an inline SRH across r1–r3–r4. After Task 1, run Steady ping h1 → h2 (H.Insert, 15 s) in Tests and use Live to see both directions on r3–r4.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "H.Insert SRH", color: "#e8590c"}
simulate:
  - caption: "h1 inserts an SRH into its own packet, with no new outer header. The destination address becomes r3's End SID, fc00:0:3::, with Segments Left 1, and r1 forwards it out its egress interface facing r3 by r3's locator."
    send:
      - {from: h1, to: r1, label: "dst fc00:0:3:: SL=1", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
      - {from: r1, to: r3, label: "dst fc00:0:3:: SL=1", color: "#e8590c", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
  - caption: "r3 runs End. Segments Left drops to 0 and h2's address goes back into the destination address, so r4 routes it to h2 normally."
    send:
      - {from: r3, to: r4, label: "dst h2 SL=0", color: "#2b8a3e", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Segments Left: 0}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}
      - {from: r4, to: h2, label: "dst h2 SL=0", color: "#2b8a3e", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Segments Left: 0}, tag: [Dst, Segments Left]}
  - caption: "h2 has the mirror policy, so its reply also carries an SRH with r3's End SID as the destination address. Without it the reply would take the shorter north path."
    send:
      - {from: h2, to: r4, label: "Reply dst fc00:0:3:: SL=1", color: "#c2255c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
      - {from: r4, to: r3, label: "Reply dst fc00:0:3:: SL=1", color: "#c2255c", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
  - caption: "r3 runs End on the reply too, putting h1's address in the destination address. Both directions now cross r3."
    send:
      - {from: r3, to: r1, label: "Reply dst h1 SL=0", color: "#c2255c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "2001:db8:1::10", Segments Left: 0}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}
      - {from: r1, to: h1, label: "Reply dst h1 SL=0", color: "#c2255c", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "2001:db8:1::10", Segments Left: 0}, tag: [Dst, Segments Left]}
```

**Predict.** The card shows `Segments Left` and the destination changing at `r3`. What happens to the rest of the SRH on the `r3–r4` link: do `Last Entry`, the Segment List and the SRH's `Next Header` change? And does `h2` receive the packet with or without the SRH?

**Task 1.** Configure symmetric `H.Insert` (`nf-srv6 inline`) policies on `h1` and `h2` so traffic between `2001:db8:1::10` and `2001:db8:2::10` crosses `r3` (`fc00:0:3::`) in both directions.

```bash on:h1
nf-srv6 inline 2001:db8:2::10/128 fc00:0:3::
nf-srv6 show
```

```vendors
ios-xr:
  cmd: |
    # Routers use H.Encaps (not transit H.Insert, per RFC 8200 §4) via an SRv6 policy:
    segment-routing traffic-eng
     segment-list VIA-R3
      srv6
       index 10 sid fc00:0:3::
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

```bash on:h2
nf-srv6 inline 2001:db8:1::10/128 fc00:0:3::
nf-srv6 show
```

Verify the south path from `h1` (or click **Traceroute h1 → h2 (underlay IPv6)** in **Tests**):

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

Watch both directions cross `r3` in `tcpdump` while running **Steady ping h1 → h2 (H.Insert, 15 s)**:

```bash on:r3
tcpdump -ni any -c 4 ip6 proto 43
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]2001:db8:2::10, [1]fc00:0:3::) ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > 2001:db8:2::10: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]2001:db8:2::10, [1]fc00:0:3::) ICMP6, echo request
eth2 In  IP6 2001:db8:2::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]2001:db8:1::10, [1]fc00:0:3::) ICMP6, echo reply
eth1 Out IP6 2001:db8:2::10 > 2001:db8:1::10: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]2001:db8:1::10, [1]fc00:0:3::) ICMP6, echo reply
```

### What happened

With one waypoint (`fc00:0:3::`), the SRH holds two entries: `[0]` is the final host and `[1]` is `fc00:0:3::`. So `Last Entry = 1`, `Segments Left = 1` entering `r3`, and the SRH's `Next Header = 58`: ICMPv6 follows directly, with no second IPv6 header.

Compare `eth1 In` with `eth2 Out`. Only `segleft` (`1 → 0`) and the destination changed. `len`, `last-entry`, the segment list and the ICMPv6 payload stayed the same. The SRH is still on the packet when it leaves `r3`, and it reaches `h2` too, because no Penultimate Segment Pop (PSP) flavor is configured. `h2` skips it because `Segments Left` is `0`.

Both the Echo Request (entering `r3 eth1`) and the Echo Reply (entering `r3 eth2`) had `segleft` decremented from `1` to `0` on `r3`. Both directions take the south path.

Step through the capture you just took, with the SRH fields on each link.

```show
title: H.Insert from h1 through r3's End SID
text: Step through the echo request with its inserted SRH, then the mirrored reply.
simplifies: Hop Limit is not shown. No PSP flavor, so the SRH stays on the last hop.
simulate:
  - caption: h1 inserts a two-entry SRH into its own IPv6 packet. The active segment, r3's End SID, becomes the destination; h2's address waits at entry 0.
    send:
      - path: [h1, r1, r3]
        label: "dst fc00:0:3:: SL 1"
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Next Header: 58 (ICMPv6), Segments Left: 1, Last Entry: 1, "List [1]": "fc00:0:3::", "List [0]": "2001:db8:2::10"}
        tag: [Dst, Segments Left]
  - caption: r3 runs End. Segments Left drops to 0 and h2's own address goes back into the destination, so r4 can route it normally.
    send:
      - path: [r3, r4, h2]
        label: "dst h2 SL 0"
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Next Header: 58 (ICMPv6), Segments Left: 0, Last Entry: 1}
        new: [Dst, Segments Left]
        tag: [Dst, Segments Left]
  - caption: h2's mirror policy inserts its own SRH into the reply, again through r3.
    send:
      - path: [h2, r4, r3, r1, h1]
        label: "reply via r3"
        color: "#c2255c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "fc00:0:3::", Segments Left: 1, "List [0]": "2001:db8:1::10"}
        tag: [Dst, Segments Left]
```

<details class="deeper"><summary>Going deeper: Linux seg6_enabled sysctl and transit H.Insert</summary>

- **Linux `seg6_enabled`:** The kernel documentation describes it as accepting or dropping packets that have an SRH *and* a local destination address. Forwarding by destination alone, as `r1` does, never looks at it.
  - In the kernel's Routing Header code the `seg6_enabled` check comes before the `Segments Left` check, so a host with it at `0` drops even an SRH with `Segments Left = 0`, which RFC 8754 §4.3.2 says to ignore. That is why `h2` needs it on too: without it, `h1`'s inline packets reach `h2` and vanish.
  - The effective value is the smaller of `all` and the interface's own setting.
- **`H.Insert` on hosts vs routers:** RFC 8754 §4.1 allows a source node to add an SRH to its own packets; RFC 8986 §5 defines only the `H.Encaps` family. Inserting an SRH into someone else's packet in flight would go against RFC 8200 §4, and it can break PMTUD and IPsec Authentication Header integrity.
- **Errors about a steered packet:** On the first part of the path the destination field holds a waypoint, not the real destination. An ICMPv6 error raised there quotes a packet the application never knowingly sent. RFC 8754 lets the source look at entry 0 of the quoted segment list to find the real destination, and so the right socket ([§5.4](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.4)).

</details>

```quiz
question: "With one waypoint, why does the SRH hold two entries?"
choices:
  - text: "H.Insert keeps the original destination, h2, as entry 0 so the last waypoint can put it back in the destination address"
    correct: true
    why: "The original destination is moved into the list; r3's SID is entry 1 and goes into the destination first."
  - text: "Because every SRH needs a minimum of two segments"
    why: "An SRH can hold one segment; here the second is the original destination."
  - text: "Because r1 adds its own SID"
    why: "r1 is transit and adds nothing; h1 built the whole SRH."
```

```quiz
question: "Why is the SRH's Next Header 58 here, not 41?"
choices:
  - text: "H.Insert adds no second IPv6 header; the ICMPv6 payload follows the SRH directly"
    correct: true
    why: "41 means an encapsulated IPv6 packet, which only H.Encaps produces."
  - text: "Because 58 means Segment Routing"
    why: "58 is ICMPv6. The SRH itself is identified by Next Header 43 in the IPv6 header before it."
  - text: "Because the core is IPv4"
    why: "The core is IPv6-only; 4 would mean an inner IPv4 packet."
```

```quiz
question: "Why may h1 use H.Insert but r1 may not insert an SRH into h1's packets?"
choices:
  - text: "Only the originating source may add extension headers; RFC 8200 forbids routers along the path from inserting them"
    correct: true
    why: "RFC 8200 states the rule without a reason; critics of insertion say it can break PMTU discovery and IPsec. A router that wants to steer must encapsulate instead."
  - text: "Because r1 has no SRv6 support"
    why: "r1 runs SRv6; the rule is about whose packet it is."
  - text: "Because H.Insert only works on Linux hosts"
    why: "It's an RFC rule about origin, not an implementation limit."
```

## Summary

- SRv6 uses plain IPv6 packets, so a Linux host can take part with no extra daemons. As a headend it
  adds an SRH; as an endpoint it runs a local SID.
- H.Insert places the SRH inside the original IPv6 packet, with no second IPv6 header. H.Encaps leaves
  the original packet untouched and puts a new outer header around it.
- With one waypoint, insertion adds 40 bytes and encapsulation adds 80. Insertion spends one list
  entry on the original destination, which the last waypoint puts back.
- H.Insert needs no decapsulation SID at the far end, but it works only for IPv6 and only when the
  last waypoint can route to the original destination.
- Only a packet's own source may add the SRH this way. RFC 8200 forbids transit routers from
  inserting extension headers into packets they did not originate.
- Segment routing steers one direction at a time, and a forgotten policy produces no error: pings
  still work, over the other path.
- You put a policy on h1 and a mirror policy on h2, and the capture on r3 showed both the requests and
  the replies crossing it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Headend | The node that adds an SRH to packets, either inserted or in a new outer header | Why SRv6 can start directly on a Linux host |
| Endpoint | The node that runs a local SID | Why SRv6 can start directly on a Linux host |
| seg6 route | A Linux route that adds an SRH to every packet that matches its prefix | Why SRv6 can start directly on a Linux host |
| seg6local route | A Linux route that binds a local SID to an endpoint behavior | Why SRv6 can start directly on a Linux host |
| H.Insert | Placing the SRH between the original IPv6 header and its payload; Linux calls it inline | H.Insert versus H.Encaps |
| H.Encaps | Sealing the original packet inside a new outer IPv6 header plus SRH | H.Insert versus H.Encaps |
| Source node | The node that creates the packet, which may write its own SRH | H.Insert versus H.Encaps |
| In-flight insertion | Adding an SRH to someone else's packet, which RFC 8200 forbids | Where the name comes from, and why the standard leaves it out |
| Mirror policy | The matching policy for the reply direction | Symmetric steering and reading nf-srv6 show / tcpdump |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-host-steering-h-insert
```

## Security lens

- RFC 8754 lets an operator delegate SRH writing to a host and leave the checking to a more trusted switch next to it ([§5.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.2)). Without that check, allowing arbitrary hosts to inject SRHs lets a compromised workload steer traffic around inline firewalls or through congested core links.
- Notice it: `tcpdump -ni eth3 ip6 proto 43` on `r1` shows every host-originated SRH entering the backbone.
- Stop it: require Hash-based Message Authentication Code (HMAC) Type-Length-Value (TLV) signing on host-inserted SRHs (RFC 8754 §2.1.2), and drop packets to the SID block that arrive from untrusted tenants (RFC 8754 §5.1). Don't rely on `seg6_enabled=1` being limited to trusted interfaces for this. That setting covers SRHs sent to a node's own interface addresses, and the [kernel code that runs a SID](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c) (version 6.8, read and not tested) never reads it.

## Further consideration

1. When thousands of hypervisors push SRHs directly into a fabric, what operational risks arise compared to router-driven steering, and how does the SRH HMAC TLV (RFC 8754 §2.1.2) help?
2. Why does RFC 8200 §4 forbid a transit router from inserting an SRH into an IPv6 packet it did not originate?

## Reference

- [RFC 8200 §4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4): IPv6 extension header rules and intermediate insertion prohibition
- [RFC 8754 §2.1.2, §4.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.1): SRH HMAC TLV; a source node adding an SRH to its own packets, which is what `H.Insert` does in this lab
- [RFC 8754 §4.3.2, §5.1, §5.2, §5.4](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1): Segments Left 0 at a local address; filtering at the domain border; delegating the SRH to a host; finding the real destination in ICMPv6 errors
- [RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1): hosts as part of the segment routing domain; state only at the entry node
- [draft-filsfils-spring-srv6-net-pgm-insertion-09](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt): the expired draft that defines H.Insert for packets in transit
- [Linux net/ipv6/seg6_iptunnel.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c): inline mode, for created and forwarded packets, and the header size recorded for the route (the MTU calculation in [net/ipv6/route.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/route.c) subtracts it); [seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c): SID processing, and the author line
- [Linux 4.10](https://kernelnewbies.org/Linux_4.10) and [Linux 4.14](https://kernelnewbies.org/Linux_4.14) changes, Kernel Newbies: first SRv6 support; local SID behaviors and IPv4 encapsulation
- [RFC 8986 §4.1, §5](https://www.rfc-editor.org/rfc/rfc8986.html#section-5): End forwarding after the last segment; SRv6 headend behaviors (the H.Encaps family)
- [draft-smith-6man-in-flight-eh-insertion-harmful-02](https://www.ietf.org/archive/id/draft-smith-6man-in-flight-eh-insertion-harmful-02.txt), May 2020 (expired): the critics' list of harms of in-flight insertion; the PMTUD and IPsec items have no text
- [RFC 4302 §3.3.3.1.2.1](https://www.rfc-editor.org/rfc/rfc4302.html#section-3.3.3.1.2.1): IPv6 header fields the IPsec Authentication Header protects
- [Linux net/ipv6/exthdrs.c](https://github.com/torvalds/linux/blob/master/net/ipv6/exthdrs.c): `ipv6_srh_rcv`, where `seg6_enabled` is checked
- [Linux kernel SRv6 sysctls](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled`
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `encap seg6 mode inline`
- [draft-matsushima-spring-srv6-deployment-status-15 §2.12](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt): April 2022 (expired): Alibaba's SRv6 across containers, hosts, gateways and network devices (Introduction)
