# MTU, fragmentation, PMTUD, and encapsulation

Most network outages break everything at once. A **Maximum Transmission Unit (MTU) black hole** is
sneakier: pings succeed, Secure Shell (SSH) logins open, and small web pages load, yet the moment a
user downloads a file or runs a backup, the connection freezes with zero bytes delivered. This
lesson explains why packet size limits exist, how IPv4 and IPv6 discover them, what happens when
tunnels add extra headers, and how hosts and routers cope when error messages are blocked.

## Link MTU, packet size, and segment size

Every Layer 2 link has a **Maximum Transmission Unit (MTU)**: the largest Layer 3 Internet Protocol
(IP) packet (in bytes) that fits inside one Layer 2 frame's payload. On standard Ethernet, the MTU
is **1,500 bytes** (the 14-byte Ethernet header and 4-byte Frame Check Sequence sit outside that
count). Wide Area Network (WAN) circuits, Point-to-Point Protocol over Ethernet (PPPoE) links, and
tunnels frequently have a smaller MTU.

Inside that IP packet sit the IP header, the transport header, and the application payload:

- **IPv4 TCP:** 20-byte Internet Protocol version 4 (IPv4) header + 20-byte Transmission Control
  Protocol (TCP) header (with no options) = 40 bytes of headers. On a 1,500-byte Ethernet Local
  Area Network (LAN), the largest TCP data payload is `1,500 − 40 = 1,460` bytes. That value is
  the **Maximum Segment Size (MSS)** (Request for Comments (RFC) 6691).
- **IPv6 TCP:** 40-byte Internet Protocol version 6 (IPv6) header + 20-byte TCP header = 60 bytes
  of headers. On a 1,500-byte Ethernet link, the default MSS is `1,500 − 60 = 1,440` bytes.
- **ICMP probes:** an IPv4 Internet Control Message Protocol (ICMP) Echo Request carries a 20-byte
  IPv4 header + 8-byte ICMP header = 28 bytes of overhead, so a 1,472-byte ping payload makes a
  1,500-byte IPv4 packet. An IPv6 ICMPv6 Echo Request carries a 40-byte IPv6 header + 8-byte ICMPv6
  header = 48 bytes of overhead, so a 1,452-byte payload makes a 1,500-byte IPv6 packet.

```figure
type: stack
title: What fills a 1,500-byte IPv4 packet carrying TCP (headers 20 + 20, data 1,460)
layers:
  - {name: IPv4 header, bytes: 20, group: "1,500-byte packet (the MTU)"}
  - {name: TCP header, bytes: 20, group: "1,500-byte packet (the MTU)"}
  - {name: TCP data (MSS), bytes: 1460, highlight: true, about: "Maximum Segment Size: the most data one segment carries"}
```

```figure
type: stack
title: What fills a 1,500-byte IPv6 packet carrying TCP (headers 40 + 20, data 1,440)
layers:
  - {name: IPv6 header, bytes: 40, group: "1,500-byte packet (the MTU)"}
  - {name: TCP header, bytes: 20, group: "1,500-byte packet (the MTU)"}
  - {name: TCP data (MSS), bytes: 1440, highlight: true, about: "Maximum Segment Size: the most data one segment carries"}
```

During the TCP three-way handshake, each side advertises its MSS in a TCP option inside the `SYN`
and `SYN-ACK` segments. Crucially, each host calculates its MSS from its **own local interface
MTU**—it has no idea whether a narrower link sits three hops away in the middle of the network.

## Fragmentation: IPv4 versus IPv6

What happens when a router receives a 1,500-byte IP packet that must leave out a 1,460-byte link?

- **IPv4 (RFC 791):** the IPv4 header contains an **Identification** field (16 bits), a
  **Don't Fragment (DF)** flag, a **More Fragments (MF)** flag, and a **Fragment Offset** (13 bits,
  in 8-byte units). If `DF = 0`, the router can slice the packet into smaller fragments and let the
  destination reassemble them. If `DF = 1`, the router is forbidden to fragment; it must drop the
  packet and tell the sender. Modern Linux TCP sets `DF = 1` on every segment because in-network
  fragmentation wastes router Central Processing Unit (CPU) cycles, fails if any single fragment is lost, and confuses firewalls and
  load balancers.
