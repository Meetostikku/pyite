# Headers, encapsulation, ports and MTU

Every time you load a web page, send a message or run a ping, your computer does not put raw text
onto the wire. It wraps the data inside a stack of small, structured headers, one per layer, and
hands the finished parcel to the network interface. This lesson walks through what sits inside each
header, how routers rewrite the outer wrapper while leaving the inner one intact, how ports keep
dozens of programs from colliding on one address, and what happens when a packet meets a link that
is too narrow.

## Encapsulation: wrapping data for the trip

Picture mailing a contract from an office in London to a colleague in Tokyo. You write the contract
(the application data), place it in an envelope marked with your colleague's department (the
transport layer), put that inside an outer envelope with the Tokyo building's street address (the
network layer), and drop it into a courier sack labelled only with the next sorting hub (the link
layer).

Networks do the same thing in bytes. As data moves down the sender's network stack, each layer
prepends its own **header** — a fixed layout of fields that tells the matching layer on the far end
what to do. Wrapping data in a header is **encapsulation**; stripping headers off on the way back
up at the receiver is **decapsulation**.

```mermaid
block-beta
  columns 5
  EH["Ethernet<br/>14 B"] IH["IPv4<br/>20 B"] TH["TCP<br/>20 B"] D["Application data"] FCS["FCS<br/>4 B"]
  F["Ethernet II frame (Layer 2)"]:5
  space I["IPv4 packet (Layer 3)"]:3 space
  space:2 T["TCP segment (Layer 4)"]:2 space
```

Each header includes a field that names the protocol riding directly inside it. An Ethernet header
carries an **EtherType** (`0x0800` for Internet Protocol version 4, IPv4; `0x0806` for Address
Resolution Protocol, ARP; `0x86DD` for IPv6). An IPv4 header carries a **Protocol** number (`1` for
Internet Control Message Protocol, ICMP; `6` for Transmission Control Protocol, TCP; `17` for User
Datagram Protocol, UDP). Without those tags, a receiver would see a stream of bits with no way to
tell which parser to run next.

## The Ethernet II frame (Layer 2)

On a local area network (LAN), devices exchange **frames**. Every Ethernet II frame defined by
Institute of Electrical and Electronics Engineers (IEEE) 802.3 starts with a 14-byte header and
ends with a 4-byte **Frame Check Sequence (FCS)**:

```figure
type: header
title: Ethernet II frame (IEEE 802.3)
fields:
  - {name: Destination MAC, bytes: 6, value: "1a:5d:01:ff:00:01", about: "Hardware address of the next interface on this wire"}
  - {name: Source MAC, bytes: 6, value: "aa:c1:ab:de:55:90", about: "Hardware address of the interface sending the frame"}
  - {name: EtherType, bytes: 2, value: "0x0800", highlight: true, about: "Which protocol is inside: 0x0800 IPv4, 0x0806 ARP"}
  - {name: Payload, bytes: "46-1500", about: "The packet carried; padded to 46 bytes if shorter"}
  - {name: Frame Check Sequence, short: FCS, bytes: 4, about: "CRC-32 that lets the receiver detect bit errors"}
```

| Field | Size | Purpose | Example |
|---|---|---|---|
| Destination Media Access Control (MAC) | 6 bytes (48 bits) | Hardware address of the next interface on this wire | `1a:5d:01:ff:00:01` |
| Source MAC | 6 bytes (48 bits) | Hardware address of the interface transmitting the frame | `aa:c1:ab:de:55:90` |
| EtherType | 2 bytes (16 bits) | Identifies the Layer 3 payload protocol | `0x0800` (IPv4) |
| Payload | 46 to 1,500 bytes | The encapsulated packet (padded with zeros if shorter than 46 bytes) | An 84-byte IPv4 ping |
| Frame Check Sequence (FCS) | 4 bytes (32 bits) | Cyclic Redundancy Check (CRC-32) to detect bit errors on the wire | Checked and stripped by the network card |

Notice two bounds. First, a standard Ethernet frame's payload must be at least 46 bytes so the whole
frame is at least 64 bytes (14 + 46 + 4), a legacy rule from shared coaxial cables so collisions
could be detected before transmission finished. Second, the standard maximum payload is 1,500
bytes, giving a 1,518-byte frame (or 1,522 bytes with a 4-byte Virtual LAN tag). If the FCS check
fails on arrival, the receiving hardware silently discards the frame.

## The IPv4 header (Layer 3)

