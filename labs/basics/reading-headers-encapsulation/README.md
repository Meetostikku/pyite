# Headers, encapsulation, ports and MTU

## Introduction

**What this lesson is about.** Every time you load a web page, send a message or run a ping, your computer does not put raw text
onto the wire. It wraps the data inside a stack of small, structured headers, one per layer, and
hands the finished parcel to the network interface. This lesson walks through four things:

- what sits inside each header;
- how routers rewrite the outer wrapper and leave the inner one intact;
- how ports keep dozens of programs from colliding on one address;
- what happens when a packet meets a link that is too narrow.

**Where it came from.** The Internet Protocol version 4 (IPv4) header at the center of this lesson is
defined in Request for Comments (RFC) 791, the September 1981 specification edited by Jon Postel
([RFC 791](https://www.rfc-editor.org/rfc/rfc791.html)). Two of its fields have a history that only
makes sense once you know what they do, so each story waits in its section: why a hop counter is
called Time to Live, in "The IPv4 header", and how hosts learned a path's packet size limit, in
"Maximum Transmission Unit (MTU) and Path MTU Discovery".

**Where this lesson fits.** The module's first lesson, `basics-primer`, named the jobs a host does
to send one packet. This reading opens the packet itself, header by header. Its lab is
`basics-packets`, where you find every field in a live capture, and `basics-reading-addressing-arp`
comes next.

## Before you start

This lesson assumes the ideas from the start-here lessons and from Network basics, the lesson that
opens this module:

- **Devices:** a switch joins the hosts of one network, and a router joins different networks.
- **Layers:** data travels in packets, and packets travel inside frames.
- **Addresses:** an Internet Protocol (IP) address names a host, and a host sends traffic for other
  networks to its default gateway.
- **Bits, bytes and hex:** a byte is 8 bits, and you can read a value such as 0x0800 as hexadecimal.

## Encapsulation: wrapping data for the trip

Picture mailing a contract from an office in London to a colleague in Tokyo:

1. You write the contract. That's the application data.
2. You put it in an envelope marked with your colleague's department. That's the transport layer.
3. That envelope goes inside an outer one with the Tokyo building's street address. That's the
   internet layer (layer 3).
4. You drop it into a courier sack labeled only with the next sorting hub. That's the link layer
   (layer 2).

Networks do the same thing in bytes. As data moves down the layers on the sender, each layer adds
its own **header** to the front. A header is a fixed layout of fields that tells the matching layer
on the far end what to do.

Wrapping data in a header is **encapsulation**. Stripping the headers off
again, on the way back up at the receiver, is **decapsulation**.

```play
zoom: next
say: >-
  Every time you load a web page or run a ping, your computer doesn't put raw text onto the wire. It wraps
  the data in a stack of small headers, one per layer. Picture mailing a contract from an office in London
  to a colleague in Tokyo. You write the contract: that's the application data. You put it in an envelope
  marked with your colleague's department: that's the transport layer. That envelope goes inside an outer
  one with the Tokyo building's street address: that's the internet layer, layer 3. And you drop it into a
  courier sack labeled only with the next sorting hub: that's the link layer, layer 2.
mark: [(none), (none), ~, Application data, "TCP segment (Layer 4)", "IPv4 packet (Layer 3)", "Ethernet II frame (Layer 2)"]
```

```mermaid
block-beta
  columns 5
  EH["Ethernet<br/>14 B"] IH["IPv4<br/>20 B"] TH["TCP<br/>20 B"] D["Application data"] FCS["FCS<br/>4 B"]
  F["Ethernet II frame (Layer 2)"]:5
  space I["IPv4 packet (Layer 3)"]:3 space
  space:2 T["TCP segment (Layer 4)"]:2 space
```

```play
zoom: same
say: >-
  Networks do the same thing in bytes. As data moves down the layers on the sender, each layer adds its own
  header to the front. A header is a fixed layout of fields that tells the matching layer on the far end what
  to do. Here TCP adds a 20-byte header, IPv4 adds 20 bytes, and Ethernet adds 14 bytes in front and a
  4-byte FCS at the end. Wrapping data in a header is encapsulation. Stripping the headers off again, on the
  way back up at the receiver, is decapsulation.
mark: [(none), [TCP20 B, IPv420 B, Ethernet14 B], ~, [TCP20 B, IPv420 B, Ethernet14 B, FCS4 B], (none), ~]
```

Each header includes a field that names the protocol riding directly inside it. Without that tag, a
receiver would see a stream of bits with no way to tell which parser to run next.

```play
zoom: next
say: >-
  Each header includes a field that names the protocol riding directly inside it. Without that tag, a
  receiver would see a stream of bits with no way to tell which parser to run next. In the Ethernet header
  that field is the EtherType: zero x, zero eight zero zero means IPv4 is inside, zero x, zero eight zero
  six means ARP, and zero x, eight six D D means IPv6. In the IPv4 header it's the Protocol field: 1 means
  ICMP, 6 means TCP, and 17 means UDP. So a frame arrives with EtherType zero x, zero eight zero six. Which
  code gets its payload?
mark: [(none), ~, EtherType, Protocol, EtherType, ~]
think: 4
wait: 1
```

| Header | Field | Common values |
|---|---|---|
| Ethernet | **EtherType** | `0x0800` Internet Protocol version 4 (IPv4); `0x0806` Address Resolution Protocol (ARP); `0x86DD` IPv6 |
| IPv4 | **Protocol** | `1` Internet Control Message Protocol (ICMP); `6` Transmission Control Protocol (TCP); `17` User Datagram Protocol (UDP) |

```play
zoom: same
say: >-
  The receiver's ARP code. Zero x, zero eight zero six says the payload is an ARP message, not an IP packet,
  so there's no IPv4 header and no Protocol field to read.
mark: [EtherType, ~]
```

```play
show: next
say: >-
  Now watch both directions. A client wraps a web request for a web server. It adds a TCP header of 20
  bytes, an IPv4 header of 20 bytes with Protocol 6, and an Ethernet header of 14 bytes with EtherType zero
  x, zero eight zero zero, plus the 4-byte FCS. The web server's network card checks the FCS and strips the
  Ethernet header. Its EtherType says IPv4 is inside. IPv4 sees its own destination address, strips its
  header and reads Protocol 6, so TCP gets the rest. TCP reads the destination port, 443, and hands the data
  to the program listening there. Each layer reads the one field that names the next.
card: [{still: 0}, 1, ~, 2, ~, 3, 4, ~]
mark: [(none), 192.168.1.10, ~, 198.51.100.10, ~, ~, ~, (none)]
```

```show
title: Encapsulation down, decapsulation up
text: The client wraps a web request; the web server unwraps it, each layer reading the field that names the next.
simplifies: The two routers in between are left out here (the hop-by-hop card below shows them). Header sizes are without options.
stage:
  nodes:
    client: {at: [60, 130], kind: host, label: 192.168.1.10}
    web: {at: [440, 130], kind: host, label: 198.51.100.10}
  links: [client-web]
tables:
  "web: unwrapping":
    columns: [header, field read, value, hand to]
    rows: []
simulate:
  - caption: "The client adds a TCP header (20 bytes), an IPv4 header (20 bytes) with Protocol 6, and an Ethernet header (14 bytes) with EtherType 0x0800, plus the 4-byte FCS."
    send: [{from: client, to: web, label: "Eth | IPv4 | TCP | data | FCS", color: "#e8590c"}]
  - caption: The web server's network card checks the FCS and strips the Ethernet header. Its EtherType says IPv4 is inside.
    tables: {"web: unwrapping": {set: [[Ethernet, EtherType, "0x0800", IPv4]]}}
  - caption: IPv4 sees its own destination address, strips its header and reads Protocol 6, so TCP gets the rest.
    tables: {"web: unwrapping": {set: [[IPv4, Protocol, 6, TCP]]}}
  - caption: TCP reads the destination port and hands the data to the program listening there.
    tables: {"web: unwrapping": {set: [[TCP, dst port, 443, web server]]}}
```

```quiz
question: "An Ethernet frame arrives with EtherType 0x0806. What does the receiver do with the payload?"
choices:
  - text: "Hands it to its ARP code: 0x0806 says the payload is an ARP message, not an IP packet"
    correct: true
    why: "The EtherType names the protocol riding inside. Without it the receiver couldn't tell which parser to run."
  - text: "Treats it as IPv4 and reads the Protocol field"
    why: "IPv4 is 0x0800. An ARP message has no IPv4 header and no Protocol field."
  - text: "Discards it, because only IPv4 frames are valid"
    why: "Ethernet carries many protocols: IPv4, IPv6 (0x86DD), ARP and others."
```

## The Ethernet II frame (Layer 2)

On a local area network (LAN), devices exchange **frames**. Each frame is addressed with
**Media Access Control (MAC) addresses**, the hardware addresses of the network interfaces.
The manufacturer normally assigns them, from a prefix registered to it; an address can also be set locally
([RFC 9542 §2.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1)).

The Ethernet II frame (RFC 894) starts with a 14-byte header: two 6-byte addresses and a 2-byte type.
It ends with a 4-byte **Frame Check Sequence (FCS)**, a 32-bit checksum over the frame
([Cisco, 802.1Q frame format](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.html)).
The Institute of Electrical and Electronics Engineers (IEEE) standardizes Ethernet in 802.3. The layout:

```play
zoom: next
say: >-
  On a local network, devices exchange frames. Each frame is addressed with MAC addresses, the hardware
  addresses of the network interfaces, normally assigned by the manufacturer. An Ethernet II frame starts with a 14-byte header and ends
  with a 4-byte Frame Check Sequence, the FCS, a checksum over the whole frame. First comes the destination
  MAC, 6 bytes: the hardware address of the next interface on this wire. Then the source MAC, 6 bytes: the
  interface sending the frame. Then the EtherType, 2 bytes, which says which protocol is inside: zero x,
  zero eight zero zero for IPv4. Then the payload, the packet being carried, from 46 to 1,500 bytes. And
  last, the FCS: a CRC-32 that lets the receiver detect bit errors.
mark: [(none), [Destination MAC, Source MAC], [Destination MAC, Source MAC, EtherType, Frame Check Sequence], Destination MAC, Source MAC, EtherType, Payload, Frame Check Sequence]
```

```figure
type: header
title: Ethernet II frame
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bytes: 6, value: "1a:5d:01:ff:00:01", about: "Hardware address of the next interface on this wire"}
  - {name: Source MAC, bytes: 6, value: "aa:c1:ab:de:55:90", about: "Hardware address of the interface sending the frame"}
  - {name: EtherType, bytes: 2, value: "0x0800", highlight: true, about: "Which protocol is inside: 0x0800 IPv4, 0x0806 ARP"}
  - {name: Payload, bytes: "46-1500", about: "The packet carried; padded to 46 bytes if shorter"}
  - {name: Frame Check Sequence, short: FCS, bytes: 4, about: "CRC-32 that lets the receiver detect bit errors"}
```

```play
zoom: next
say: >-
  Notice two size limits on the payload. A minimum: it must be at least 46 bytes, padded with zeros if it's
  shorter, so the whole frame is at least 64 bytes, 14 plus 46 plus 4. A maximum: the standard payload is
  at most 1,500 bytes, giving a 1,518-byte frame. With a 4-byte VLAN tag, the frame is 1,522 bytes. And if
  the FCS check fails on arrival, the receiving hardware silently discards the frame.
mark: [(none), "46 to 1,500 bytes", "46 to 1,500 bytes", ~, Cyclic Redundancy Check (CRC-32) to detect bit errors on the wire]
```

| Field | Size | Purpose | Example |
|---|---|---|---|
| Destination MAC | 6 bytes (48 bits) | Hardware address of the next interface on this wire | `1a:5d:01:ff:00:01` |
| Source MAC | 6 bytes (48 bits) | Hardware address of the interface transmitting the frame | `aa:c1:ab:de:55:90` |
| EtherType | 2 bytes (16 bits) | Identifies the Layer 3 payload protocol | `0x0800` (IPv4) |
| Payload | 46 to 1,500 bytes | The encapsulated packet (padded with zeros if shorter than 46 bytes) | An 84-byte IPv4 ping |
| FCS | 4 bytes (32 bits) | Cyclic Redundancy Check (CRC-32) to detect bit errors on the wire | Checked and stripped by the network card |

Notice two size limits:

- **A minimum.** The payload must be at least 46 bytes (RFC 894), so the whole frame is at least
  64 bytes (14 + 46 + 4). Shorter data is padded with zeros, and a shorter frame counts as a runt
  ([University of Tartu course page](https://courses.cs.ut.ee/all/MTAT.08.003/mat/1int/course/module5/5.1.2.2/5.1.2.2.html)).
- **A maximum.** The standard maximum payload is 1,500 bytes, giving a 1,518-byte frame. A 4-byte
  Virtual LAN (VLAN) tag makes the maximum 1,522 bytes (IEEE 802.3ac, same Tartu page; the tag is
  4 bytes per Cisco, above).

If the FCS check fails on arrival, the receiving hardware silently discards the frame.

```play
show: next
say: >-
  Here are both limits on a real link: two frames cross the client's LAN link to r1. First, an ARP message,
  which is only 28 bytes, below Ethernet's 46-byte minimum payload. The sender pads it with 18 bytes of
  zeros to 46, so the frame is 14 plus 46 plus 4: 64 bytes, and r1 accepts it. Next, a full 1,518-byte
  frame picks up noise on the cable, and one bit flips. r1's network card recomputes the CRC-32, it doesn't
  match the FCS, and the frame is silently discarded. Who finds out? Nobody is told: Ethernet only detects
  errors and sends no error message, so a higher layer such as TCP later notices the missing data. And the
  card can't repair the flipped bit, because a CRC-32 detects errors but doesn't say which bit is wrong.
card: [{still: 0}, 1, ~, 2, ~, ~, ~, ~]
mark: [(none), (none), ["18", "64", accepted], (none), r1, "dropped (FCS)", ~, ~]
```

```show
title: Padding a short frame, and a frame that fails its FCS
text: Two frames cross the client's LAN link to r1.
simplifies: Sizes only; the bytes themselves aren't drawn. A real network card checks the FCS in hardware, in nanoseconds.
stage:
  nodes:
    client: {at: [60, 130], kind: host, label: 192.168.1.10}
    r1: {at: [440, 130]}
  links: [client-r1]
tables:
  "the frames":
    columns: [frame, payload, padding, frame size, result]
    rows: []
simulate:
  - caption: "An ARP message is only 28 bytes, below Ethernet's 46-byte minimum payload. The sender pads it with zeros to 46, so the frame is 14 + 46 + 4 = 64 bytes."
    send: [{from: client, to: r1, label: "64-byte frame", color: "#1c7ed6"}]
    tables: {"the frames": {set: [[ARP, 28, 18, 64, accepted]]}}
  - caption: A full frame picks up noise on the cable and one bit flips. r1's network card recomputes the CRC-32, it doesn't match the FCS, and the frame is silently discarded. No error message is sent.
    send: [{from: client, to: r1, label: "1518-byte frame", color: "#e8590c", drop: FCS mismatch}]
    tables: {"the frames": {set: [[IPv4, 1500, 0, 1518, "dropped (FCS)"]]}}
```

```quiz
question: "A frame's FCS check fails at the receiving network card. Who finds out?"
choices:
  - text: "Nobody is told: the card silently discards it, and a higher layer such as TCP later notices the missing data"
    correct: true
    why: "Ethernet only detects errors; it sends no error message. Recovery, if any, is up to TCP or the application."
  - text: "The sender gets an ICMP error"
    why: "ICMP is an IP-layer message. A frame with a bad FCS is thrown away before IP ever sees it."
  - text: "The card repairs the flipped bit"
    why: "CRC-32 detects errors but doesn't say which bit is wrong, so nothing can be repaired."
```

## The IPv4 header (Layer 3)

Inside an Ethernet frame with EtherType `0x0800` sits an IPv4 packet. IPv4 is defined in Request
for Comments (RFC) 791, one of the numbered documents that define Internet protocols. Without
options, the IPv4 header is 20 bytes long, arranged in five 32-bit rows:

```play
zoom: next
say: >-
  Inside an Ethernet frame with EtherType zero x, zero eight zero zero sits an IPv4 packet. IPv4 is defined
  in RFC 791, one of the numbered documents that define Internet protocols. Without options, its header is
  20 bytes long, arranged in five 32-bit rows. Version is 4, for IPv4. The Internet Header Length, IHL,
  counts 32-bit words in the header: 5 means 5 times 4, 20 bytes, with no options. DSCP marks traffic
  priority for Quality of Service, and ECN lets routers signal congestion without dropping packets. Total
  Length is the size of the whole packet, header plus payload, in bytes, up to 65,535. An Ethernet link
  caps it at 1,500 bytes, unless the packet is split into pieces, called fragments.
mark: [(none), ~, ~, Version, IHL, [DSCP, ECN], Total Length, ~]
```

```figure
type: header
title: IPv4 header without options
note: "Layout from RFC 791."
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

```play
zoom: same
say: >-
  The next row is used when a packet is split into fragments. Every fragment of one original packet shares
  the same Identification number. Two flag bits matter here: Don't Fragment, DF, and More Fragments, MF.
  The Fragment Offset tells the receiver where each piece belongs, counted in 8-byte units. Time to Live,
  TTL, is a hop counter set by the sender: by default 64 on Linux and 128 on Windows. Each router takes 1
  off. Protocol names the next header: 1 for ICMP, 6 for TCP, and 17 for UDP. The Header Checksum protects
  only the IPv4 header, not the payload. Because every router decrements the TTL, every router must also
  recompute this checksum. Last come the source and destination addresses, 32 bits each. They name the
  original sender and the final recipient, and stay unchanged from end to end, unless Network Address
  Translation, NAT, rewrites them.
mark: [[Identification, b, c, Fragment Offset], Identification, [b, c], Fragment Offset, Time to Live, ~, Protocol, Header Checksum, ~, [Source Address, Destination Address], ~]
```

Every field has a concrete job when packets cross routers:

- **Version (4 bits) and Internet Header Length, IHL (4 bits):** Version is `4` for IPv4. IHL counts
  32-bit words in the header: `5` means 5 × 4 = 20 bytes (no options).
- **Differentiated Services Code Point (DSCP) (6 bits) and Explicit Congestion Notification (ECN)
  (2 bits):** DSCP marks traffic priority for Quality of Service (QoS) (RFC 2474). ECN lets routers signal
  congestion without dropping packets (RFC 3168).
- **Total Length (16 bits):** Size of the entire IPv4 packet (header plus payload) in bytes, up to
  65,535 bytes. An Ethernet link caps this at 1,500 bytes unless the packet is fragmented (split
  into pieces, covered below).
- **Identification (16 bits), Flags (3 bits) and Fragment Offset (13 bits):** Used when a packet is
  split into fragments. Bit 1 of Flags is the **Don't Fragment (DF)** bit; bit 2 is **More Fragments
  (MF)**. Every fragment of one original packet shares the same Identification number. Fragment
  Offset tells the receiver where each piece belongs, counted in 8-byte units.
- **Time to Live (TTL) (8 bits):** A hop counter set by the sender. Linux starts at `64`
  and Windows at `128`; both can be changed, and the field's maximum is `255`. Each router decrements
  it (takes 1 off). The defaults are from
  [kernel ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html), ip_default_ttl, and
  [Microsoft, TCP/IP parameters](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc739819(v=ws.10)),
  DefaultTTL.
- **Protocol (8 bits):** Names the next header (`1` = ICMP, `6` = TCP, `17` = UDP).
- **Header Checksum (16 bits):** Protects only the IPv4 header, not the payload (RFC 791). Because every
  router decrements TTL, every router must also recompute this checksum.
- **Source and Destination IP Addresses (32 bits each):** Identify the original sender and the final
  recipient. They stay unchanged from end to end, unless Network Address Translation (NAT) rewrites
  them.

Why is a hop counter called Time to Live? Because it was meant to be a clock. RFC 791, IPv4's 1981
specification, gives the field in seconds, as a "self destruct time limit" for each datagram. Some
reliable protocols above IP assumed that an old duplicate packet would never arrive after a certain
time, and the TTL gave them that assurance. The largest value, 255, meant 4.25 minutes.

But the same RFC says every module that handles a datagram must take at least 1 off, even if it
took less than a second. Handling a packet very often takes much less than a second, so in practice
each router subtracted 1, and the clock became a hop count (RFC 1812 §5.3.1).

RFC 1812, the 1995 requirements for
IPv4 routers, calls the TTL a hop count limit, critical so that routing problems can't melt down
the network. IPv6 named the same field Hop Limit: RFC 8200 notes that very few, if any, IPv4
implementations ever enforced a lifetime.

```play
zoom: next
say: >-
  Why is a hop counter called Time to Live? Because it was meant to be a clock. RFC 791, IPv4's 1981
  specification, gives the field in seconds, as a self-destruct time limit for each datagram. Some reliable
  protocols above IP assumed that an old duplicate packet would never arrive after a certain time, and the
  TTL gave them that assurance. The largest value, 255, meant four and a quarter minutes. But the same RFC
  says every module that handles a datagram must take at least 1 off, even if it took less than a second.
  A router usually handles a packet in well under a second, so in practice each router subtracted 1, and
  the clock became a hop count. RFC 1812, the 1995 requirements for IPv4 routers, calls the TTL a hop count
  limit, critical so that routing problems can't melt down the network. And IPv6 named the same field Hop
  Limit, since very few, if any, IPv4 implementations ever enforced a lifetime.
mark: ["(none)", "meant: a time limit, in seconds", ~, ~, ~, "rule: every router takes at least 1 off",
  ["a router takes well under a second", "in practice: a hop count"], ~, "IPv6: named Hop Limit"]
```

```mermaid
flowchart LR
  A["meant: a time limit, in seconds"] --> B["rule: every router takes at least 1 off"]
  B --> C["a router takes well under a second"]
  C --> D["in practice: a hop count"]
  D --> E["IPv6: named Hop Limit"]
```

The decision that stuck: **the TTL counts hops, not seconds. Every router takes 1 off, and a packet
whose TTL runs out is destroyed instead of forwarded.** That is the rule the router follows in the
next Part, and the one traceroute uses in `basics-ping-traceroute`.

```play
show: next
say: >-
  Here's a client sending to a web server through two routers. In 1981 the TTL was a time limit in seconds,
  at most 255 seconds, and the client sends this packet with TTL 64. r1 forwards it in well under a
  second, but must still take at least 1 off, so the TTL leaves as 63. r2 does the same, and the packet
  arrives with 62. No clock was involved: the TTL counted hops. RFC 1812 calls it a hop count limit, and
  IPv6 calls the field Hop Limit.
card: [{still: 0}, 1, 2, 3, ~, 4]
mark: [[r1, r2], client, r1, r2, ~, "(none)"]
```

```show
title: Time to Live, a clock that became a hop count
text: Step through one packet whose TTL was meant in seconds, and watch what each router actually does to it.
simplifies: Two routers and no delays worth counting; the rule for a router that holds a packet longer than a second is left out.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    r1: {at: [260, 130], label: r1}
    r2: {at: [480, 130], label: r2}
    web: {at: [700, 130], kind: host, label: web server}
  links: [client-r1, r1-r2, r2-web]
tables:
  "TTL along the path":
    columns: [where, time spent, TTL]
    rows: []
simulate:
  - caption: "RFC 791 (1981): the TTL is a time limit in seconds, at most 255 s (4.25 minutes). The client sends with TTL 64."
    send: [{from: client, to: r1, label: TTL 64, color: "#e8590c"}]
    tables: {"TTL along the path": {set: [[client, "-", 64]]}}
  - caption: r1 forwards it in well under a second, but must still take at least 1 off.
    send: [{from: r1, to: r2, label: TTL 63, color: "#e8590c"}]
    tables: {"TTL along the path": {set: [[r1, under 1 s, 63]]}}
  - caption: r2 does the same. Each router subtracts 1, so the clock is really a hop count.
    send: [{from: r2, to: web, label: TTL 62, color: "#e8590c"}]
    tables: {"TTL along the path": {set: [[r2, under 1 s, 62]]}}
  - caption: RFC 1812 (1995) calls the TTL a hop count limit that keeps routing problems from melting down the network. IPv6 names the field Hop Limit (RFC 8200).
    ports: {web:r2: {text: 2 hops, tone: ok}}
```

<details class="deeper"><summary>Going deeper: computing the header checksum by hand</summary>

The checksum is simple enough to do on paper, which is why routers could afford it in 1981. It is
the "ones' complement sum" (RFC 791 §3.1, with the method in RFC 1071), in four steps:

1. Split the 20-byte header into ten 16-bit words, with the checksum field set to zero.
2. Add them up.
3. Fold any carry back into the low 16 bits.
4. Invert every bit.

Take a ping from `192.168.1.10` to `198.51.100.10`: an 84-byte packet, identification 0, Don't
Fragment set, TTL 64, protocol 1 (ICMP).

| Word | Fields | Value |
|---|---|---|
| 1 | version 4, header length 5, DSCP/ECN 0 | `0x4500` |
| 2 | total length 84 | `0x0054` |
| 3 | identification | `0x0000` |
| 4 | flags (DF) and fragment offset | `0x4000` |
| 5 | TTL 64, protocol 1 | `0x4001` |
| 6 | checksum, zero while computing | `0x0000` |
| 7–8 | source `192.168.1.10` | `0xc0a8`, `0x010a` |
| 9–10 | destination `198.51.100.10` | `0xc633`, `0x640a` |

The sum is `0x2b144`. Folding the carry: `0xb144 + 0x2 = 0xb146`. Inverting the bits gives the
checksum, `0x4eb9`. A receiver adds all ten words *including* the checksum; for an intact header the
folded result is `0xffff`.

When r1 forwards the packet, the TTL drops to 63, so word 5 becomes `0x3f01`, 256 less. The
checksum goes up by the same 256, to `0x4fb9`. Routers use exactly this shortcut, an incremental
update (RFC 1624), instead of adding the whole header again.

</details>

```play
show: next
say: >-
  Now watch a router at work. A packet for the web server arrives at r1, with TTL 64. IHL 5 tells
  r1 the header is 5 times 4, 20 bytes, so it knows where the payload starts. Protocol 6 says TCP is inside,
  which isn't r1's business. r1 checks the header checksum, then takes 1 off the TTL. The header bytes have
  changed, so r1 must recompute the checksum. Then r1 looks up the destination address and sends the packet
  out toward r2, with TTL 63. It leaves the source, the destination and the Protocol exactly as they were.
card: [{still: 0}, 1, ~, ~, 2, ~, 3, ~]
mark: [(none), "64", "IPv4, 20-byte header", "TCP inside, not r1's business", decremented, recomputed, route lookup, [Source, Destination, Protocol]]
```

```show
title: A router reads the IPv4 header
text: A packet for the web server arrives at r1. The table shows the header fields r1 uses, and the two it changes.
simplifies: One packet and one router; the other fields (DSCP, ECN, fragment fields) are passed on unchanged and not shown.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: 192.168.1.10}
    r1: {at: [260, 130]}
    r2: {at: [480, 130]}
  links: [client-r1, r1-r2]
tables:
  "IPv4 header at r1":
    columns: [field, value, r1's use]
    rows:
      - [Version / IHL, 4 / 5, "IPv4, 20-byte header"]
      - [Protocol, 6, "TCP inside, not r1's business"]
      - [Source, 192.168.1.10, unchanged]
      - [Destination, 198.51.100.10, route lookup]
      - [TTL, 64, "-"]
      - [Header Checksum, valid, "-"]
simulate:
  - caption: The packet arrives at r1. IHL 5 tells r1 the header is 5 × 4 = 20 bytes, so it knows where the payload starts.
    send: [{from: client, to: r1, label: "IPv4, TTL 64", color: "#e8590c"}]
  - caption: r1 checks the header checksum, then takes 1 off the TTL. The header bytes have changed, so r1 must recompute the checksum.
    tables: {"IPv4 header at r1": {set: [[TTL, 63, decremented], [Header Checksum, recomputed, "new value"]]}}
  - caption: r1 looks up the destination address, sends the packet out toward r2, and leaves the source, destination and Protocol exactly as they were.
    send: [{from: r1, to: r2, label: "IPv4, TTL 63", color: "#e8590c"}]
```

```quiz
question: "Why must every IPv4 router recompute the header checksum?"
choices:
  - text: "It changes the TTL, which is part of the header the checksum covers"
    correct: true
    why: "The checksum protects the header only. Any change, like decrementing the TTL, makes the old value wrong."
  - text: "The checksum covers the payload, which routers rewrite"
    why: "The IPv4 checksum covers the header only, and routers don't rewrite the payload."
  - text: "The source address changes at every hop"
    why: "Source and destination addresses stay the same end to end (unless NAT rewrites them)."
```

## Hop by hop: what a router changes

Take a path with two routers: a client (`192.168.1.10`) sends through `r1` and `r2` to a web server
(`198.51.100.10`). On that trip, the Ethernet header and the IPv4 header play completely different
roles.

```play
zoom: next
say: >-
  Take a path with two routers: a client, 192.168.1.10, sends through r1 and r2 to a web server,
  198.51.100.10. On that trip, the Ethernet header and the IPv4 header play completely different roles. The
  client sends its frame to r1's MAC address, with TTL 64. r1 strips the Ethernet header, takes the TTL
  from 64 to 63, recomputes the checksum and builds a new Ethernet header. Its frame goes to r2's MAC, with
  TTL 63. r2 does the same, and its frame goes to the web server's MAC, with TTL 62. The IP addresses are
  the same on every leg.
mark: [[client, r1, r2, web], (none), "Dst MAC: r1 · IP .1.10→.100.10 · TTL 64", "strip Ethernet, TTL 64→63,", "Dst MAC: r2 · IP .1.10→.100.10 · TTL 63", ["strip Ethernet, TTL 63→62,", "Dst MAC: web · IP .1.10→.100.10 · TTL 62"], ["Dst MAC: r1 · IP .1.10→.100.10 · TTL 64", "Dst MAC: r2 · IP .1.10→.100.10 · TTL 63", "Dst MAC: web · IP .1.10→.100.10 · TTL 62"]]
```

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
3. **Route lookup:** Look up the destination IP in the forwarding table (the router's working copy
   of its routing table). This picks the outgoing interface and the next hop's IP address.
4. **Recompute checksum:** Update the IPv4 header checksum to match the new TTL.
5. **Re-encapsulate:** Build a brand-new Ethernet header and transmit. Its source MAC is the
   router's outgoing interface; its destination MAC is the next hop's MAC.

```play
zoom: next
say: >-
  At every hop, the router performs the same five steps. One, receive and validate: check the Ethernet FCS,
  verify that the destination MAC matches its own interface, and strip the Ethernet header. Two, validate
  IPv4 and decrement the TTL: verify the header checksum and subtract 1 from the TTL. If the TTL hits 0, the
  router drops the packet and sends an ICMP Time Exceeded error, type 11, code 0, back to the source. Three,
  route lookup: look up the destination IP in the forwarding table, the router's working copy of its
  routing table, which picks the outgoing interface and the next hop's IP address. Four, recompute the
  checksum to match the new TTL. Five, re-encapsulate: build a brand-new Ethernet header, with the router's
  outgoing interface as the source MAC and the next hop's MAC as the destination, and transmit.
mark: [[Receive and validate, Validate IPv4 and decrement TTL, Route lookup, Recompute checksum, Re-encapsulate], Receive and validate, Validate IPv4 and decrement TTL, "TTL 0: drop, send ICMP Time Exceeded", Route lookup, Recompute checksum, Re-encapsulate]
```

```mermaid
flowchart LR
  A[Receive and validate] --> B[Validate IPv4 and decrement TTL] --> C[Route lookup] --> D[Recompute checksum] --> E[Re-encapsulate]
  B -.-> X["TTL 0: drop, send ICMP Time Exceeded"]
```

The rule to remember is simple: **IP addresses are end-to-end; MAC addresses are hop-by-hop.**
Capture on three links along a path and you see:

- the exact same source and destination IP addresses on all three;
- three different pairs of MAC addresses;
- a TTL that steps down by one on each leg.

```play
show: next
say: >-
  The rule to remember is simple: IP addresses are end to end, and MAC addresses are hop by hop. Watch the
  client's request cross r1 and r2, with the table showing the headers on the link it just crossed. The web
  server is far away, so the client addresses the frame to its gateway, r1's MAC, while the IP addresses name
  the two ends. r1 builds a new frame, with its own MAC as the source and r2's as the destination, and the
  TTL is now 63. r2 does the same for the last link, and the TTL is 62. Capture on three links and you see
  the same two IP addresses on all three, three different pairs of MAC addresses, and a TTL that steps down
  by one on each leg.
card: [{still: 0}, ~, 1, 2, 3, ~]
mark: [(none), ~, r1, r2, 198.51.100.10, [192.168.1.10, 198.51.100.10, "64", "63", "62"]]
```

```show
title: IP end to end, MAC hop by hop
text: The client's request crosses r1 and r2. The table shows the headers on the link it just crossed.
simplifies: MAC addresses are shortened to the device name; the reply is not shown.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: 192.168.1.10}
    r1: {at: [260, 130]}
    r2: {at: [480, 130]}
    web: {at: [700, 130], kind: host, label: 198.51.100.10}
  links: [client-r1, r1-r2, r2-web]
tables:
  "headers on the last link":
    columns: [link, src MAC, dst MAC, src IP, dst IP, TTL]
    rows: []
simulate:
  - caption: The web server is far, so the client addresses the frame to its gateway r1's MAC. The IP addresses name the two ends.
    send: [{from: client, to: r1, label: TTL 64, color: "#e8590c"}]
    tables: {"headers on the last link": {set: [[client–r1, client, r1, 192.168.1.10, 198.51.100.10, 64]]}}
  - caption: r1 strips the frame, takes the TTL to 63, recomputes the checksum and builds a new frame with its own MAC as source and r2's as destination.
    send: [{from: r1, to: r2, label: TTL 63, color: "#e8590c"}]
    tables: {"headers on the last link": {set: [[r1–r2, r1, r2, 192.168.1.10, 198.51.100.10, 63]]}}
  - caption: r2 does the same for the last link. Three links, three MAC pairs, the same two IP addresses, and the TTL down by one per router.
    send: [{from: r2, to: web, label: TTL 62, color: "#e8590c"}]
    tables: {"headers on the last link": {set: [[r2–web, r2, web, 192.168.1.10, 198.51.100.10, 62]]}}
```

```quiz
question: "You capture on the r1–r2 link. What is the destination MAC of the client's request there?"
choices:
  - text: "r2's MAC: the frame is addressed to the next hop on that link"
    correct: true
    why: "MAC addresses are hop by hop. r1 built this frame for r2, the next hop toward the web server."
  - text: "The web server's MAC"
    why: "The web server's MAC only appears on the last link, r2–web. r1 can't even learn it: ARP doesn't cross routers."
  - text: "r1's MAC"
    why: "r1's MAC is the source on this link, because r1 built the frame."
```

## Transport headers: TCP, UDP and ports (Layer 4)

An IP address delivers a packet to the right machine. But one server can run a web server, a
Secure Shell (SSH) daemon and a Domain Name System (DNS) server all at once. A laptop can hold
twenty browser tabs open to the same website.

Layer 4 (the transport layer) tells all these
conversations apart with **port numbers**: 16-bit integers from `0` to `65535`.

The Internet Assigned Numbers Authority (IANA) divides ports into three ranges (RFC 6335 §6; the service names are from the IANA registry):

```play
zoom: next
say: >-
  An IP address delivers a packet to the right machine. But one server can run a web server, an SSH daemon
  and a DNS server all at once, and a laptop can hold twenty browser tabs open to the same website. Layer 4,
  the transport layer, tells all these conversations apart with port numbers: 16-bit numbers from 0 to
  65,535. IANA, the Internet Assigned Numbers Authority, divides them into three ranges. Ports 0 to 1023 are
  the well-known, or system, ports, for standard services: SSH on 22, DNS on 53, HTTP on 80, and HTTP Secure
  on 443. Ports 1024 to 49151 are registered ports, assigned to specific applications, like 3306 for MySQL,
  or 8080 for alternate HTTP. And 49152 to 65535 are the dynamic, or ephemeral, ports: temporary source ports
  that clients choose for outbound conversations. Linux uses 32768 to 60999 by default.
mark: [(none), ~, ~, [Well-known (system) ports, Registered (user) ports, Dynamic / ephemeral ports], "0–1023", "1024–49151", "49152–65535", ~]
```

| Range | Name | How it is used |
|---|---|---|
| `0`–`1023` | Well-known (system) ports | Standard services: SSH (`22`), Simple Mail Transfer Protocol (`25`), DNS (`53`), Dynamic Host Configuration Protocol (`67`/`68`), Hypertext Transfer Protocol (`80`), HTTP Secure (`443`) |
| `1024`–`49151` | Registered (user) ports | Assigned to specific applications and services (for example, `3306` for MySQL, `8080` for alternate HTTP) |
| `49152`–`65535` | Dynamic / ephemeral ports | Temporary source ports chosen by clients for outbound conversations (Linux uses `32768`–`60999` by default) |

Every TCP or UDP conversation is identified by four values, its **4-tuple**: `(source IP, source
port, destination IP, destination port)`. Add the transport protocol (TCP or UDP) and it is a
**5-tuple**. Each browser tab gets its own **ephemeral** (temporary) source port. So the server's
replies return to the exact tab that asked for them.

```play
show: next
say: >-
  Every TCP or UDP conversation is identified by four values, its 4-tuple: source IP, source port,
  destination IP and destination port. Add the transport protocol, TCP or UDP, and it's a 5-tuple. Here are
  two connections from the client to the same web server, as the ss command on the client lists them,
  standing in for two browser tabs. Both are open, with the same addresses and the same server port, 80. The
  only difference is the client's own port, picked by its kernel for each connection: 35335 for the first,
  and 34121 for the second. That's the ephemeral source port each browser tab gets. The server answers each
  with the ports swapped, so the client's TCP reads the destination port of each reply, and hands it to the
  connection that owns it.
card: [{still: 0}, ~, 1, 2, ~, ~, 3]
mark: [[src port, src IP, dst IP, dst port], ~, "198.51.100.10:80", [192.168.1.10, 198.51.100.10, "80"], ["35335", "34121"], ~, (none)]
```

```show
title: Two tabs, one server, two ephemeral ports
text: Two connections from the client to the same web server, as ss on the client lists them.
simplifies: "From a throwaway run of basics-packets: two nc connections to port 80 held open, standing in for two browser tabs."
scene:
  - {type: terminal, host: "root@client", prompt: "#", from: "basics-packets throwaway run: ss (iproute2 6.9.0) on client"}
  - {type: table, from: "basics-packets throwaway run: the same two rows as 4-tuples"}
tables:
  "client: conversations (4-tuples)":
    columns: [src port, src IP, dst IP, dst port]
    rows: []
simulate:
  - caption: Both connections are open (ESTAB). Same addresses and the same server port, 80.
    run:
      cmd: ss -tn
      out: |
        State Recv-Q Send-Q Local Address:Port   Peer Address:Port
        ESTAB 0      0       192.168.1.10:35335 198.51.100.10:80
        ESTAB 0      0       192.168.1.10:34121 198.51.100.10:80
      hl: {"198.51.100.10:80": info}
  - caption: "The only difference is the client's own port, picked by its kernel for each connection: 35335 for the first, 34121 for the second."
    tables: {"client: conversations (4-tuples)": {set: [["35335", 192.168.1.10, 198.51.100.10, "80"], ["34121", 192.168.1.10, 198.51.100.10, "80"]]}}
    mark: {"client: conversations (4-tuples)": {"35335": {src port: ok}, "34121": {src port: ok}}}
  - caption: The server answers each with the ports swapped. The client's TCP reads the destination port of each reply and hands it to the connection that owns it.
    mark: {"client: conversations (4-tuples)": {"35335": {dst port: info}, "34121": {dst port: info}}}
```

```quiz
question: "Two tabs talk to the same server on port 443. What keeps their conversations apart?"
choices:
  - text: "Each tab uses a different ephemeral source port, so their 4-tuples differ"
    correct: true
    why: "Source IP, destination IP and destination port are the same; the source port is the one part that differs."
  - text: "The server gives each tab a different IP address"
    why: "Both tabs share the client's one IP address."
  - text: "The server listens on a different port for each tab"
    why: "The server listens on 443 for everyone. The client side picks a unique port per conversation."
```

### UDP vs TCP on the wire

**UDP** (RFC 768) is the minimal transport. Its header is just 8 bytes: Source Port (16 bits),
Destination Port (16 bits), Length (16 bits) and Checksum (16 bits).

UDP does no handshake, keeps no
connection state and never retransmits lost datagrams. That makes it fast and lightweight for single
request-reply lookups (like DNS) and real-time voice or video where a late packet is useless anyway.

```play
zoom: next
say: >-
  UDP, defined in RFC 768, is the minimal transport. Its header is just 8 bytes: source port, destination
  port, length and checksum, 16 bits each. UDP does no handshake, keeps no connection state, and never
  retransmits lost datagrams. That makes it fast and lightweight for single request-reply lookups, like DNS,
  and for real-time voice or video, where a late packet is useless anyway.
mark: [(none), [Source Port, Destination Port, Length, Checksum], (none), ~]
```

```figure
type: header
title: UDP header
note: "Layout from RFC 768."
fields:
  - {name: Source Port, bits: 16, highlight: true, about: "The sending program's port"}
  - {name: Destination Port, bits: 16, highlight: true, about: "The receiving program's port"}
  - {name: Length, bits: 16, about: "Header plus data, in bytes"}
  - {name: Checksum, bits: 16, about: "Detects a corrupted datagram"}
```

**TCP** (RFC 9293) does the opposite: it sets up a connection and makes sure every byte arrives.
Its header starts at 20 bytes, plus optional fields such as the Maximum Segment Size (MSS), the largest
piece of data one side can receive in a single segment. It carries:

```play
zoom: next
say: >-
  TCP, defined in RFC 9293, does the opposite: it sets up a connection and makes sure every byte arrives.
  Its header starts at 20 bytes, plus optional fields such as the Maximum Segment Size, the MSS. It carries
  the source and destination ports. A 32-bit sequence number and a 32-bit acknowledgment number count the
  bytes sent and received. Control flags say what each segment is for: SYN to synchronize, ACK to
  acknowledge, FIN to finish, and RST to reset. And a 16-bit receive window says how many more bytes the
  receiver can buffer right now.
mark: [(none), (none), Source and Destination Ports, [Sequence Number, Acknowledgment Number], Flags, Receive Window]
```

| Field | Size | What it does |
|---|---|---|
| Source and Destination Ports | 16 bits each | the two programs |
| **Sequence Number** | 32 bits | counts the bytes sent |
| **Acknowledgment Number** | 32 bits | counts the bytes received |
| **Flags** | 8 bits used | control flags: Synchronize (`SYN`), Acknowledgment (`ACK`), Finish (`FIN`), Reset (`RST`) |
| **Receive Window** | 16 bits | how many more bytes the receiver can buffer right now |

Before sending application data, TCP runs a **three-way handshake**:

1. Client sends `SYN` (picking its initial sequence number and advertising its MSS).
2. Server replies `SYN, ACK` (acknowledging the client's SYN and sending its own).
3. Client sends `ACK`. The connection is now open.

If nothing is listening on the destination TCP port, the server's operating system immediately replies
with a **RST** (reset) segment, and the client sees "connection refused". If a firewall silently drops
the `SYN` instead, the client retransmits several times and eventually times out.

On UDP, a closed
port triggers an ICMP **Port Unreachable** (Type 3, Code 3) error instead of a TCP RST.

<details class="deeper"><summary>Going deeper: the whole TCP header, and what the handshake really agrees</summary>

The plain idea: the TCP header is the bookkeeping for a reliable conversation. The ports say which
conversation, the sequence and acknowledgment numbers say how far each side has got, and the flags
say what this segment is for.

| Field | Size | What it does |
|---|---|---|
| Source port, destination port | 16 bits each | the two programs |
| Sequence number | 32 bits | the position, in the sender's byte stream, of this segment's first data byte |
| Acknowledgment number | 32 bits | the next byte the sender expects from the other side ("I have everything before this") |
| Data offset | 4 bits | header length in 32-bit words: 5 means 20 bytes, more means options |
| Flags | 8 bits used | Congestion Window Reduced (CWR) and ECN-Echo (ECE), two congestion signals; urgent; ACK; push ("deliver now"); RST; SYN; FIN |
| Window | 16 bits | how many more bytes the receiver can buffer right now |
| Checksum | 16 bits | covers the header, the data, and a "pseudo-header" of the IP addresses and Protocol |
| Urgent pointer | 16 bits | marks urgent data; RFC 6093 recommends against using it |
| Options | 0–40 bytes | MSS, window scale, selective acknowledgment, timestamps |

The handshake does more than say hello. Each side picks a random **initial sequence number**. The
randomness stops an attacker guessing numbers and injecting data. The `SYN` and `SYN, ACK` also
carry options both sides must agree on before any data flows:

- the **MSS**: the largest data each side can receive in one segment, 1,460 on Ethernet;
- the **window scale**: a multiplier that lets the 16-bit window describe buffers larger than
  64 kilobytes;
- permission for selective acknowledgments.

The window scale option is sent only in a SYN segment, so it is fixed when the connection opens (RFC 7323 §2). So a middlebox (a device in the path, such
as a firewall) that strips it from the SYN leaves that connection without it for its whole life.

The checksum includes the IP addresses, through the pseudo-header. So a NAT device that rewrites an
address must fix the TCP or UDP checksum too, not just the IP one.

When nobody answers a `SYN`, Linux sends it again several times (`tcp_syn_retries`, 6 by default).
On the kernel these labs run on, the first retries come about a second apart (TCP's initial retransmission timeout is 1 second, RFC 6298 §2), and later ones wait
longer each time (`tcp_syn_linear_timeouts`).

The kernel documentation puts the final timeout at 131 seconds for the default settings, so a silently filtered port takes a long time to give
up, while a refused one fails in a single round trip.

</details>

```play
show: next
say: >-
  Before sending application data, TCP runs a three-way handshake. Watch the client try three ports on a web
  server, as a capture on the server's link saw it. First, TCP port 80, where the web server listens. The
  client sends SYN, picking its initial sequence number and advertising its MSS. The server replies SYN, ACK,
  acknowledging the client's SYN and sending its own. The client sends ACK, and the connection is open, in
  under a millisecond. Next, TCP port 8080, where nothing listens. The server's operating system answers the
  SYN at once with a reset, an RST, and the client sees connection refused: curl exits with code 7. If a
  firewall silently dropped the SYN instead, the client would retransmit several times and eventually time
  out. Last, UDP port 9999, also closed. UDP has no reset, so the server's kernel sends an ICMP Port
  Unreachable instead, type 3, code 3.
card: [{still: 0}, ~, 1, ~, ~, ~, 2, ~, ~, 3, ~]
mark: [(none), ~, (none), "let's talk :80 (SYN)", "yes, let's (SYN-ACK)", "agreed (ACK)", (none), ["nobody here (RST)", curl exit 7], (none), "UDP to :9999, 3 bytes", "ICMP: port 9999 unreachable"]
```

```show
title: Handshake, refused, and a closed UDP port
text: The client tries three ports on a web server, as a capture on the server's link saw it.
simplifies: "From a throwaway run of basics-packets (tcpdump on web's eth1). The routers are left out; TCP options and the page itself are cut."
scene:
  type: ladder
  parties: [{client: "client 192.168.1.10"}, {web: "web 198.51.100.10"}]
  from: "basics-packets throwaway run: tcpdump 4.99.4 on web eth1, curl and nc on client"
simulate:
  - caption: "TCP port 80, where the web server listens. Let's talk (SYN), yes let's (SYN-ACK), agreed (ACK): the three-way handshake opens the connection in under a millisecond."
    send:
      - {from: client, to: web, label: "let's talk :80 (SYN)", time: "0 ms", pdu: {proto: TCP SYN, Source port: "47556", Destination port: "80", seq: "1027437"}, tag: [Source port]}
      - {from: web, to: client, label: "yes, let's (SYN-ACK)", time: "+0.18 ms", at: 0.8, pdu: {proto: TCP SYN-ACK, seq: "2254350705", ack: "1027438"}, tag: [ack]}
      - {from: client, to: web, label: "agreed (ACK)", time: "+0.67 ms", at: 1.6}
  - caption: "TCP port 8080, where nothing listens. The server's kernel answers the SYN at once with a reset (RST), and curl reports it couldn't connect (exit code 7)."
    send:
      - {from: client, to: web, label: "let's talk :8080 (SYN)", time: "0 ms"}
      - {from: web, to: client, label: "nobody here (RST)", time: "+0.29 ms", at: 0.8}
    mark: {client: {text: curl exit 7, tone: bad}}
  - caption: "UDP port 9999, also closed. UDP has no reset, so the server's kernel sends an ICMP message instead: port unreachable."
    send:
      - {from: client, to: web, label: "UDP to :9999, 3 bytes", time: "0 ms"}
      - {from: web, to: client, label: "ICMP: port 9999 unreachable", time: "+0.24 ms", at: 0.8}
    mark: {client: {text: closed, tone: warn}}
```

```quiz
question: "A connection attempt to TCP port 8080 fails instantly with connection refused. What does that tell you?"
choices:
  - text: "The SYN reached the server and nothing listens on 8080, so its operating system sent a RST"
    correct: true
    why: "A fast RST proves the network delivered the packet both ways. The problem is the service, not the path."
  - text: "A firewall on the path dropped the SYN"
    why: "A silent drop gives no reply at all; the client would retry and time out instead."
  - text: "The route to the server is missing"
    why: "With no route the SYN couldn't arrive, so no RST could come back."
```

## Maximum Transmission Unit (MTU) and Path MTU Discovery

Every link imposes a **Maximum Transmission Unit (MTU)**: the largest IP packet (header plus
payload) that fits inside one Layer 2 frame. Standard Ethernet has an MTU of **1,500 bytes**, which
leaves room for headers before application data begins:

```play
zoom: next
say: >-
  Every link has a Maximum Transmission Unit, the MTU: the largest IP packet, header plus payload, that fits
  inside one layer 2 frame. Standard Ethernet has an MTU of 1,500 bytes, which leaves room for headers before
  the application data begins. IPv4 and ICMP take 28 bytes of headers, leaving 1,472 bytes of payload. IPv4
  and UDP also take 28, leaving 1,472 too. IPv4 and TCP take 40 bytes, leaving 1,460, the default TCP MSS.
  Now suppose a middle link has an MTU of only 1,400 bytes: a tunnel, a VPN, or a narrow WAN circuit. How
  much TCP data fits in one packet now?
mark: [(none), (none), ["IPv4 (20 B) + ICMP (8 B)", "1,472 bytes"], "IPv4 (20 B) + UDP (8 B)", ["IPv4 (20 B) + TCP (20 B)", "1,460 bytes (the default TCP MSS)"], (none), ~]
think: 4
wait: 1
```

| Protocol stack on a 1,500-byte Ethernet link | Header overhead | Largest payload in one packet |
|---|---|---|
| IPv4 (20 B) + ICMP (8 B) | 28 bytes | **1,472 bytes** |
| IPv4 (20 B) + UDP (8 B) | 28 bytes | **1,472 bytes** |
| IPv4 (20 B) + TCP (20 B) | 40 bytes | **1,460 bytes** (the default TCP MSS) |

Now suppose a middle link has an MTU of **1,400 bytes**. It might be a tunnel, a Virtual Private
Network (VPN) or a narrow wide area network (WAN) circuit. The budget shrinks:

```play
zoom: next
say: >-
  1,400 minus 20 for IPv4, minus 20 for TCP: 1,360 bytes of data. For ICMP it's 1,400 minus 20, minus 8:
  1,372 bytes of payload. The smallest link on the path sets the limit.
mark: ["1,360 bytes of data", "1,372 bytes of payload", ["1,360 bytes of data", "1,372 bytes of payload"]]
```

| On the 1,400-byte link | Budget | Largest payload |
|---|---|---|
| ICMP | 1,400 − 20 (IPv4) − 8 (ICMP) | **1,372 bytes** of payload |
| TCP | 1,400 − 20 (IPv4) − 20 (TCP) | **1,360 bytes** of data |

When a 1,500-byte packet arrives at the router facing that 1,400-byte link, the DF bit decides what
happens:

- **DF bit clear (`0`):** The router splits the IPv4 packet into two smaller fragments and copies
  the IPv4 header onto each. It sets the More Fragments flag on the first and the Fragment Offset on
  the second, and sends both. Reassembly is expensive and fragile: losing one fragment drops the
  entire original packet.
- **DF bit set (`1`):** The router drops the packet. It returns an ICMP **Destination Unreachable —
  Fragmentation Needed and DF Set** message (Type 3, Code 4). The message carries the **Next-Hop
  MTU** (`1400`), per RFC 1191. The sender caches `1400` for that destination and shrinks future
  packets to fit. This is **Path MTU Discovery (PMTUD)**.

<details class="deeper"><summary>Going deeper: fragmenting a 1,500-byte packet by hand</summary>

The plain idea: fragmenting cuts the data, not the header. Each piece gets its own copy of the IP
header. Each piece's data must be a multiple of 8 bytes (except the last), because the Fragment
Offset field counts in 8-byte units.

Take a 1,500-byte packet: a 20-byte header and 1,480 bytes of data, with Identification `0x1c46`.
The next link's MTU is 1,400, so each fragment can carry at most 1,400 − 20 = 1,380 bytes of data,
rounded down to a multiple of 8: **1,376**.

| Fragment | Data bytes carried | Total Length | MF flag | Fragment Offset |
|---|---|---|---|---|
| 1 | 0–1,375 | 1,396 | 1 (more follow) | 0 |
| 2 | 1,376–1,479 | 124 | 0 (last) | 172 (1,376 ÷ 8) |

Both fragments carry Identification `0x1c46`, so the receiver knows they belong together. Only the
final destination reassembles them; routers along the way forward each fragment on its own. Only
the first fragment holds the TCP or UDP header.

A stateless firewall that filters on ports can't classify
the second one and must either accept or block it (RFC 8900 §3.4).

Fragmentation costs more than it seems. The receiver must hold the first piece until the last
arrives, and if any fragment is lost the whole packet is lost.
RFC 8900 (2020) is titled "IP Fragmentation Considered Fragile" and lists the failures: stateless firewalls, NAT, load balancers and PMTUD black holes.

Path MTU Discovery lets a sender avoid fragmentation, which is why a sender sets DF. IPv6 goes further: routers never fragment at
all, only the sender may.

</details>

```show
title: A 1,500-byte packet meets a 1,400-byte link
text: The r1–r2 link has MTU 1,400. Two big packets arrive at r1, one with DF clear and one with DF set.
simplifies: Only the first exchange of each case is shown; a real transfer then keeps sending at the new size.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: 192.168.1.10}
    r1: {at: [260, 130]}
    r2: {at: [480, 130]}
    web: {at: [700, 130], kind: host, label: 198.51.100.10}
  links: [{client-r1: MTU 1500}, {r1-r2: MTU 1400}, {r2-web: MTU 1500}]
tables:
  "client: path MTU cache":
    columns: [destination, MTU]
    rows: [[198.51.100.10, "1500 (assumed)"]]
simulate:
  - caption: A 1,500-byte packet with DF clear (0). r1 cuts it into two fragments that fit, sharing one Identification number, and the web server reassembles them.
    send:
      - {from: client, to: r1, label: "1500, DF=0", color: "#e8590c"}
      - {path: [r1, r2, web], label: fragment 1 (MF), color: "#e8590c", at: 0.8}
      - {path: [r1, r2, web], label: fragment 2, color: "#e8590c", at: 1.2}
    ports: {r1:r2: {text: MTU 1400, tone: warn}}
  - caption: A 1,500-byte packet with DF set (1). r1 may not fragment it, so it drops it and returns ICMP Fragmentation Needed with Next-Hop MTU 1400.
    send:
      - {from: client, to: r1, label: "1500, DF=1", color: "#e8590c", drop: "too big, DF set"}
      - {from: r1, to: client, label: "ICMP 3/4, MTU 1400", color: "#c92a2a", at: 0.8}
  - caption: The client caches 1,400 for that destination and resends in smaller packets that fit the whole path. That's Path MTU Discovery.
    tables: {"client: path MTU cache": {set: [[198.51.100.10, 1400]]}}
    send: [{path: [client, r1, r2, web], label: "1400, DF=1", color: "#e8590c"}]
```

The same two cases as a ladder, one message per rung:

```play
zoom: next
say: >-
  So what happens when a 1,500-byte packet arrives at the router facing that 1,400-byte link? The Don't
  Fragment bit, DF, decides. Here the link from r1 to r2 has an MTU of 1,400. First, a packet with DF clear,
  zero. r1 splits it into two smaller fragments and copies the IPv4 header onto each, so they share one
  Identification number. It sets More Fragments on the first and the Fragment Offset on the second, and the
  web server reassembles them. Reassembly is expensive and fragile: losing one fragment drops the entire
  original packet. Now a packet with DF set, one. r1 may not fragment it, so it drops it and returns an ICMP
  Destination Unreachable, Fragmentation Needed and DF Set: type 3, code 4. The message carries the next-hop
  MTU, 1400, per RFC 1191. The client caches 1,400 for that destination and shrinks future packets to fit the
  whole path. That's Path MTU Discovery, or PMTUD.
mark: [(none), ~, "r1–r2 link: MTU 1400", "1500, DF=0", ["fragment 1 (MF)", "fragment 2"], ["fragment 1 (MF)", reassembles], reassembles, "1500, DF=1 (too big, DF set)", "ICMP 3/4, MTU 1400", ~, [caches MTU 1400, "1400, DF=1"], ~]
```

```mermaid
sequenceDiagram
  participant C as client
  participant R1 as r1
  participant R2 as r2
  participant W as web
  Note over R1,R2: r1–r2 link: MTU 1400
  C->>R1: 1500, DF=0
  R1->>W: fragment 1 (MF)
  R1->>W: fragment 2
  Note over W: reassembles
  C-xR1: 1500, DF=1 (too big, DF set)
  R1->>C: ICMP 3/4, MTU 1400
  Note over C: caches MTU 1400
  C->>W: 1400, DF=1
```

```quiz
question: "A path's smallest link has MTU 1,400. How much TCP data fits in one packet, with no options?"
choices:
  - text: "1,360 bytes"
    correct: true
    why: "1,400 − 20 (IPv4) − 20 (TCP) = 1,360."
  - text: "1,372 bytes"
    why: "That's the ICMP budget: ICMP's header is 8 bytes, TCP's is 20."
  - text: "1,460 bytes"
    why: "That's for a 1,500-byte MTU. The smallest link on the path sets the limit."
```

<details class="deeper"><summary>Going deeper: where Path MTU Discovery came from, and what it risks</summary>

Until 1990 a host had no standard way to find a path's MTU. The common rule was to send at most 576
bytes, or the first link's MTU if smaller, to anything off the local subnet. Many paths could carry
more, so hosts sent needlessly small packets, and some paths were narrower still, so fragmentation
still happened ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

RFC 1191, by J. Mogul (Digital Equipment Corporation's Western Research Laboratory) and S.
Deering (Stanford University), November 1990, came out of the IETF's MTU Discovery Working Group.
For the case against fragmentation it points to Kent and Mogul's 1987 paper "Fragmentation
Considered Harmful". Its acknowledgments credit Geof Cooper with first suggesting the mechanism, in
two short paragraphs that took the working group months to reinvent ([RFC
1191](https://www.rfc-editor.org/rfc/rfc1191.html)).

The design trusts ICMP, and its security considerations say what that costs ([RFC 1191
§8](https://www.rfc-editor.org/rfc/rfc1191.html#section-8)). A forged Too Big message claiming a much
smaller MTU can make progress very slow. One claiming a larger MTU could get packets dropped, so a
host should never raise its estimate because of a Too Big message.

The opposite failure, Too Big
messages that never arrive, is the black hole in "What goes wrong" below.

</details>

## What goes wrong

- **PMTUD black holes (RFC 2923):** If a firewall blocks all ICMP traffic, the router's Type 3 Code
  4 "Fragmentation Needed" message never reaches the sender. Small packets (pings, TCP handshakes)
  succeed, while large transfers silently stall.
- **Refused vs timed out:** An instant TCP `RST` (or ICMP Port Unreachable for UDP) proves the
  network delivered the packet and the service is not listening. A silent timeout points to a
  routing break, a down host or a firewall dropping packets.
- **Routing loops and TTL expiry:** Two routers can point at each other for the same destination. A
  packet then bounces between them until its TTL reaches zero and triggers ICMP Time Exceeded. That
  is loud in a capture, and fatal to reachability.

<details class="deeper"><summary>Going deeper: how operators live with PMTUD black holes</summary>

Three defenses against black holes are in use:

1. **Let the message through.** Filtering all ICMP is the cause. RFC 4890 lists the ICMPv6 messages
   a firewall must never drop, and the same reasoning applies to IPv4's Type 3, Code 4. Block echo
   if you must, never "fragmentation needed".
2. **Clamp the MSS.** A router at the narrow link rewrites the MSS option in every TCP `SYN` that
   passes, for example from 1,460 down to 1,360 for a 1,400-byte tunnel. Both ends then send
   segments that fit without ever needing PMTUD. Cisco IOS has this as ip tcp adjust-mss (Cisco, MSS adjustment concept document); it only helps TCP.
3. **Probe from the sender.** In Packetization Layer PMTUD (RFC 4821, RFC 8899), the transport tries
   a larger size and watches whether it is acknowledged. It settles on what works, with no ICMP
   needed. Linux can do this for TCP once it detects a black hole (`tcp_mtu_probing` = 1). QUIC
   (originally Quick UDP Internet Connections) is told to use it or classic PMTUD (RFC 9000 §14).

The symptom to recognize: the TCP handshake and the first small exchanges work, then the
connection stalls the moment a full-sized segment is sent. A capture on the sender shows the same
large segment retransmitted again and again with no acknowledgment and no ICMP message.

</details>

Step through the first item on that list, a PMTUD black hole:

```show
title: A PMTUD black hole
text: Same path, but a firewall rule on r2 drops every ICMP message. The web server's DF-set packets are too big for the r1–r2 link.
simplifies: The firewall is drawn on r2 and drops ICMP in both directions here; the black-hole effect only needs the Fragmentation Needed message to be lost on its way back.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: 192.168.1.10}
    r1: {at: [260, 130]}
    r2: {at: [480, 130], label: r2 + firewall}
    web: {at: [700, 130], kind: host, label: 198.51.100.10}
  links: [{client-r1: MTU 1500}, {r1-r2: MTU 1400}, {r2-web: MTU 1500}]
simulate:
  - caption: The web server sends a big 1,500-byte reply with DF set. r2 can't fit it on the 1,400-byte link, so it drops it.
    send: [{from: web, to: r2, label: "1500, DF=1", color: "#c2255c", drop: "too big, DF set"}]
  - caption: r2 should tell the web server with ICMP Fragmentation Needed, but its own firewall blocks ICMP. The web server never learns the smaller MTU.
    send: [{from: r2, to: web, label: "ICMP 3/4, MTU 1400", color: "#c92a2a", drop: ICMP blocked}]
  - caption: The web server retransmits the same big packet, which is dropped again. Small packets like the handshake and pings work; large transfers stall forever.
    send: [{from: web, to: r2, label: "1500, DF=1 (again)", color: "#c2255c", drop: "too big, DF set"}]
```

The same black hole as a ladder:

```play
zoom: next
say: >-
  Three things often go wrong with what this lesson covered. The first is a PMTUD black hole. Here's the
  same path, but a firewall rule on r2 drops every ICMP message. The web server sends a big 1,500-byte reply
  with DF set. r2 can't fit it on the 1,400-byte link, so it drops it. r2 should tell the web server with
  ICMP Fragmentation Needed, but its own firewall blocks ICMP, so the web server never learns the smaller
  MTU. The web server retransmits the same big packet, and it's dropped again. Small packets, like pings and
  TCP handshakes, succeed, while large transfers silently stall. The symptom to recognize: the handshake and
  the first small exchanges work, then the connection stalls the moment a full-sized segment is sent.
mark: [(none), ~, r2 + firewall, "1500, DF=1 (too big, DF set)", "r1–r2 link: MTU 1400", ["ICMP 3/4, MTU 1400 (ICMP blocked)", never learns the smaller MTU], "1500, DF=1 (again)", (none), ~]
```

```mermaid
sequenceDiagram
  participant W as web
  participant R2 as r2 + firewall
  participant R1 as r1
  Note over R2,R1: r1–r2 link: MTU 1400
  W-xR2: 1500, DF=1 (too big, DF set)
  R2-xW: ICMP 3/4, MTU 1400 (ICMP blocked)
  W-xR2: 1500, DF=1 (again)
  Note over W: never learns the smaller MTU
```

```quiz
question: "SSH logs in fine, but listing a big directory hangs. Pings work. Which fault fits?"
choices:
  - text: "A PMTUD black hole: big DF-set packets are dropped and the ICMP Fragmentation Needed never gets back"
    correct: true
    why: "Small packets fit every link; only big ones hit the narrow link. Without the ICMP message the sender keeps resending the same too-big packet."
  - text: "A routing loop"
    why: "A loop would stop small packets too, with TTL expiry, so login and pings would fail."
  - text: "Nothing is listening on the SSH port"
    why: "Then login would be refused at once with a RST; here it works."
```

```play
show: Handshake, refused, and a closed UDP port
say: >-
  The second is telling refused from timed out. An instant TCP RST, or an ICMP Port Unreachable for UDP,
  proves the network delivered the packet, and the service isn't listening. A fast RST means the problem is
  the service, not the path. A silent timeout points somewhere else: a routing break, a down host, or a
  firewall dropping packets.
card: [{still: 3}, ~, ~, ~]
mark: [(none), ["nobody here (RST)", "ICMP: port 9999 unreachable"], "nobody here (RST)", (none)]
```

The last item on that list, a routing loop:

```play
zoom: next
say: >-
  The third is a routing loop. Two routers can point at each other for the same destination. A packet then
  bounces between them, losing 1 from its TTL at every hop, until its TTL reaches zero and triggers ICMP
  Time Exceeded. That's loud in a capture, and fatal to reachability.
mark: [(none), [router 1, router 2], [router 1, router 2, ICMP Time Exceeded], ICMP Time Exceeded]
```

```mermaid
flowchart LR
  A[router 1] -->|"packet, TTL − 1"| B[router 2]
  B -->|"packet, TTL − 1"| A
  B -.->|TTL reaches zero| X[ICMP Time Exceeded]
```

## Seen in a running lab

In `basics-packets`, the same ping is visible on both sides of a router. Captured on r2's two links,
the IP addresses stay the same, while the MAC addresses, the TTL and the header checksum all
change between the captures:

```text
r2# tcpdump -nni eth1 -e -vv -x icmp
04:17:05.301592 1a:e3:01:ff:00:02 > aa:c1:ab:da:ab:7a, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, id 19693, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.1.10 > 198.51.100.10: ICMP echo request, id 5217, seq 1, length 64
	0x0000:  4500 0054 4ced 4000 3f01 02cc c0a8 010a
	0x0010:  c633 640a 0800 cdf0 1461 0001 41d6 186b
...
r2# tcpdump -nni eth2 -e -vv -x icmp
04:17:05.301611 aa:c1:ab:ce:df:da > aa:c1:ab:a7:2b:5c, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 62, id 19693, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.1.10 > 198.51.100.10: ICMP echo request, id 5217, seq 1, length 64
	0x0000:  4500 0054 4ced 4000 3e01 03cc c0a8 010a
	0x0010:  c633 640a 0800 cdf0 1461 0001 41d6 186b
...
```

The same two captures side by side:

```play
zoom: next
say: >-
  In the basics-packets lab, the same ping is visible on both sides of a router. Here it is, captured on
  r2's two links, eth1 and eth2. Compare the two columns. The two MAC addresses are the frame's source and
  destination, and they're different on each link: r1 to r2 on eth1, and r2 to web on eth2. The IP addresses, 192.168.1.10 to 198.51.100.10, are identical, and so are the id,
  19693, and the ICMP payload. The TTL went from 63 to 62, because r2 forwarded the packet: the client sent it
  with 64, and r1 made it 63.
mark: [(none), [on eth1 (r1 to r2), on eth2 (r2 to web)], ~, ["1a:e3:01:ff:00:02 > aa:c1:ab:da:ab:7a", "aa:c1:ab:ce:df:da > aa:c1:ab:a7:2b:5c"], ["192.168.1.10 > 198.51.100.10", "19693"], ["63", "62"]]
```

| | on eth1 (r1 to r2) | on eth2 (r2 to web) |
|---|---|---|
| MAC addresses (source > destination) | `1a:e3:01:ff:00:02 > aa:c1:ab:da:ab:7a` | `aa:c1:ab:ce:df:da > aa:c1:ab:a7:2b:5c` |
| IP addresses | `192.168.1.10 > 198.51.100.10` | `192.168.1.10 > 198.51.100.10` |
| id | 19693 | 19693 |
| ttl | 63 | 62 |
| ninth and tenth bytes: TTL and protocol | `3f01` | `3e01` |
| next two bytes: header checksum | `02cc` | `03cc` |

```play
zoom: same
say: >-
  This tcpdump output doesn't show the IPv4 header checksum value, so the dash x option dumps the packet
  bytes to show it. The first 20 bytes are the IPv4 header. Its ninth and tenth bytes are the TTL and the
  protocol, 1 for ICMP: three f, zero one on eth1, then three e, zero one on eth2. The next two bytes are the
  header checksum: zero two c c, then zero three c c. The TTL sits in the high byte of its 16-bit word, so
  lowering it by one lowers the sum by zero x, zero one zero zero. So the ones' complement checksum rises by
  exactly zero x, zero one zero zero. That's the incremental update RFC 1624 describes: a router fixes the
  checksum without adding up the whole header again.
mark: [(none), (none), ["3f01", "3e01"], ["02cc", "03cc"], ["3f01", "3e01"], ["02cc", "03cc"], ~]
```

Read the first line of each. The two MAC addresses before `ethertype` are the frame's source and
destination. They are different on each link: r1 to r2 on eth1, r2 to web on eth2.

The IP addresses
`192.168.1.10 > 198.51.100.10`, the `id 19693` and the ICMP payload are identical. The TTL went from
63 to 62 because r2 forwarded the packet (the client sent it with 64, r1 made it 63).

This tcpdump output doesn't show the IPv4 header checksum value, so `-x` dumps the packet bytes to
show it. The first 20 bytes are the IPv4 header:

- its ninth and tenth bytes (`3f01`, then `3e01`) are the TTL and the protocol (1 = ICMP);
- the next two (`02cc`, then `03cc`) are the header checksum.

The TTL sits in the high byte of its 16-bit word. Lowering it by one lowers the sum by `0x0100`, so
the ones' complement checksum rises by exactly `0x0100`: `0x02cc` + `0x0100` = `0x03cc`. That is the
incremental update RFC 1624 describes.

## Summary

- Each layer on the sender adds its own header, and the receiver strips the headers off again. The
  EtherType field in Ethernet and the Protocol field in IPv4 name what is inside.
- An Ethernet II frame has a 14-byte header, a payload of 46 to 1,500 bytes and a 4-byte FCS. A frame
  that fails the FCS check is discarded silently.
- Without options, the IPv4 header is 20 bytes. Its checksum covers only the header, and its TTL
  counts hops.
- A router builds a new Ethernet header, takes 1 off the TTL and updates the checksum. The IP
  addresses stay the same from end to end, unless NAT rewrites them.
- Port numbers tell programs and conversations apart. Two tabs open to one server differ in their
  source port.
- UDP sends without a handshake. TCP opens a connection with SYN, SYN-ACK and ACK. A closed TCP port
  answers with a reset, while a dropped SYN ends in a timeout.
- On a 1,500-byte link one packet carries up to 1,472 bytes of ICMP or UDP payload, or 1,460 bytes of
  TCP data. The smallest link on the path sets the limit.
- When a packet is too big, the DF bit decides: clear, the router fragments it; set, the router drops
  it and reports the next link's MTU. If a firewall blocks that report, large transfers stall.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Encapsulation | Wrapping data in a header; decapsulation strips the headers off again at the receiver | Encapsulation: wrapping data for the trip |
| EtherType | The 2-byte Ethernet field that names the protocol inside the frame | The Ethernet II frame (Layer 2) |
| FCS (Frame Check Sequence) | A 4-byte checksum at the end of a frame that detects bit errors | The Ethernet II frame (Layer 2) |
| TTL (Time to Live) | A hop counter set by the sender; every router takes 1 off, and a packet that runs out is destroyed | The IPv4 header (Layer 3) |
| Header checksum | Protects the IPv4 header only; each router updates it when the TTL changes | The IPv4 header (Layer 3) |
| Port number | A 16-bit integer that tells apart the conversations on one IP address | Transport headers: TCP, UDP and ports (Layer 4) |
| Ephemeral port | A temporary source port that a client chooses for an outbound conversation | Transport headers: TCP, UDP and ports (Layer 4) |
| 4-tuple | Source IP, source port, destination IP and destination port; with the protocol it is a 5-tuple | Transport headers: TCP, UDP and ports (Layer 4) |
| Three-way handshake | SYN, then SYN-ACK, then ACK, which opens a TCP connection | UDP vs TCP on the wire |
| MTU (Maximum Transmission Unit) | The largest IP packet, header plus payload, that fits inside one frame on a link | Maximum Transmission Unit (MTU) and Path MTU Discovery |
| Path MTU Discovery (PMTUD) | A sender sets DF, learns the smaller MTU from the router's ICMP message, and shrinks its packets | Maximum Transmission Unit (MTU) and Path MTU Discovery |
| PMTUD black hole | The ICMP message is blocked, so small packets succeed while large transfers stall | What goes wrong |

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
   program was listening on port 8080. In test B, no reply ever came back. Either a firewall
   dropped the SYN, or routing failed on the forward or return path.

   </details>

4. Why does Ethernet carry an EtherType field and IPv4 carry a Protocol field?

   <details class="deeper"><summary>Answer</summary>

   Each layer's header must tell the receiver which protocol is encapsulated inside its payload.
   Then the receiver can hand the bytes to the right parser. For example, `0x0800` tells Ethernet
   the payload is IPv4, and Protocol `6` tells IPv4 the payload is TCP.

   </details>

## Where you'll see this

- `basics-packets`: inspect Ethernet, IPv4, ICMP, TCP and UDP headers live, watch TTL step down
  across two routers, trigger a TCP RST and measure a 1,400-byte bottleneck with PMTUD.
- `basics-ethernet-arp`: examine the 14-byte Ethernet header, EtherType `0x0806` and MAC address
  structure in detail.
- `basics-ping-traceroute`: use TTL expiry (ICMP Type 11) and Port Unreachable (Type 3 Code 3) to
  map a network path.
- `tshoot-mtu-blackholes`: diagnose and fix a real PMTUD black hole.

## Reference

- [RFC 1071](https://www.rfc-editor.org/rfc/rfc1071.html) and [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): computing the Internet checksum, and updating it incrementally (checksum fold)
- [IEEE 802.3, Clause 3](https://standards.ieee.org/ieee/802.3/10422/): Ethernet frame format, length/type field, FCS.
- [RFC 791 §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): IPv4 header fields and fragmentation.
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): TTL decrement and ICMP Time Exceeded by routers.
- Jon Postel (ed.), ["Internet Protocol"](https://www.rfc-editor.org/rfc/rfc791.html), RFC 791, September 1981: the TTL as a self-destruct time limit in seconds, decreased by at least 1 even in under a second, the 255-second (4.25-minute) maximum, and higher-level protocols relying on it against old duplicates (sections 1.4, 3.1, 3.2; TTL backstory in The IPv4 header).
- F. Baker (ed.), ["Requirements for IP Version 4 Routers"](https://www.rfc-editor.org/rfc/rfc1812.html), RFC 1812, June 1995: the TTL works as a hop count limit, critical so routing problems can't melt down the network (section 5.3.1; TTL backstory).
- S. Deering and R. Hinden, ["Internet Protocol, Version 6 (IPv6) Specification"](https://www.rfc-editor.org/rfc/rfc8200.html), RFC 8200, July 2017: Hop Limit decremented by 1 per forwarding node, the IPv4 TTL renamed Hop Limit, and very few IPv4 implementations enforcing a lifetime (sections 3, 8.2; TTL backstory).
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): Ethernet II framing for IP: EtherType 0x0800, 46-byte minimum data (zero padding), 1,500-byte maximum.
- [University of Tartu course page, Ethernet frame](https://courses.cs.ut.ee/all/MTAT.08.003/mat/1int/course/module5/5.1.2.2/5.1.2.2.html): 64-byte minimum and 1,518-byte maximum frame, runt frames, 1,522 bytes with IEEE 802.3ac.
- [Cisco, Inter-Switch Link and IEEE 802.1Q frame format](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.html): 4-byte FCS (32-bit CRC), 4-byte 802.1Q tag.
- [RFC 2464](https://www.rfc-editor.org/rfc/rfc2464.html): IPv6 over Ethernet, EtherType 0x86DD; [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP EtherType 0x0806.
- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): the 6-bit DSCP; [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168.html): ECN.
- [IANA, Service Name and Transport Protocol Port Number Registry](https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.xhtml): the well-known and registered port assignments in the table (22, 25, 53, 67, 68, 80, 443, 3306, 8080).
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): ip_default_ttl (64), ip_local_port_range, and the SYN retry settings.
- [Microsoft, TCP/IP configuration parameters (Windows Server 2003)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc739819(v=ws.10)): DefaultTTL, default 128.
- [RFC 6093](https://www.rfc-editor.org/rfc/rfc6093.html): recommends against the TCP urgent mechanism; [RFC 7323 §2](https://www.rfc-editor.org/rfc/rfc7323.html#section-2): window scale sent only in SYN; [RFC 6528](https://www.rfc-editor.org/rfc/rfc6528.html): random initial sequence numbers against guessing; [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): 1-second initial retransmission timeout.
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP message types and codes (Destination Unreachable, Time Exceeded).
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html): the UDP header.
- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): the TCP header format; §3.5 the three-way handshake; §3.10.7.1 RST for a closed port.
- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6): port number ranges.
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery and the Next-Hop MTU field.
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html): TCP problems with PMTUD (black holes).
- [RFC 8900](https://www.rfc-editor.org/rfc/rfc8900.html): IP fragmentation considered fragile; §3.4, stateless firewalls and later fragments.
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html) and [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): packetization-layer PMTUD.
- [RFC 4890](https://www.rfc-editor.org/rfc/rfc4890.html): ICMPv6 messages firewalls should not filter.
- [Linux ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_syn_retries` (default 6), `tcp_syn_linear_timeouts` (default 4) and `tcp_mtu_probing` (TCP header and black-hole folds).
- [RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5): in IPv6, fragmentation is performed only by the source (fragmentation fold).
- [RFC 9000 §14](https://www.rfc-editor.org/rfc/rfc9000.html#section-14): QUIC datagram size, DPLPMTUD or PMTUD; [Roskind, QUIC: Quick UDP Internet Connections (2012–2013)](https://docs.google.com/document/d/1RNHkx_VvKWyWg6Lr8SZ-saqsQx7rFV-ev2jRFUoVD34/mobilebasic): the original name (black-hole fold).
- [Cisco, Ethernet MTU and TCP MSS Adjustment Concept for PPPoE](https://www.cisco.com/c/en/us/support/docs/ip/transmission-control-protocol-tcp/200932-Ethernet-MTU-and-TCP-MSS-Adjustment-Conc.html): MSS clamping on a router (`ip tcp adjust-mss` on Cisco IOS) rewrites the MSS in passing SYNs (black-hole fold).
- J. Mogul and S. Deering, ["Path MTU Discovery"](https://www.rfc-editor.org/rfc/rfc1191.html), RFC 1191, November 1990: the authors and the MTU Discovery Working Group, Geof Cooper's first suggestion (acknowledgments); §1, the 576-byte practice; reference [5], Kent and Mogul, "Fragmentation Considered Harmful", SIGCOMM '87; §8, forged Datagram Too Big messages (PMTUD history fold)