- **IPv6 (RFC 8200 §4.5):** IPv6 eliminated router fragmentation completely. Routers **never**
  fragment forwarded IPv6 packets—there is no DF bit because "don't fragment" is always on. Every
  IPv6 link must support an MTU of at least **1,280 bytes** (RFC 8200 §5), and only the originating
  host may fragment (using a Fragment Extension Header) if it chooses.

## Path MTU Discovery (PMTUD) step by step

Because hosts only know their first-hop MTU, the network uses **Path MTU Discovery (PMTUD)** to
shrink packets dynamically to the smallest MTU along the whole path—the **Path MTU (PMTU)**.

- **IPv4 PMTUD (RFC 1191):** the sender transmits packets with `DF = 1`. When a router faces an
  egress link smaller than the packet, it drops the packet and sends back an **ICMP Type 3, Code 4
  (Destination Unreachable: Fragmentation Needed and DF Set)** message. The low 16 bits of the
  message's unused header word carry the **Next-Hop MTU** of the narrower link.
- **IPv6 PMTUD (RFC 8201):** when a router cannot fit an IPv6 packet onto its egress link, it drops
  the packet and sends back an **ICMPv6 Type 2, Code 0 (Packet Too Big, PTB)** message carrying a
  32-bit **MTU** field.

```mermaid
sequenceDiagram
  participant S as Sender (1500 B)
  participant R as Bottleneck router (1460 B)
  participant D as Receiver
  S->>R: TCP data (1500 B, DF=1)
  R--xD: Dropped (1500 > 1460)
  R->>S: ICMP Type 3 Code 4 / ICMPv6 Type 2 (MTU=1460)
  Note over S: Cache PMTU=1460 for D
  S->>R: TCP data (1460 B, DF=1)
  R->>D: Forwarded cleanly
```

The two error messages in the sequence above look like this. First the IPv4 one, ICMP
Destination Unreachable with code 4, "Fragmentation Needed and DF set" (RFC 792, with the Next-Hop
MTU field from RFC 1191 section 4):

```figure
type: header
title: ICMP Destination Unreachable, code 4 (RFC 792, RFC 1191), reporting a 1460-byte next hop
fields:
  - {name: Type, bits: 8, value: 3, about: "Destination Unreachable"}
  - {name: Code, bits: 8, value: 4, about: "Fragmentation needed and Don't Fragment set"}
  - {name: Checksum, bits: 16, about: "Error check over the whole ICMP message"}
  - {name: Unused, bits: 16, about: "Must be zero"}
  - {name: Next-Hop MTU, bits: 16, value: 1460, highlight: true, about: "Largest packet, in bytes, the next link can carry"}
  - {name: Original datagram, bytes: var, value: "IP header + first 8 bytes", about: "Start of the dropped packet, so the sender can tell which connection it was"}
```

Then the IPv6 one, ICMPv6 Packet Too Big (RFC 4443 section 3.2), where the MTU field is 32 bits
wide:

```figure
type: header
title: ICMPv6 Packet Too Big (RFC 4443), reporting a 1460-byte next hop
fields:
  - {name: Type, bits: 8, value: 2, about: "Packet Too Big"}
  - {name: Code, bits: 8, value: 0, about: "Always 0; set by the sender, ignored by the receiver"}
  - {name: Checksum, bits: 16, about: "Error check over the message and an IPv6 pseudo-header"}
  - {name: MTU, bits: 32, value: 1460, highlight: true, about: "Largest packet, in bytes, the next link can carry"}
  - {name: Original packet, bytes: var, value: "as much as fits in 1280 bytes", about: "Start of the dropped packet, so the sender can tell which connection it was"}
```

When the sender receives that error, its operating system validates the quoted header, **caches**
the smaller PMTU for that destination IP in its routing cache (for 10 minutes by default on Linux),
shrinks the TCP segment size, and retransmits. Subsequent packets cross the bottleneck cleanly.