Inside an Ethernet frame with EtherType `0x0800` sits an IPv4 packet (Request for Comments, RFC,
791). Without options, its header is 20 bytes long, arranged in five 32-bit rows:

```figure
type: header
title: IPv4 header without options (RFC 791)
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version"}
  - {name: Internet Header Length, short: IHL, bits: 4, value: 5, about: "Header size in 32-bit words: 5 means 20 bytes"}
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic priority marking for Quality of Service"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, about: "Lets routers signal congestion without dropping"}
  - {name: Total Length, bits: 16, about: "Header plus payload, in bytes"}
  - {name: Identification, bits: 16, about: "Shared by all fragments of one original packet"}
  - {name: Reserved, short: Rsv, bits: 1, about: "Must be zero"}
  - {name: Don't Fragment, short: DF, bits: 1, about: "Set: routers must drop rather than fragment"}
  - {name: More Fragments, short: MF, bits: 1, about: "Set on every fragment except the last"}
  - {name: Fragment Offset, bits: 13, about: "Where this fragment starts in the original packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Hop counter: each router subtracts 1"}
  - {name: Protocol, bits: 8, about: "What is inside: 1 ICMP, 6 TCP, 17 UDP", highlight: true}
  - {name: Header Checksum, bits: 16, about: "Protects the IPv4 header only"}
  - {name: Source Address, bits: 32, about: "Sender's IPv4 address"}
  - {name: Destination Address, bits: 32, about: "Final destination's IPv4 address"}
```

Every field has a concrete job when packets cross routers:

- **Version (4 bits) and Internet Header Length, IHL (4 bits):** Version is `4` for IPv4. IHL counts
  32-bit words in the header: `5` means 5 × 4 = 20 bytes (no options).
- **Differentiated Services Code Point (DSCP) (6 bits) and Explicit Congestion Notification (ECN)
  (2 bits):** Marks traffic priority for Quality of Service (QoS) and lets routers signal
  congestion without dropping packets.
- **Total Length (16 bits):** Size of the entire IPv4 packet (header plus payload) in bytes, up to
  65,535 bytes. An Ethernet link caps this at 1,500 bytes unless fragmented.
- **Identification (16 bits), Flags (3 bits) and Fragment Offset (13 bits):** Used when a packet is
  split into fragments. Bit 1 of Flags is the **Don't Fragment (DF)** bit; bit 2 is **More Fragments
  (MF)**. Every fragment of one original packet shares the same Identification number, and Fragment
  Offset tells the receiver where each piece belongs (in 8-byte units).
- **Time to Live (TTL) (8 bits):** A hop counter set by the sender — commonly `64` on Linux and
  macOS, `128` on Windows, and `255` on many network devices. Each router decrements it by 1.
- **Protocol (8 bits):** Names the next header (`1` = ICMP, `6` = TCP, `17` = UDP).
- **Header Checksum (16 bits):** Protects only the IPv4 header, not the payload. Because every
  router decrements TTL, every router must also recompute this checksum.
- **Source and Destination IP Addresses (32 bits each):** Identify the original sender and the final
  recipient, and stay unchanged from end to end (unless Network Address Translation, NAT, rewrites
  them).

## Hop by hop: what a router changes

When a packet crosses a path with two routers — say from a client (`192.168.1.10`) through `r1` and
`r2` to a web server (`198.51.100.10`) — the two layers play completely different roles.

```mermaid
sequenceDiagram
  participant C as client
  participant R1 as r1
  participant R2 as r2
  participant W as web
  C->>R1: Dst MAC: r1 · IP .1.10→.100.10 · TTL 64
  Note over R1: strip Ethernet, TTL 64→63,<br/>recompute checksum, new Ethernet
  R1->>R2: Dst MAC: r2 · IP .1.10→.100.10 · TTL 63
  Note over R2: strip Ethernet, TTL 63→62,<br/>recompute checksum, new Ethernet
  R2->>W: Dst MAC: web · IP .1.10→.100.10 · TTL 62
```

At every hop, the router performs five steps:

1. **Receive and validate:** Check the Ethernet FCS and verify the destination MAC matches its own
   interface. Strip the Ethernet header.
2. **Validate IPv4 and decrement TTL:** Verify the IPv4 header checksum. Subtract 1 from TTL. If TTL
   hits 0, drop the packet and send an ICMP **Time Exceeded** (Type 11, Code 0) error back to the
   source IP (RFC 1812 §5.3.1).
