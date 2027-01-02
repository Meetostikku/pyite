# IPv6 extension headers, fragmentation and PMTUD

## Introduction

**What this lab is about.** Every link has a Maximum Transmission Unit (MTU), the largest packet it carries. This lab is about one question: what happens when a packet is too big for the next link? IPv4 and Internet Protocol version 6 (IPv6) answer it differently. IPv6 moved the work out of the routers and into the sender, and that one change explains every Part below.

**Where it came from.** The reading `routing-reading-ipv6-nd-and-mtu` tells both halves of the story. In January 1995 the leaders of the Internet Engineering Task Force's (IETF's) IP Next Generation effort recommended the proposal that became IPv6, with "a simplified header" among its features (Request for Comments (RFC) 1752 §1), and the first IPv6 specification, RFC 1883, followed in December 1995, by S. Deering of Xerox's Palo Alto Research Center and R. Hinden of Ipsilon Networks. The case against routers fragmenting packets is older still: a 1987 paper by Christopher Kent and Jeffrey Mogul, whose advice later became Path MTU Discovery (PMTUD), the way an IPv6 sender learns the size that fits.

**Where this lab fits.** This is the module's second IPv6 lab. It comes after `routing-ipv6-nd`, which addressed the IPv6 link and let the hosts find their neighbors, and before the module turns to gateways and route choice with `routing-reading-gateway-and-route-choice`.

## Before you start

This lab assumes two earlier labs:

- `routing-ipv6-nd`: how IPv6 addresses are written, and how Neighbor Discovery (ND) finds a neighbor on the same link.
- `basics-packets`: the MTU, and why a packet's size matters. That lab showed IPv4's Don't Fragment (DF) bit; this one shows what IPv6 did instead.

## Scenario

Your west office (`h1`) reaches the east office's web server (`h2`) over IPv6. The link between the
two routers is narrower than the office Local Area Networks (LANs): it carries packets of at most
1400 bytes, where the LANs carry 1500. That's normal: tunnels, Virtual Private Networks (VPNs) and some carrier links all
shrink the packet a link can carry.

Users report something odd. The server's home page loads instantly, but downloading a file hangs
forever. Ping works. Last month the server team "hardened" `h2`'s firewall. Your job: understand
how IPv6 deals with a packet that is too big for a link, find out why the download hangs, and fix
it without undoing the hardening that matters.

| Node | Role | Addresses | MTU |
|---|---|---|---|
| `h1` | client, Alpine Linux | eth1 `2001:db8:1::10/64`, gateway `::1` | 1500 |
| `r1` | west router, FRR | eth1 `2001:db8:1::1/64`, eth2 `2001:db8:0:1::/127` → r2 | eth1 1500, eth2 **1400** |
| `r2` | east router, FRR | eth1 `2001:db8:0:1::1/127` → r1, eth2 `2001:db8:2::1/64` | eth1 **1400**, eth2 1500 |
| `h2` | web server on port 8080, Alpine Linux | eth1 `2001:db8:2::10/64`, gateway `::1` | 1500 |

The MTU is the largest packet a link carries, counting the Internet Protocol (IP) header but not the Ethernet frame
around it. Both routers here are FRRouting (FRR).

## Concepts for this lab

For the full background on IPv6 addressing, Neighbor Discovery and PMTUD, read `routing-reading-ipv6-nd-and-mtu`. Everything this lab needs is taught here.

### A fixed header, with extras chained behind it

An IPv4 header varies from 20 to 60 bytes, because optional fields sit inside it, so every router has to work out the header's length.

IPv6 (RFC 8200 §3–4) fixes the base header at **40 bytes**, with no options and no header checksum. Optional features move into **extension headers**. Each header has an 8-bit **Next Header** field that says what comes next. The headers form a chain from the base header to the upper-layer protocol: Transmission Control Protocol (TCP) `6`, User Datagram Protocol (UDP) `17`, or Internet Control Message Protocol version 6 (ICMPv6) `58`.

RFC 8200 §4.1 says extension headers SHOULD appear in this order:

| Order | Header | Next Header value |
|---|---|---|
| 1 | Hop-by-Hop Options | `0` |
| 2 | Destination Options, for options the Routing header's waypoints read | `60` |
| 3 | Routing | `43` |
| 4 | Fragment | `44` |
| 5 | Authentication | `51` |
| 6 | Encapsulating Security Payload | `50` |
| 7 | Destination Options, for the final destination | `60` |
| 8 | the upper-layer header | `6`, `17`, `58` … |

Hop-by-Hop Options is the only one meant for routers along the path, and RFC 8200 §4 lets them skip even that unless configured to read it. Every other extension header is processed only by the node the packet is addressed to.

```figure
type: header
title: IPv6 base header, 40 bytes
note: "Layout from RFC 8200 §3."
fields:
  - {name: Version, bits: 4, value: 6, about: "IP version number"}
  - {name: Traffic Class, short: Traffic Cls, bits: 8, about: "Priority and congestion bits (DSCP and ECN)"}
  - {name: Flow Label, bits: 20, about: "Lets routers keep one flow's packets on the same path"}
  - {name: Payload Length, short: Payload Len, bits: 16, about: "Bytes after this 40-byte header, extension headers included"}
  - {name: Next Header, bits: 8, highlight: true, about: "What follows: an extension header or the upper-layer protocol"}
  - {name: Hop Limit, short: Hop Lim, bits: 8, about: "Each router subtracts 1; at 0 the packet is dropped"}
  - {name: Source Address, bits: 128, about: "Sender's IPv6 address"}
  - {name: Destination Address, bits: 128, about: "Receiver's IPv6 address"}
```

<details class="deeper"><summary>Going deeper: the 40-byte base header, field by field, and what IPv4 lost</summary>

| Field | Bits | What it does | IPv4 equivalent |
|---|---|---|---|
| Version | 4 | Always `6` | Version |
| Traffic Class | 8 | 6-bit Differentiated Services Code Point (DSCP) and 2-bit Explicit Congestion Notification (ECN), exactly as in IPv4 | Type of Service byte |
| Flow Label | 20 | A per-flow value the sender may set; routers can hash on it for Equal-Cost Multi-Path (ECMP) without reading ports (RFC 6437) | none |
| Payload Length | 16 | Bytes *after* the 40-byte base header, extension headers included | Total Length (which counts the header) |
| Next Header | 8 | What follows: an extension header or the payload protocol | Protocol |
| Hop Limit | 8 | Lowered by 1 per router; at 0 the packet is dropped with Time Exceeded | Time to Live |
| Source, Destination | 128 each | Addresses | 32 bits each |

What's missing is as telling as what's there. There's no **header length**, because the base header never varies. There's no **checksum**. Instead, the upper-layer protocols checksum a pseudo-header that includes both addresses, and UDP's checksum, optional in IPv4, is not optional in IPv6 (RFC 8200 §8.1). And there are no **fragmentation fields**: the Identification, flags and offset moved into the Fragment header, which only appears in the rare packet that needs it.