Notice one subtle detail about where that ICMP error originates: the bottleneck router *generates*
it locally. On a Linux router, a packet generated by the router itself traverses the local **output**
firewall hook, whereas a packet merely passing through a transit router traverses the **forward**
hook. Either hook can accidentally drop PMTUD errors.

## How MTU black holes happen

PMTUD relies completely on ICMP Type 3 Code 4 (IPv4) or ICMPv6 Type 2 (IPv6) reaching the original
sender. When a firewall along the return path—or on the sender or bottleneck router itself—drops
those ICMP messages, the feedback loop breaks:

1. Small packets (pings, Domain Name System (DNS) queries, TCP `SYN` / `SYN-ACK` at ~60 bytes)
   sail through the narrower link without trouble.
2. The sender finishes the TCP handshake and sends its first full-sized data segment (1,500 bytes,
   `DF = 1`).
3. The bottleneck router drops it and sends an ICMP error—which a firewall silently discards.
4. The sender hears nothing, assumes packet loss, and retransmits the **exact same 1,500-byte
   segment** again and again until TCP times out.

Because of this failure mode, **RFC 4890 §4.3.1** explicitly recommends permitting ICMPv6 Type 2
(Packet Too Big) unconditionally through every firewall.

### Coping without ICMP: PLPMTUD

Modern stacks also implement **Packetization Layer Path MTU Discovery (PLPMTUD)** (RFC 4821 for
TCP, RFC 8899 for datagram transports like QUIC — historically Quick UDP Internet Connections, RFC
9000, built over User Datagram Protocol (UDP)). Instead of trusting ICMP alone, the transport
layer detects repeated black-holed retransmissions and probes downward with smaller segments until
acknowledgements return. PLPMTUD is a valuable safety net, but it is slow to react, disabled by
default on many hosts, and still no substitute for working ICMP or proper MTU engineering.

## Encapsulation overhead in overlays

Overlay tunnels wrap an entire inner IP packet inside an outer header so it can ride across an
underlay network. Every byte of outer header comes straight out of the inner packet's budget:

| Encapsulation | Typical outer overhead (IPv4 underlay) | Inner IP MTU on a 1,500 B underlay | Safe IPv4 TCP MSS (inner MTU − 40) |
|---|---|---|---|
| None (native IPv4) | 0 B | 1,500 B | 1,460 B |
| IP-in-IP (RFC 2003) | 20 B (outer IPv4) | 1,480 B | 1,440 B |
| Generic Routing Encapsulation (GRE, RFC 2784) | 24 B (20 B IPv4 + 4 B GRE) | 1,476 B | 1,436 B |
| Virtual Extensible LAN (VXLAN, RFC 7348) | 50 B (20 B IPv4 + 8 B UDP + 8 B VXLAN + 14 B inner Eth) | 1,450 B | 1,410 B |
| IPsec Encapsulating Security Payload (ESP) tunnel | ~56–73 B (depends on cipher, padding, and Network Address Translation (NAT) Traversal) | ~1,427–1,444 B | ~1,387–1,404 B |

### Worked byte-budget example (neutral 1,500-byte underlay)

Suppose a GRE tunnel runs across a 1,500-byte Ethernet underlay (with no optional GRE checksum or
key fields, so the GRE header is 4 bytes and the outer IPv4 header is 20 bytes):

```mermaid
block-beta
  columns 4
  A["Outer IPv4<br/>20 B"] B["GRE<br/>4 B"] C["Inner IPv4 + TCP<br/>40 B"] D["TCP payload<br/>1,436 B"]
```

- Outer underlay MTU: **1,500 bytes**
- Subtract encapsulation overhead (20 B outer IPv4 + 4 B GRE): `1,500 − 24 = 1,476` bytes inner IP
  MTU.
- Subtract inner IPv4 (20 B) + TCP (20 B) headers: `1,476 − 40 = 1,436` bytes maximum TCP payload
  (MSS).

If the underlay itself has a smaller MTU—say a WAN link narrower than 1,500 bytes—you start the
subtraction from **that** underlay MTU, not 1,500. And if the tunnel interface's configured MTU is
left higher than the underlay allows, the tunnel head-end wraps an oversized outer packet that
subsequently gets dropped by a downstream core router.