3. **Route lookup:** Look up the destination IP in the forwarding table to pick the outgoing
   interface and next-hop IP address.
4. **Recompute checksum:** Update the IPv4 header checksum to match the new TTL.
5. **Re-encapsulate:** Build a brand-new Ethernet header whose source MAC is the router's outgoing
   interface and whose destination MAC is the next hop's MAC, then transmit.

The rule to remember is simple: **IP addresses are end-to-end; MAC addresses are hop-by-hop.** If
you capture on three links along a path, you see the exact same source and destination IP addresses
on all three, three different pairs of MAC addresses, and a TTL that steps down by one on each leg.

## Transport headers: TCP, UDP and ports (Layer 4)

An IP address delivers a packet to the right machine, but one server can run a web server, a Secure
Shell (SSH) daemon and a Domain Name System (DNS) server all at once, while a laptop can hold twenty
browser tabs open to the same website. Layer 4 solves this with **port numbers** — 16-bit integers
from `0` to `65535`.

The Internet Assigned Numbers Authority (IANA, RFC 6335 §6) divides ports into three ranges:

| Range | Name | How it is used |
|---|---|---|
| `0`–`1023` | Well-known (system) ports | Standard services: SSH (`22`), Simple Mail Transfer Protocol (`25`), DNS (`53`), Dynamic Host Configuration Protocol (`67`/`68`), Hypertext Transfer Protocol (`80`), HTTP Secure (`443`) |
| `1024`–`49151` | Registered (user) ports | Assigned to specific applications and services (for example, `3306` for MySQL, `8080` for alternate HTTP) |
| `49152`–`65535` | Dynamic / ephemeral ports | Temporary source ports chosen by clients for outbound conversations (Linux uses `32768`–`60999` by default) |

Every TCP or UDP conversation is identified by a **4-tuple**: `(source IP, source port, destination
IP, destination port)` — or a **5-tuple** when the transport protocol (TCP vs UDP) is included.
Because each browser tab gets a distinct ephemeral source port, the server's replies return to the
exact tab that asked for them.

### UDP vs TCP on the wire

**UDP** (RFC 768) is the minimal transport. Its header is just 8 bytes: Source Port (16 bits),
Destination Port (16 bits), Length (16 bits) and Checksum (16 bits). UDP does no handshake, keeps no
connection state and never retransmits lost datagrams. That makes it fast and lightweight for single
request-reply lookups (like DNS) and real-time voice or video where a late packet is useless anyway.

```figure
type: header
title: UDP header (RFC 768)
fields:
  - {name: Source Port, bits: 16, highlight: true, about: "The sending program's port"}
  - {name: Destination Port, bits: 16, highlight: true, about: "The receiving program's port"}
  - {name: Length, bits: 16, about: "Header plus data, in bytes"}
  - {name: Checksum, bits: 16, about: "Detects a corrupted datagram"}
```

**TCP** (RFC 9293) starts with a 20-byte header (plus optional fields like Maximum Segment Size,
MSS) carrying Source and Destination Ports, a 32-bit **Sequence Number**, a 32-bit **Acknowledgement
Number**, control **Flags** (Synchronise `SYN`, Acknowledgement `ACK`, Finish `FIN`, Reset `RST`),
and a 16-bit **Receive Window**. Before sending application data, TCP runs a **three-way
handshake**:

1. Client sends `SYN` (picking its initial sequence number and advertising its MSS).
2. Server replies `SYN, ACK` (acknowledging the client's SYN and sending its own).
3. Client sends `ACK`. The connection is now open.

If nothing is listening on the destination TCP port, the server's operating system immediately replies
with a **RST** (reset) segment — the client sees "connection refused". If a firewall silently drops
the `SYN` instead, the client retransmits several times and eventually times out. On UDP, a closed
port triggers an ICMP **Port Unreachable** (Type 3, Code 3) error instead of a TCP RST.

## Maximum Transmission Unit (MTU) and Path MTU Discovery

Every link imposes a **Maximum Transmission Unit (MTU)**: the largest IP packet (header plus
payload) that fits inside one Layer 2 frame. Standard Ethernet has an MTU of **1,500 bytes**, which
leaves room for headers before application data begins:

| Protocol stack on a 1,500-byte Ethernet link | Header overhead | Largest payload in one packet |
|---|---|---|
| IPv4 (20 B) + ICMP (8 B) | 28 bytes | **1,472 bytes** |
| IPv4 (20 B) + UDP (8 B) | 28 bytes | **1,472 bytes** |
| IPv4 (20 B) + TCP (20 B) | 40 bytes | **1,460 bytes** (the default TCP MSS) |

Now suppose a middle link — a tunnel, a Virtual Private Network (VPN) or a narrow wide area network (WAN) circuit — has
an MTU of **1,400 bytes**. A worked example shows the new budget: 1,400 − 20 (IPv4) − 8 (ICMP) =
**1,372 bytes** of ICMP payload, or 1,400 − 20 (IPv4) − 20 (TCP) = **1,360 bytes** of TCP data.

When a 1,500-byte packet arrives at the router facing that 1,400-byte link, one of two things
happens:

- **DF bit clear (`0`):** The router splits the IPv4 packet into two smaller fragments, copies the
  IPv4 header onto each, sets the More Fragments flag on the first and the Fragment Offset on the
  second, and sends both. Reassembly is expensive and fragile — losing one fragment drops the entire
  original packet.
- **DF bit set (`1`):** The router drops the packet and returns an ICMP **Destination Unreachable —
  Fragmentation Needed and DF Set** (Type 3, Code 4) message carrying the **Next-Hop MTU** (`1400`)
  per RFC 1191. The sender caches `1400` for that destination and shrinks future packets to fit.
  This is **Path MTU Discovery (PMTUD)**.

## What goes wrong

- **PMTUD black holes (RFC 2923):** If a firewall blocks all ICMP traffic, the router's Type 3 Code
  4 "Fragmentation Needed" message never reaches the sender. Small packets (pings, TCP handshakes)
  succeed, while large transfers silently stall.
- **Refused vs timed out:** Receiving an instant TCP `RST` (or ICMP Port Unreachable for UDP) proves
  the network delivered the packet and the service is not listening. A silent timeout points to a
  routing break, a down host or a firewall dropping packets.
- **Routing loops and TTL expiry:** If two routers point at each other for the same destination, a
  packet bounces between them until TTL reaches zero and triggers ICMP Time Exceeded — loud in a
  capture, and fatal to reachability.

## Check your understanding

1. A packet leaves a Linux host with TTL 64 and crosses three routers before reaching a server. What
   TTL does the server see, and which fields in the Ethernet and IPv4 headers changed along the way?

   <details class="deeper"><summary>Answer</summary>

   The server sees TTL 61 (64 − 3). On every hop, the Ethernet source and destination MAC addresses
   were rewritten for the new link, and inside the IPv4 header only the TTL and the Header Checksum
   changed. The source and destination IP addresses stayed the same end to end.

   </details>

2. A path has a bottleneck link with an MTU of 1,420 bytes. What is the largest ICMP payload and the
   largest TCP payload (without IP or TCP options) that can cross it without fragmenting?

   <details class="deeper"><summary>Answer</summary>

   Subtract the headers from 1,420 bytes. For ICMP: 1,420 − 20 (IPv4) − 8 (ICMP) = 1,392 bytes. For
   TCP: 1,420 − 20 (IPv4) − 20 (TCP) = 1,380 bytes.

   </details>

3. You try to connect to TCP port 8080 on a server. In test A the client immediately prints
   "connection refused"; in test B it hangs for 30 seconds and times out. What happened on the wire
   in each case?

   <details class="deeper"><summary>Answer</summary>

   In test A, the server received the TCP SYN and replied immediately with a TCP RST because no
   program was listening on port 8080. In test B, no reply ever came back — either the SYN was
   dropped by a firewall or routing failed on the forward or return path.

   </details>

4. Why does Ethernet carry an EtherType field and IPv4 carry a Protocol field?

   <details class="deeper"><summary>Answer</summary>

   Each layer's header must tell the receiver which protocol is encapsulated inside its payload so
   the receiver hands the bytes to the right parser — for example, `0x0800` tells Ethernet the
   payload is IPv4, and Protocol `6` tells IPv4 the payload is TCP.

   </details>

## Where you'll see this

- `basics-packets`: inspect Ethernet, IPv4, ICMP, TCP and UDP headers live, watch TTL step down
  across two routers, trigger a TCP RST and measure a 1,400-byte bottleneck with PMTUD.
- `basics-ethernet-arp`: examine the 14-byte Ethernet header, EtherType `0x0806` and MAC address
  structure in detail.
- `basics-ping-traceroute`: use TTL expiry (ICMP Type 11) and Port Unreachable (Type 3 Code 3) to
  map a network path.
- `tshoot-mtu-blackholes`: diagnose and fix a real PMTUD black hole.