Because Payload Length is 16 bits, a normal IPv6 packet carries at most 65,535 bytes after the base header; larger "jumbograms" need a Hop-by-Hop option (RFC 2675).

</details>

**Why the header was trimmed.** The first IPv6 specification, RFC 1883, gives the reason: IPv4 fields were dropped or made optional "to reduce the common-case processing cost of packet handling and to limit the bandwidth cost of the IPv6 header" ([RFC 1883 §1](https://www.rfc-editor.org/rfc/rfc1883.html#section-1)).

### Only the sender may fragment

IPv4 let routers split (fragment) an oversized packet in flight. IPv6 forbids router fragmentation completely (RFC 8200 §4.5, §5); fragmentation happens only at source nodes.

Fragmentation is fragile in general: for example, a stateless firewall or an Equal-Cost Multi-Path (ECMP) hash can't find port numbers in later fragments ([RFC 8900 §3.4–3.5](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.4)).

**Only the originating host may fragment.** It puts an 8-byte **Fragment extension header** (Next Header `44`, RFC 8200 §4.5) in each piece:

- **Next Header (8 bits):** the first header of the fragmentable part, for example `58` for ICMPv6.
- **Fragment Offset (13 bits):** where this piece's payload starts, in **8-byte units**, counted from the start of the fragmentable part. So every piece except the last must carry a multiple of 8 bytes.
- **M flag (1 bit):** `1` means More Fragments follow; `0` marks the last fragment.
- **Identification (32 bits):** one value shared by every fragment of the same original packet, so the receiver can reassemble them.

Only the **first fragment** (offset `0`) contains the upper-layer TCP, UDP or ICMPv6 header. Later fragments carry raw payload bytes, with no port numbers.

```figure
type: header
title: IPv6 Fragment extension header, 8 bytes
note: "Layout from RFC 8200 §4.5."
fields:
  - {name: Next Header, bits: 8, about: "What follows the fragment header (for example 6 TCP, 17 UDP, 58 ICMPv6)"}
  - {name: Reserved, bits: 8, about: "Must be 0"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, highlight: true, about: "Where this fragment's data starts in the original packet, in 8-byte units"}
  - {name: Res, bits: 2, about: "Reserved, must be 0"}
  - {name: M, bits: 1, highlight: true, about: "More Fragments: 1 on every fragment except the last"}
  - {name: Identification, short: ID, bits: 32, about: "Same value on every fragment of one packet; chosen by the sender"}
```

### Packet Too Big, PMTUD, and the 1280-byte floor

If a router may not split a packet that's too big for its outgoing link, what does it do? It drops the packet and tells the sender. The message is an **ICMPv6 Packet Too Big (PTB)**: Type `2`, Code `0` (RFC 4443 §3.2). It carries the 32-bit MTU of the narrow link, plus as much of the dropped packet as fits within 1280 bytes.

The sender caches that Path MTU per destination and shrinks future packets to fit. This is **PMTUD** (RFC 8201). Linux keeps the value for `net.ipv6.route.mtu_expires`, 600 seconds ([Linux route.c](https://github.com/torvalds/linux/blob/master/net/ipv6/route.c) sets 10*60*`HZ`). What shrinking means depends on the protocol:

- **TCP** makes its segments small enough to fit without fragmentation. The **Maximum Segment Size (MSS)** for the path becomes `1400 − 40 (IPv6) − 20 (TCP) = 1340` bytes. With the 12-byte TCP timestamps option in every segment, each carries `1328` bytes of data.
- **UDP and ICMPv6** can't resize a datagram that's already built, so the sender fragments it at the source, with the Fragment extension header.

There is a floor. Every IPv6 link MUST support an MTU of at least **1280 bytes** (RFC 8200 §5). If an interface's MTU is lowered below 1280, Linux disables IPv6 on that interface altogether (Part 2 shows it).

```figure
type: header
title: ICMPv6 Packet Too Big message
note: "Layout from RFC 4443 §3.2."
fields:
  - {name: Type, bits: 8, value: 2, about: "Message type 2: Packet Too Big"}
  - {name: Code, bits: 8, value: 0, about: "Always 0 for this message"}
  - {name: Checksum, bits: 16, about: "Covers the ICMPv6 message and an IPv6 pseudo-header"}
  - {name: MTU, bits: 32, highlight: true, about: "Maximum Transmission Unit of the link that could not carry the packet"}
  - {name: Invoking Packet, short: Invoking Pkt, bits: var, about: "As much of the packet that was too big as fits without exceeding 1280 bytes in the message"}
```

### PMTUD black holes, and the ICMPv6 a firewall must pass

PMTUD only works if the Packet Too Big reaches the sender. If a firewall between the narrow router and the sender drops ICMPv6 Type 2, the sender never learns the smaller Path MTU. Small packets succeed: the TCP handshake, a Hypertext Transfer Protocol (HTTP) `GET`, a short page.

Full-size data segments are silently dropped, again and again. This is a **PMTUD black hole** (RFC 2923).

RFC 4890 §4.3.1 lists the ICMPv6 traffic a firewall must not drop:

| Type | Message | Codes |
|---|---|---|
| 1 | Destination Unreachable | all |
| 2 | Packet Too Big | |
| 3 | Time Exceeded | 0 |
| 4 | Parameter Problem | 1 and 2 |
| 128, 129 | Echo Request and Echo Reply | |

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `next-header Fragment (44)` (`tcpdump`) | Base IPv6 header points to a Fragment extension header |
| `frag (0x...:0\|1448)` (`tcpdump`) | Fragment ID, byte offset (`0` = first fragment), and payload length (`1448` bytes, a multiple of 8) |
| `expires 5xxsec mtu 1400` (`ip -6 route get`) | Cached per-destination Path MTU learned from a PTB message and its remaining lifetime |
| `mtu 1400` (`show interface eth2`) | Link MTU configured on the FRR router's kernel interface |
| `icmp_type 2 ... dropped N` (`tc -s filter show`) | Ingress filter counter showing how many ICMPv6 Packet Too Big messages were dropped on `h2` |

## Part 1 — The header chain

### The idea

An IPv4 header has a variable-length options area, so every router had to work out where each
header ended. IPv6 fixed the
base header at 40 bytes, with no options at all.

Anything extra goes in an **extension header** between the base header and the payload. Each
header ends with a **Next Header** field saying what comes next, so a packet is a chain:

```mermaid
block-beta
  columns 3
  a["IPv6 header<br/>Next Header = 44"] b["Fragment header<br/>Next Header = 58"] c["ICMPv6<br/>echo request"]
```

| Next Header value | What follows | You'll meet it in |
|---|---|---|
| 0 | Hop-by-Hop Options: the only one meant for routers on the path (they may skip it unless configured to read it) | router alerts in multicast labs |
| 43 | Routing header: a list of places to visit | the SRv6 module |
| 44 | Fragment header | this lab |
| 60 | Destination Options: read only by the final receiver | rarely |
| 6, 17, 58 | the payload: TCP, UDP or ICMPv6 | everywhere |

A router forwarding the packet reads the 40-byte base header and nothing else (Hop-by-Hop aside).
Like a courier who reads only the address label, it never opens the parcel to see how it is
packed.

### See it happen

`h1` pings `r2`'s LAN address with 2000 bytes of data, more than any link here carries. **Predict:**
who splits the packet, `h1` or `r1`? And how many pieces cross the `r1–r2` link?

```bash on:h1
ip -6 route flush cache
tcpdump -lnvi eth1 -c8 'ip6 and not ip6 multicast' &
sleep 1; ping -6 -c2 -s 2000 2001:db8:2::1; sleep 1; kill %1
```

### What happened

`h1` split the packet itself. A 2000-byte ping payload plus 8 bytes of ICMPv6 header makes 2008 bytes
to fragment. Here is how `h1` cut it for its 1500-byte LAN:

1. Subtract the 40-byte IPv6 base header and the 8-byte Fragment header: 1452 bytes are left.
2. Every non-final fragment's length must be a multiple of 8 bytes (RFC 8200 §4.5), so round down to
   **1448** bytes for the first fragment.
3. Put the remaining 560 bytes in the second.

In the capture, each piece's base header says `next-header Fragment (44)`, followed by
`frag (0x…:0|1448)`. That is the fragment header's 32-bit **identification** (identical across every
piece of one packet), the **offset** of this piece (`0`) and its length (`1448`). The second piece
starts at offset `1448`, with the `M` (More Fragments) flag cleared. Only the first piece says
`ICMP6, echo request`. The rest carry no upper-layer header at all, which matters for firewalls
(Security lens).

The first ping didn't make it, and `r1` answered `packet too big, mtu 1400`. For the second ping, `h1`
recalculated against the 1400-byte Path MTU: `1400 − 40 − 8 = 1352`, already a multiple of 8. It sent
pieces of **1352** and **656** bytes instead, and its reply came back the same way. That's Part 2.

```show
title: h1 splits the 2,008-byte ping itself
text: The first and second ping in See it happen, payload 2000 bytes plus 8 bytes of ICMPv6 header.
tables:
  "h1: path MTU to 2001:db8:2::1":
    columns: [mtu, source]
    rows: [["1500", own LAN]]
simulate:
  - caption: Ping 1. h1 cuts 2,008 bytes into 1,448 + 560 and adds a Fragment header (Next Header 44) to each piece. Both pieces share one Identification.
    send:
      - {from: h1, to: r1, label: "frag 0|1448", color: "#e8590c", pdu: {proto: IPv6 + Fragment header, Source IP: "2001:db8:1::10", Destination IP: "2001:db8:2::1", Next Header: "44 (Fragment)", Identification: "same in both", Offset: "0", M flag: "1", Length: "1448"}, tag: [Offset, M flag]}
      - {from: h1, to: r1, label: "frag 1448|560", color: "#e8590c", at: 0.4, pdu: {proto: IPv6 + Fragment header, Next Header: "44 (Fragment)", Offset: "1448", M flag: "0", Length: "560"}, tag: [Offset, M flag]}
  - caption: The first piece is 1,496 bytes; r1's eth2 carries only 1,400. r1 doesn't fragment it again. It drops it and returns Packet Too Big.
    send:
      - {from: r1, to: r2, label: "1496 bytes", color: "#c92a2a", drop: "egress MTU 1400"}
      - {from: r1, to: h1, label: Packet Too Big, color: "#1c7ed6", at: 0.6, pdu: {proto: ICMPv6 Packet Too Big, Source IP: "2001:db8:1::1", Destination IP: "2001:db8:1::10", Type: "2", MTU: "1400"}, tag: [MTU]}
    tables: {"h1: path MTU to 2001:db8:2::1": {set: [["1400", "Packet Too Big"]]}}
  - caption: Ping 2. h1 now cuts 1,352 + 656 bytes. Both fit, r1 and r2 forward them unchanged, and only r2 reassembles.
    send:
      - {path: [h1, r1, r2], label: "frag 0|1352", color: "#2b8a3e"}
      - {path: [h1, r1, r2], label: "frag 1352|656", color: "#2b8a3e", at: 0.4}
```

```quiz
question: "Why does only the first fragment of h1's ping show ICMP6, echo request in tcpdump?"
choices:
  - text: "The ICMPv6 header sits in the first piece only; later pieces carry the Fragment header and raw data"
    correct: true
    why: "That's why firewalls that filter on ports or ICMP types struggle with non-first fragments."
  - text: "tcpdump only decodes the first packet of each ping"
    why: "tcpdump decodes every packet; the later pieces really have no upper-layer header."
  - text: "Each fragment carries a full copy of the ICMPv6 header, but tcpdump hides it"
    why: "Fragments split the payload, headers and all. Only the first piece has it."
```

```quiz
question: "Why did h1 cut the first fragment at 1,448 bytes rather than 1,452?"
choices:
  - text: "Every fragment except the last must be a multiple of 8 bytes, because the offset field counts in 8-byte units"
    correct: true
    why: "1500 − 40 − 8 = 1452, rounded down to a multiple of 8 gives 1448."
  - text: "Because 4 bytes are reserved for a checksum"
    why: "The Fragment header is 8 bytes and has no checksum. The 8-byte unit rule causes the rounding."
  - text: "Because the 1400-byte link needs a smaller piece"
    why: "h1 didn't know about that link yet; it used its own 1500-byte MTU on the first try."
```

## Part 2 — Routers never fragment: Packet Too Big

### The idea

An IPv4 router facing a packet too big for the next link could split it there. That was expensive
for the router, and one lost fragment meant the receiver threw the whole packet away. IPv6 forbids
it (RFC 8200 §5): **only the sender fragments**. A router that can't forward a packet drops it and
tells the sender with an ICMPv6 **Packet Too Big** message, carrying the MTU that would fit.

The sender stores that size for the destination and uses it from then on. That's **PMTUD** (RFC 8201): the path's smallest MTU is learned from the router that hits it.

```mermaid
sequenceDiagram
  participant h1
  participant r1
  participant r2
  h1->>r1: 1500-byte packet
  r1-->>h1: Packet Too Big, MTU 1400
  Note over h1: remember: 1400 to this destination
  h1->>r1: pieces of 1400 or less
  r1->>r2: forwarded unchanged
```

You saw it in Part 1. Now look at what `h1` stored:

```bash on:h1
ip -6 route get 2001:db8:2::1
```

```on:r1
show interface eth2
```

```vendors
ios-xe:
  cmd: show ipv6 interface GigabitEthernet0/0/1
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/ipv6/command/ipv6-s2.html
```

### What happened

`ip -6 route get` shows `expires 5xxsec mtu 1400`. The kernel made a temporary route exception
for this one destination, valid for 10 minutes. Then it forgets it and tries 1500 again, in case the
path changed. FRR's `show interface eth2` shows the `mtu 1400` the exception came from.

TCP gets the same benefit: when the stored MTU drops, the next segments are made smaller, so TCP
needs no fragments at all. Fragmenting is the fallback for protocols that can't resize, like a
large ping or a big Domain Name System (DNS) answer over UDP.

```show
title: h1 remembers the path MTU for 10 minutes
text: After the Packet Too Big in Part 1.
tables:
  "h1: route exceptions":
    columns: [destination, mtu, expires]
    rows: [["2001:db8:2::1", "1400", "about 600 s"]]
simulate:
  - caption: Every new packet for 2001:db8:2::1 is sized for 1,400 bytes. TCP makes its segments smaller; only protocols that can't resize, like a big ping, still fragment.
    send: [{path: [h1, r1, r2], label: "≤1400 bytes", color: "#2b8a3e"}]
  - caption: When the exception expires, h1 tries 1,500 again in case the path changed. If it hasn't, r1 sends another Packet Too Big.
    tables: {"h1: route exceptions": {del: ["2001:db8:2::1"]}}
    send:
      - {from: h1, to: r1, label: "1500 bytes", color: "#e8590c"}
      - {from: r1, to: h1, label: Packet Too Big, color: "#1c7ed6", at: 0.6}
```

```show
title: What h1 stored, and for how long
text: Step through Part 1's big ping on h1 again, then the route exception it leaves behind.
simplifies: The ping's summary lines and two fields of the route (metric, pref) are left out.
scene: {type: terminal, host: "h1", prompt: "#", from: "routing-ipv6-mtu Part 1, ping and ip on h1 (pyite/host), Linux mtu_expires 600"}
simulate:
  - caption: "The first 2,000-byte ping is too big for the 1,400-byte link. r1 answers Packet Too Big with mtu=1400. h1 fragments the second ping itself, and it gets a reply."
    run:
      cmd: ping -6 -c2 -W1 -s 2000 2001:db8:2::1
      out: |
        PING 2001:db8:2::1 (2001:db8:2::1) 2000 data bytes
        From 2001:db8:1::1 icmp_seq=1 Packet too big: mtu=1400
        2008 bytes from 2001:db8:2::1: icmp_seq=2 ttl=63 time=0.478 ms
      hl: {"Packet too big: mtu=1400": warn, "icmp_seq=2": ok}
  - caption: "The kernel keeps a route exception for this one destination: mtu 1400, expiring in 598 s. That's net.ipv6.route.mtu_expires, 600 s."
    run:
      cmd: ip -6 route get 2001:db8:2::1; sysctl net.ipv6.route.mtu_expires
      out: |
        2001:db8:2::1 from :: via 2001:db8:1::1 dev eth1 src 2001:db8:1::10 ... expires 598sec mtu 1400
        net.ipv6.route.mtu_expires = 600
      hl: {"expires 598sec mtu 1400": info, "= 600": info}
  - caption: "Eight seconds later it is counting down. When it reaches 0, h1 forgets the 1400 and tries full-size packets again, in case the path has changed."
    run:
      cmd: ip -6 route get 2001:db8:2::1
      out: "2001:db8:2::1 from :: via 2001:db8:1::1 dev eth1 src 2001:db8:1::10 ... expires 591sec mtu 1400"
      hl: {"expires 591sec": warn}
```

<details class="deeper"><summary>Going deeper: what a Packet Too Big carries, and the sender's rules</summary>

The message itself is simple (RFC 4443 §3.2): ICMPv6 Type `2`, Code `0`, a checksum, the 32-bit **MTU** of the link that refused the packet, and then as much of the refused packet as fits without the whole message passing 1,280 bytes. The quoted packet is how the sender matches the message to a destination, and for TCP to a connection.

The sender follows RFC 8201 §4–5:

- Lower its stored path MTU for that destination to the reported value, but never below 1,280.
- Keep that value for a while, then try larger packets again in case the path has changed. The RFC forbids trying sooner than 5 minutes after a Packet Too Big and recommends 10 minutes; Linux's `mtu_expires` of 600 s is that recommendation.
- Tell the transport layer, so TCP can shrink its segments and resend the lost data at once instead of waiting for a retransmission timeout.

The router side has costs too. RFC 4443 §2.4 requires a node to limit the rate of the ICMPv6 error messages it originates, so under a burst of oversized packets some senders may get no answer the first time and learn on a retry. This lab turns Linux's limit off on both routers (`net.ipv6.icmp.ratelimit=0` in `lab.yaml`) so every Packet Too Big is sent. On the Linux routers here, `ip -s link` and `nstat` counters show the drops; on other platforms, look for that platform's drop counters.

</details>

### What if a link is smaller than 1280 bytes?

PMTUD can't shrink forever. IPv6 requires every link to carry at least **1280 bytes** (RFC 8200
§5). A link that can't must split and reassemble below IP, invisibly. A sender never has to go
lower, and a forged Packet Too Big can't push it lower either. **Predict:** what does Linux do with
an interface set to 1200 bytes?

```bash on:r1
ip link set eth2 mtu 1200
ip -6 addr show dev eth2
ping -6 -c1 -W1 2001:db8:0:1::1
ip link set eth2 mtu 1400
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/1
     ipv6 mtu 1400
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/ipv6/command/ipv6-i3.html
```

`ip -6 addr` prints nothing: Linux switched IPv6 off on the interface rather than run it below the
minimum, and the ping fails. The last line puts 1400 back, IPv6 comes back on, and FRR reinstalls
the address within a second or two. Cisco's IPv6 command reference states the same floor for ipv6 mtu ([Cisco Internetwork Operating System (IOS) IPv6 commands](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipv6/command/ipv6-cr-book/ipv6-i3.html)).

```show
title: Below 1,280 bytes, IPv6 refuses to run
text: The test on r1's eth2 at the end of Part 2.
tables:
  "r1: eth2":
    columns: [mtu, IPv6]
    rows: [["1400", "2001:db8:0:1::/127"]]
simulate:
  - caption: Setting eth2 to 1,200 bytes goes below IPv6's 1,280-byte minimum. Linux turns IPv6 off on the interface and the ping to r2 fails.
    tables: {"r1: eth2": {set: [["1200", "off"]]}}
    send: [{from: r1, to: r2, label: ping, color: "#c92a2a", drop: "IPv6 off on eth2"}]
  - caption: Back at 1,400, IPv6 comes back and FRR reinstalls the address. No sender ever has to go below 1,280, so a forged Packet Too Big can't push it lower either.
    tables: {"r1: eth2": {set: [["1400", "2001:db8:0:1::/127"]]}}
    send: [{from: r1, to: r2, label: ping, color: "#2b8a3e"}]
```

```quiz
question: "A 1,500-byte IPv6 packet reaches r1, whose outgoing link carries 1,400. What does r1 do?"
choices:
  - text: "Drops it and sends ICMPv6 Packet Too Big with MTU 1400 back to the source address"
    correct: true
    why: "RFC 8200 forbids routers from fragmenting. Only the sender may split packets."
  - text: "Fragments it into pieces of 1,400 bytes or less"
    why: "That's what an IPv4 router may do. IPv6 routers never fragment."
  - text: "Forwards it anyway and lets r2 deal with it"
    why: "A link can't carry more than its MTU, so the packet can't be sent."
```

```quiz
question: "Why does h1 forget the 1,400-byte path MTU after about 10 minutes?"
choices:
  - text: "The path may have changed, so h1 probes with full size again in case a bigger MTU is now available"
    correct: true
    why: "If the small link is still there, one more Packet Too Big puts the exception back."
  - text: "To save memory, because route exceptions are expensive"
    why: "They're cheap; the timeout exists so the sender can find a bigger MTU later."
  - text: "Because r1 tells it to"
    why: "Packet Too Big carries no lifetime. The timeout is the host's own (RFC 8201)."
```

## Part 3 — When Packet Too Big never arrives

### The idea

PMTUD only works if the Packet Too Big message reaches the sender. If something on the way back
drops it, the sender never learns. It keeps sending packets that are too big, the router keeps
dropping them, and the connection hangs. Nothing is "down" and nothing logs an error. This is a
**PMTUD black hole**, and its usual cause is a firewall rule that "blocks ICMP".

The pattern gives it away. Small things work: the TCP handshake, a short web page, a ping. Large
transfers stall right after they start.

**Predict:** `h2`'s firewall lets in ping and neighbor discovery but drops every ICMPv6 error. Which
of these work: fetching the home page, the 200 kB download, a ping with 1452 bytes of data?

```bash on:h1
curl -6 -s -m 3 http://[2001:db8:2::10]:8080/
curl -6 -s -m 5 -o /dev/null -w 'got %{size_download} bytes\n' http://[2001:db8:2::10]:8080/big.bin
ping -6 -c3 -W1 -s 1452 2001:db8:2::10
```

```bash on:h2
tc -s filter show dev eth1 ingress
ip -6 route get 2001:db8:1::10
```

```show
title: The black hole
text: h2's full-size segments die at r2; r2's Packet Too Big dies at h2's filter.
simulate:
  - caption: "h1 asks for big.bin. The request is small, so after a normal TCP handshake it crosses r1 and r2 to h2 without trouble."
    send:
      - path: [h1, r1, r2, h2]
        label: "GET big.bin (small)"
        color: "#e8590c"
        pdu: {proto: HTTP GET over TCP, Source IP: "2001:db8:1::10", Destination IP: "2001:db8:2::10", Destination port: 8080}
        tag: [Destination port]
  - caption: "h2 starts sending the file in 1,500-byte packets, the size its own link allows. The r1–r2 link takes only 1,400, so r2 drops the packet."
    send:
      - {from: h2, to: r2, label: "1500-byte segment", color: "#c2255c", drop: "MTU 1400"}
  - caption: "r2 sends an ICMPv6 Packet Too Big, MTU 1400, back to h2. h2's filter drops every ICMPv6 error, so h2 never learns the smaller size."
    send:
      - from: r2
        to: h2
        label: "Packet Too Big: 1400"
        color: "#c92a2a"
        drop: "h2's filter"
        pdu: {proto: ICMPv6 Packet Too Big, Destination IP: "2001:db8:2::10", MTU: 1400}
        tag: [MTU]
  - caption: "h2 times out and resends the same 1,500-byte packet, which dies at r2 again. The download hangs: nothing is down and nothing logs an error."
    send:
      - {from: h2, to: r2, label: "retransmit, 1500 again", color: "#c2255c", drop: "MTU 1400"}
```

### What happened

The home page arrives: it fits in one small packet. The download prints `got 0 bytes` after five
seconds. The big ping gets no answer either: `h1`'s request learns its way through, but `h2`'s
1500-byte reply hits the same wall.

The evidence is on `h2`. In `tc -s filter show`, the filter with `icmp_type 2` (Packet Too Big)
shows `dropped` packets: `r2`'s messages arrived, and the filter threw them away. And
`ip -6 route get` shows no `mtu 1400` for `h1`, because `h2` never learned it. (This filter is Linux traffic
control (`tc`), standing in for the server team's firewall; any firewall rule has the same effect.)

Why didn't TCP avoid the problem? Each end announces the largest segment it can receive, its
MSS, based on its *own* link. Both say 1440 (1500 minus 60 bytes of headers). Neither end can see
the 1400-byte link in the middle.

```show
title: Why TCP's MSS doesn't save you
text: During the handshake each end announces the biggest segment it can receive, based on its own link.
simulate:
  - caption: h1 sends its synchronize (SYN) packet with MSS 1440 (1,500 minus 60 bytes of IPv6 and TCP headers). It knows nothing about the 1,400-byte link.
    send: [{path: [h1, r1, r2, h2], label: "SYN MSS 1440", color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: "2001:db8:1::10", Destination IP: "2001:db8:2::10", Dst port: "8080", MSS: "1440"}, tag: [MSS]}]
  - caption: h2 answers SYN-ACK with MSS 1440 too. Both ends now believe 1,500-byte packets are fine.
    send: [{path: [h2, r2, r1, h1], label: "SYN-ACK MSS 1440", color: "#1c7ed6", pdu: {proto: TCP SYN-ACK, Source IP: "2001:db8:2::10", Dst port: "(h1's port)", MSS: "1440"}, tag: [MSS]}]
  - caption: Only PMTUD can reveal the narrower link in the middle. With Packet Too Big blocked at h2, nothing ever will.
    send: [{from: h2, to: r2, label: "1500-byte segment", color: "#c92a2a", drop: "egress MTU 1400"}]
```

```show
title: The handshake and the download, as h2 captured them
text: Step through Part 3's download on h2's eth1, while h2's filter still drops Packet Too Big.
simplifies: "Five of the packets, with times from h2's capture; the neighbor discovery and the bare ACKs are left out. r2 is the router at the 1,400-byte link."
scene:
  type: ladder
  parties: [{h1: "h1 2001:db8:1::10"}, {r2: "r2"}, {h2: "h2 2001:db8:2::10"}]
  from: "routing-ipv6-mtu Part 3, tcpdump on h2 eth1 and tc -s filter on h2"
simulate:
  - caption: "h1's SYN offers mss 1440: its own 1,500-byte link minus 60 bytes of IPv6 and TCP headers. It knows nothing about the narrower link in the middle."
    send:
      - {from: h1, to: h2, label: "SYN, mss 1440", time: "0 ms", pdu: {proto: TCP SYN, Ports: 39944 > 8080, MSS: "1440", Window: "64800"}, tag: [MSS]}
  - caption: "h2 answers with mss 1440 too. Both ends now believe 1,500-byte packets are fine."
    send:
      - {from: h2, to: h1, label: "SYN-ACK, mss 1440", time: "+0.06 ms", pdu: {proto: TCP SYN-ACK, Ports: 8080 > 39944, MSS: "1440", Window: "64260"}, tag: [MSS]}
  - caption: "The small packets get through: h1's 92-byte GET, and h2's 205-byte answer, HTTP/1.0 200 OK."
    send:
      - {from: h1, to: h2, label: "GET /big.bin (92 bytes)", time: "+0.64 ms"}
      - {from: h2, to: h1, label: "200 OK (205 bytes)", time: "+4.48 ms"}
  - caption: "Then the file. h2's first full segment carries 1,428 bytes of data: with TCP's 32 bytes and IPv6's 40, a 1,500-byte packet. r2 can't send it over the 1,400-byte link."
    send:
      - {from: h2, to: r2, label: "1,428 data bytes = 1,500-byte packet", time: "+4.66 ms"}
    mark: {r2: {text: "too big for MTU 1400", tone: bad}}
  - caption: "r2's Packet Too Big messages never reach TCP on h2: its filter for icmp_type 2 counted 16 packets dropped. h1's curl gives up with got 0 bytes."
    send:
      - {from: r2, to: h2, label: "Packet Too Big, mtu 1400"}
    mark: {h2: {text: "filter: 16 dropped", tone: bad}, h1: {text: got 0 bytes, tone: bad}}
```

<details class="deeper"><summary>Going deeper: the black hole in time order, and three ways out</summary>

Here is what the download did before Task 1, step by step:

1. `h1` and `h2` complete the TCP handshake; each announces MSS 1440. Small packets, no problem.
2. `h1` sends the HTTP request, small again. `h2` sends the page headers and the first data segments, each a full 1,500 bytes.
3. `r2` can't forward them onto its 1,400-byte link. It drops each one and sends `h2` a Packet Too Big.
4. `h2`'s filter drops the Packet Too Big. `h2` never learns.
5. No acknowledgment comes, so `h2` retransmits the same full-size segment after its retransmission timeout, then again after double that, and so on. Every copy dies at `r2`. `curl` gives up at five seconds.

There are three ways out, from best to worst:

- **Let Packet Too Big through**, as you did. It fixes every protocol and costs nothing.
- **Black hole detection in TCP.** With `net.ipv4.tcp_mtu_probing = 1`, Linux enables TCP's own path MTU probing once it detects an ICMP black hole; 0 disables it and 2 always enables it. The shared TCP timer code applies the setting to IPv6 connections too.
- **MSS clamping on a router.** A router at the narrow link rewrites the MSS option in every TCP handshake it forwards to fit the link, so neither end ever sends a segment too big. Linux does it with a firewall rule (`TCPMSS --clamp-mss-to-pmtu` in iptables and ip6tables). The iptables manual documents the target; it only works for TCP and only for handshakes that pass through that router.

</details>

**Task 1.** Let Packet Too Big through `h2`'s filter. The filter's rule for it has preference 2:

```bash on:h2
tc filter del dev eth1 ingress pref 2
tc filter show dev eth1 ingress
```

Then download again, and look at what `h2` learned:

```bash on:h1
curl -6 -s -m 5 -o /dev/null -w 'got %{size_download} bytes\n' http://[2001:db8:2::10]:8080/big.bin
```

```bash on:h2
ip -6 route get 2001:db8:1::10
```

### What happened

`got 200000 bytes`. The first full-size segment still died at `r2`, but this time `r2`'s Packet
Too Big reached `h2`. `h2` stored `mtu 1400` for `h1` and resent the data in segments that fit:
`1328` bytes of payload each, which is the `1400` MTU minus `40` IPv6, `20` TCP and `12` bytes of
TCP timestamps option. The download paused for a fraction of a second, then ran at full speed. One ICMPv6 message type
was the difference between a working server and a broken one.

```show
title: After Task 1, the message gets through
text: Filter preference 2 (Packet Too Big) is gone from h2's ingress.
tables:
  "h2: route exceptions":
    columns: [destination, mtu]
    rows: []
simulate:
  - caption: h2's first full-size segment still dies on r2's 1,400-byte eth1, and r2 returns Packet Too Big.
    send:
      - {from: h2, to: r2, label: "1500-byte segment", color: "#c92a2a", drop: "egress MTU 1400"}
      - {from: r2, to: h2, label: Packet Too Big, color: "#1c7ed6", at: 0.6, pdu: {proto: ICMPv6 Packet Too Big, Source IP: "2001:db8:2::1", Destination IP: "2001:db8:2::10", Type: "2", MTU: "1400"}, tag: [Type, MTU]}
  - caption: This time the filter lets it in. h2 stores mtu 1400 for h1 and resends in 1,328-byte segments that fit.
    tables: {"h2: route exceptions": {set: [["2001:db8:1::10", "1400"]]}}
    send: [{path: [h2, r2, r1, h1], label: "1328-byte payload", color: "#2b8a3e"}]
```

```quiz
question: "The home page loads but the 200 kB download hangs, and pings with 1452 bytes of data fail. What's the cause here?"
choices:
  - text: "h2's filter drops Packet Too Big, so h2 never learns the 1,400-byte path MTU and its full-size packets keep dying"
    correct: true
    why: "Small packets fit everywhere; only large ones depend on PMTUD. That's a PMTUD black hole."
  - text: "The web server's port 8080 is blocked"
    why: "The home page arrives over that same port, so the port is open."
  - text: "r2 is dropping all of h2's traffic"
    why: "Small packets from h2 get through. Only the oversized ones are dropped."
```

```quiz
question: "Both ends announce MSS 1440 in the handshake. Why doesn't that avoid the problem?"
choices:
  - text: "Each end bases its MSS on its own link, so neither knows about the 1,400-byte link in the middle"
    correct: true
    why: "MSS describes what an end can receive, not the path. PMTUD is what finds the path's smallest link."
  - text: "Because MSS only applies to UDP"
    why: "MSS is a TCP option; it's in the SYN and SYN-ACK."
  - text: "Because routers rewrite MSS to 1500"
    why: "Some routers clamp MSS down on tunnels, but nothing here changes it."
```

## Part 4 — Which ICMPv6 to never filter

### The idea

Blocking all of ICMP was a bad habit in IPv4 too: it causes the same PMTUD black hole (RFC 2923). In IPv6 it
breaks even more: ICMPv6 carries neighbor discovery, PMTUD and the error messages hosts rely on.
RFC 4890 lists what a firewall must let through, and the errors head the list:

| Type | Message | Without it |
|---|---|---|
| 1 | Destination Unreachable | connections to a dead port hang until timeout instead of failing fast |
| 2 | Packet Too Big | the PMTUD black hole you just fixed |
| 3 | Time Exceeded | traceroute shows only `*`, and routing loops go unnoticed |
| 4 | Parameter Problem | a host never learns its packet had a header the receiver rejected |

An error message is a reply about a packet the host sent, so letting errors in
gives an attacker little: an error can't open a connection.

```mermaid
flowchart TD
  A["ICMPv6 arrives at h2"] --> B{"error message?<br/>types 1-4"}
  B -->|yes| C["let it in: it answers<br/>something h2 sent"]
  B -->|no| D{"echo or neighbor<br/>discovery?"}
  D -->|yes| C
  D -->|no| E["site policy decides"]
```

**Predict:** run a traceroute from `h2` back to `h1`. What do you expect to see, and why?

```bash on:h2
traceroute -6 -n -q1 -w1 -m4 2001:db8:1::10
```

Every hop is `*`. Traceroute sends packets with a hop limit of 1, 2, 3. Each router that drops
one replies with Time Exceeded (type 3), and the final host replies Destination Unreachable (type 1).
`h2` drops both.

**Task 2.** Remove the remaining drops (types 1, 3 and 4), so `h2`'s filter follows RFC 4890:

```bash on:h2
for t in 1 3 4; do tc filter del dev eth1 ingress pref $t; done
tc filter show dev eth1 ingress
traceroute -6 -n -q1 -w1 -m4 2001:db8:1::10
```

### What happened

Each probe's answer is an ICMPv6 error, so every hop depends on the filter you just changed. Step through the three probes:

```show
title: Traceroute needs ICMPv6 errors
text: h2 traceroutes back to h1 with hop limits 1, 2, 3.
simulate:
  - caption: The probe with hop limit 1 expires at r2, which returns Time Exceeded (type 3). Before Task 2, h2's filter drops it and the hop shows *.
    send:
      - {from: h2, to: r2, label: "hop limit 1", color: "#e8590c"}
      - {from: r2, to: h2, label: Time Exceeded, color: "#c92a2a", at: 0.6, drop: "filter: type 3", pdu: {proto: ICMPv6 Time Exceeded, Source IP: "2001:db8:2::1", Type/Code: 3 / 0}, tag: [Type/Code]}
  - caption: After Task 2, the hop limit 2 probe expires at r1, which answers from the interface it received the probe on, 2001:db8:0:1::.
    send:
      - {path: [h2, r2, r1], label: "hop limit 2", color: "#e8590c"}
      - {path: [r1, r2, h2], label: Time Exceeded, color: "#1c7ed6", at: 0.8, pdu: {proto: ICMPv6 Time Exceeded, Source IP: "2001:db8:0:1::", Type/Code: 3 / 0}, tag: [Source IP]}
  - caption: The last probe reaches h1, which has nothing listening on that UDP port and returns Destination Unreachable (type 1, port unreachable).
    send:
      - {path: [h2, r2, r1, h1], label: "hop limit 3", color: "#e8590c"}
      - {path: [h1, r1, r2, h2], label: Port Unreachable, color: "#2b8a3e", at: 1, pdu: {proto: ICMPv6 Destination Unreachable, Source IP: "2001:db8:1::10", Type/Code: 1 / 4}, tag: [Type/Code]}
```

The traceroute now shows `2001:db8:2::1`, then `2001:db8:0:1::` (`r1`, answering from the
interface it received the probe on), then `h1`. The filter is gone, but the "hardening" the
server team wanted is still possible. RFC 4890 doesn't say "allow all ICMPv6": §4.3.5 says some types should be dropped at site boundaries unless there is a good case, such as router renumbering.

```quiz
question: "Why is it fairly safe to let ICMPv6 error messages (types 1 to 4) into a server?"
choices:
  - text: "An error is only meaningful as a reply to a packet the server itself sent, so it can't be used to open a connection"
    correct: true
    why: "That's why RFC 4890 puts the error types at the top of its must-not-drop list."
  - text: "Because ICMPv6 is encrypted"
    why: "ICMPv6 has no encryption. Errors are safe because of what they can and can't do."
  - text: "Because routers never send errors to servers"
    why: "Routers send Packet Too Big and Time Exceeded to any source, servers included."
```

```quiz
question: "h2 drops ICMPv6 types 1 and 3 but allows 2. What does a traceroute from h2 show?"
choices:
  - text: "Only * at every hop, because the routers' Time Exceeded and h1's Destination Unreachable are both dropped"
    correct: true
    why: "Traceroute is built entirely on those two error types."
  - text: "The full path, because traceroute uses echo requests"
    why: "Linux traceroute uses UDP probes and depends on the error replies."
  - text: "Only the last hop"
    why: "The last hop's answer is type 1, which is dropped too."
```

<details class="deeper"><summary>Going deeper: RFC 4890's full list, sorted by what to do</summary>

RFC 4890 sorts every ICMPv6 type a firewall might see into groups. For a firewall that passes traffic *through* it (not addressed to itself):

| Group (RFC 4890 §4.3) | Types | Why |
|---|---|---|
| Must not drop | 1 (all codes), 2, 3 code 0, 4 codes 1–2, 128, 129 | Errors the transport depends on, and echo for connectivity checks |
| Normally should not drop | 3 code 1 (fragment reassembly timeout), 4 code 0 (bad header field) | Useful diagnostics with little risk |
| Will be dropped anyway | 130–132 and 143 (Multicast Listener Discovery), 133–137 (Neighbor Discovery) | Link-local messages: ND must arrive with Hop Limit 255 and MLD from a link-local source, so a router never forwards them |
| Drop unless there's a good reason (§4.3.5) | 138 (router renumbering), 139–140 (node information) | Management messages an outsider shouldn't send |

A firewall's rules for traffic addressed to the device itself are different: there, the Neighbor Discovery and Multicast Listener Discovery types must be allowed, or the device can't even resolve its neighbors.

The same thinking applies to IPv4, where ICMP type 3 code 4 (Fragmentation Needed) plays Packet Too Big's role for packets with the Don't Fragment bit set. Blocking it causes the identical black hole for IPv4 TCP.

</details>

## Security lens

- **Fragments can hide a port.** Only the first fragment carries the TCP or UDP header, as you saw
  in Part 1. A firewall that judges later fragments alone can't tell where they're going (RFC 8900 §3.4). RFC 7112
  requires the whole header chain in the first fragment, and RFC 8200 §4.5 says a first fragment that lacks it should be discarded.
- **Forged Packet Too Big.** An attacker can send one to make a host shrink its packets. The
  1280-byte minimum limits the damage: RFC 8201 §6 says a victim should never set its estimate below the IPv6 minimum link MTU.
- **Extension headers get dropped.** RFC 7872 measured how often packets with extension headers
  are dropped on the Internet, and where. RFC 8200 §4 says nodes along the path examine Hop-by-Hop Options only if configured to.
- **How you'd notice:** `tc -s filter show` (or your firewall's counters) for drops of ICMPv6
  errors, and `tcpdump 'ip6[6] == 44'` for fragments arriving where you don't expect them.

## Implementation notes

- **Linux forgets in 10 minutes.** A learned path MTU expires after `net.ipv6.route.mtu_expires`
  (600 s). `ip -6 route flush cache` forgets it now, which is how Part 1 starts clean.
- **The lab sets the MTUs.** FRR shows the kernel's interface MTU, so this lab sets the link MTUs at boot (`exec` in `lab.yaml`). Containerlab's default MTU on its veth links is 9500 bytes ([containerlab network docs](https://containerlab.dev/manual/network/)), which would hide the whole problem.
- **Routers rate-limit ICMPv6.** Linux spaces ICMPv6 errors to one peer by `net.ipv6.icmp.ratelimit` milliseconds; the kernel documentation lists a default of 100 and `0` disables the limit. The routers here set it to 0, so traceroutes answer every
  probe. RFC 4443 §2.4 says a node MUST limit the rate of ICMPv6 errors it originates.

## Summary

- The IPv6 base header is always 40 bytes. Optional features sit in extension headers, and each header's Next Header field says what follows, which makes a chain.
- IPv6 routers never fragment. Only the sender may split a packet, with a Fragment extension header in each piece.
- Every fragment except the last is a multiple of 8 bytes long, and only the first fragment carries the TCP, UDP or ICMPv6 header.
- A router that can't forward a packet because of its size drops it and sends an ICMPv6 Packet Too Big, which carries the MTU of the narrow link.
- The sender stores that path MTU for the destination and shrinks what it sends. Linux forgets the value after 10 minutes and tries the full size again.
- When a filter drops Packet Too Big, small packets work and large transfers hang. You found this black hole in the server's filter counters and fixed it by letting that one message type through.
- Each end's TCP segment size limit comes from its own link, so it doesn't reveal a narrower link in the middle of the path.
- Every IPv6 link must carry at least 1280 bytes, and the ICMPv6 error messages must pass a firewall.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Extension header | an optional header placed between the 40-byte base header and the payload | A fixed header, with extras chained behind it |
| Next Header | the 8-bit field that says what comes after the current header | A fixed header, with extras chained behind it |
| Fragment header | the 8-byte extension header the sender puts in each piece of a split packet | Only the sender may fragment |
| Fragment offset | where a piece's payload starts in the original packet, counted in 8-byte units | Only the sender may fragment |
| Packet Too Big (PTB) | the ICMPv6 type 2 message that reports a dropped packet and the MTU that would fit | Packet Too Big, PMTUD, and the 1280-byte floor |
| Path MTU Discovery (PMTUD) | learning the path's smallest MTU from Packet Too Big messages and shrinking packets to fit | Packet Too Big, PMTUD, and the 1280-byte floor |
| Maximum Segment Size (MSS) | the largest TCP segment an end can receive, announced in the handshake | Part 3 — When Packet Too Big never arrives |
| PMTUD black hole | a path where small packets pass but large ones vanish, because Packet Too Big never reaches the sender | PMTUD black holes, and the ICMPv6 a firewall must pass |
| MSS clamping | a router rewriting the MSS in each TCP handshake it forwards so that segments fit the link | Part 3 — When Packet Too Big never arrives |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-ipv6-mtu
```

## Further consideration

1. Tunnels make links narrower than the LANs at each end. If you can't fix every firewall on the
   Internet, what can the tunnel's router do so TCP never needs Packet Too Big? What does that
   leave broken for UDP?
2. A cloud load balancer receives Packet Too Big for a connection, but the connection lives on one
   of a hundred servers behind it. What has to happen for PMTUD to work, and what happens if it
   doesn't?
3. RFC 8899 lets a sender find the path MTU by probing with packets of growing size, without relying
   on ICMPv6 at all. What does it cost, and why isn't it the default for TCP?

## Reference

- [RFC 8200 §4 and §5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4): extension headers and the header chain, the 1280-byte minimum, fragmentation only at the source (Parts 1–2)
- [RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5): the Fragment header: identification, offset, M flag (Part 1)
- [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201.html): Path MTU Discovery for IPv6 (Part 2)
- [RFC 4443 §3](https://www.rfc-editor.org/rfc/rfc4443.html#section-3): ICMPv6 error messages, types 1–4 (Parts 2–4)
- [RFC 4890 §4.3](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3): ICMPv6 messages that must not be dropped (§4.3.1), and the full transit-traffic grouping of ICMPv6 types (§4.3.1–§4.3.5) (Concepts, Part 4 and its fold)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html): TCP problems with PMTUD, including black holes (Part 3)
- [RFC 7112](https://www.rfc-editor.org/rfc/rfc7112.html): the header chain must be in the first fragment (Security lens)
- [RFC 7872](https://www.rfc-editor.org/rfc/rfc7872.html): IPv6 packets with extension headers dropped on the Internet (Security lens)
- [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): packetization-layer PMTUD (Further consideration)
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): matching ICMPv6 type in a `tc` filter (Part 3)
- [RFC 8200 §4.1, §8.1](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.1): extension header order, upper-layer checksums with a pseudo-header (UDP checksum mandatory) (Concepts and its header fold)
- [RFC 6437](https://www.rfc-editor.org/rfc/rfc6437.html) and [RFC 2675](https://www.rfc-editor.org/rfc/rfc2675.html): the Flow Label; jumbograms (Concepts header fold)
- [RFC 4443 §2.4, §3.2](https://www.rfc-editor.org/rfc/rfc4443.html#section-3.2): Packet Too Big format and ICMPv6 rate limiting (Concepts, Part 2 fold)
- [RFC 8201 §4](https://www.rfc-editor.org/rfc/rfc8201.html#section-4): never below 1,280; no increase attempt sooner than 5 minutes, 10 minutes recommended (Part 2 fold); [§6](https://www.rfc-editor.org/rfc/rfc8201.html#section-6): forged Packet Too Big messages (Security lens)
- [RFC 8900 §3.4–3.5](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.4): IP fragmentation problems for stateless firewalls and ECMP (Concepts, Security lens)
- [Linux net/ipv6/route.c](https://github.com/torvalds/linux/blob/master/net/ipv6/route.c) and [net/ipv6/af_inet6.c](https://github.com/torvalds/linux/blob/master/net/ipv6/af_inet6.c): default mtu_expires of 10 minutes, ICMPv6 rate-limit default (Concepts, Implementation notes)
- [containerlab network documentation](https://containerlab.dev/manual/network/): default link MTU of 9500 bytes (Implementation notes)
- [iptables-extensions(8)](https://ipset.netfilter.org/iptables-extensions.man.html): the TCPMSS target and --clamp-mss-to-pmtu (Part 3 fold)
- [Cisco IOS IPv6 Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipv6/command/ipv6-cr-book/ipv6-i3.html): `ipv6 mtu` must not be below 1280 bytes (Part 2)
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `mtu_expires`, `icmp/ratelimit`, `tcp_mtu_probing` (0 off, 1 on black-hole detection) (Concepts, Implementation notes, Part 2 and Part 3 folds)
- Christopher A. Kent and Jeffrey C. Mogul, ["Fragmentation Considered Harmful"](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/dec/tech_reports/WRL-87-3.pdf), DEC Western Research Laboratory Research Report 87/3, December 1987; J. Mogul and S. Deering, [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html), November 1990: the case against fragmentation, and Path MTU Discovery built from it (Introduction)
- S. Bradner and A. Mankin, [RFC 1752](https://www.rfc-editor.org/rfc/rfc1752.html), "The Recommendation for the IP Next Generation Protocol", January 1995, §1 and §2: the recommendation of Simple Internet Protocol Plus, with its simplified header, as the basis (Introduction)
- S. Deering and R. Hinden, [RFC 1883 §1](https://www.rfc-editor.org/rfc/rfc1883.html#section-1), December 1995: the first IPv6 specification and its header-simplification rationale (Introduction; Concepts)