## TCP MSS clamping

Sometimes you cannot fix PMTUD end to end: a legacy server's firewall drops ICMP Fragmentation
Needed and cannot be changed, or an external network strips ICMP errors. For TCP traffic, a router
at the tunnel or WAN edge can prevent oversized segments before data ever starts flowing using
**TCP MSS clamping**.

During the three-way handshake, the edge router intercepts `SYN` and `SYN-ACK` packets crossing the
constrained interface and rewrites the TCP MSS option downward to `effective IP MTU − 40` (for
IPv4) or `effective IP MTU − 60` (for IPv6). Both endpoints then honour the smaller MSS from the
first data segment onward, so no packet ever exceeds the bottleneck MTU and PMTUD is never needed.

Clamping has one major limitation: it only works for **TCP**, because only TCP negotiates an MSS
option in its handshake. UDP and QUIC carry no TCP MSS option; they still rely on PMTUD, PLPMTUD,
or an accurately sized tunnel MTU.

## How to recognise and isolate an MTU fault

When a ticket says "pings work and logins connect, but transfers hang":

1. **Test with sized DF probes:** send an ICMP or ICMPv6 probe with Don't Fragment set and a large
   payload. Binary-search the payload size until you find the largest size that succeeds; add 28
   bytes (IPv4) or 48 bytes (IPv6) to get the exact Path MTU.
2. **Watch the ICMP return path:** capture ICMP / ICMPv6 on the bottleneck router's ingress
   interface and hop by hop back toward the sender. Confirm whether Fragmentation Needed / Packet
   Too Big is generated, leaves the bottleneck router, and reaches the sender.
3. **Flush cached PMTU entries** before re-testing, so a 10-minute-old cached value does not hide a
   current failure.
4. **Check encapsulation math and TCP MSS options:** on an overlay, subtract the outer header size
   from the smallest underlay MTU, check the tunnel interface MTU, and inspect the `mss` option in
   captured `SYN` and `SYN-ACK` frames.

## Check your understanding

1. A host on a 1,500-byte Ethernet LAN sends an IPv4 ping with a 1,400-byte payload. What is the
   total IPv4 packet size on the wire?

   <details class="deeper"><summary>Answer</summary>

   1,428 bytes: 20 bytes for the IPv4 header + 8 bytes for the ICMP header + 1,400 bytes of
   payload.

   </details>

2. Why can an IPv4 packet with `DF = 0` survive a narrow link where an identical-sized IPv6 packet
   is dropped?

   <details class="deeper"><summary>Answer</summary>

   IPv4 routers are permitted to fragment packets when `DF = 0`. IPv6 routers never fragment
   forwarded packets (RFC 8200 §4.5); they always drop oversized packets and return ICMPv6 Type 2
   (Packet Too Big).

   </details>

3. A GRE tunnel (24 bytes of outer IPv4 + GRE overhead) runs over a 1,460-byte underlay link. What
   is the largest inner IPv4 packet that crosses without outer fragmentation, and what is the
   matching IPv4 TCP MSS?

   <details class="deeper"><summary>Answer</summary>

   Inner IPv4 MTU: `1,460 − 24 = 1,436` bytes. Matching IPv4 TCP MSS: `1,436 − 40 = 1,396` bytes.

   </details>

4. You enable TCP MSS clamping on a tunnel edge router and TCP downloads start working immediately,
   but a large UDP video stream over the same tunnel still fails. Why?

   <details class="deeper"><summary>Answer</summary>

   MSS clamping only rewrites the TCP MSS option in `SYN` and `SYN-ACK` packets. UDP has no
   handshake and no MSS option, so oversized UDP datagrams still hit the link MTU and require
   working PMTUD or application-level PLPMTUD.

   </details>

## Where you'll see this

- `tshoot-mtu-blackholes`: isolating broken IPv4 PMTUD, broken IPv6 Packet Too Big, and a GRE
  overlay black hole behind a locked-down firewall.
- `tshoot-capstone`: diagnosing an overlay MTU black hole layered on top of a constrained core
  after repairing the underlay and tunnel.
