# MTU, fragmentation, PMTUD, and encapsulation

Most network outages break everything at once. A **Maximum Transmission Unit (MTU) black hole** is
sneakier. Pings succeed, Secure Shell (SSH) logins open, and small web pages load. Yet the moment a
user downloads a file or runs a backup, the connection freezes with zero bytes delivered. This
lesson explains why packet size limits exist, and how Internet Protocol version 4 (IPv4) and
version 6 (IPv6) discover them. It then covers what happens when tunnels add extra headers, and how
hosts and routers cope when error messages are blocked.

## Link MTU, packet size, and segment size

Think of a link as a conveyor belt with boxes of a fixed size: a packet has to fit in one box. That
box size is the link's **MTU**. Precisely, it is the largest Layer 3 Internet Protocol (IP) packet, in
bytes, that fits in the payload of one Layer 2 frame. On standard Ethernet the MTU is **1,500 bytes**. The 14-byte
Ethernet header and the 4-byte Frame Check Sequence sit outside that count. Wide Area Network (WAN)
circuits, Point-to-Point Protocol over Ethernet (PPPoE) links and tunnels often have a smaller MTU.

Inside that IP packet sit the IP header, the transport header, and the application payload:

- **IPv4 TCP:** 20-byte IPv4 header + 20-byte Transmission Control Protocol (TCP) header (with no
  options) = 40 bytes of headers. On a 1,500-byte Ethernet Local Area Network (LAN), the largest
  TCP data payload is `1,500 − 40 = 1,460` bytes. That value is the **Maximum Segment Size
  (MSS)**; Request for Comments (RFC) 6691 explains how it is worked out.
- **IPv6 TCP:** 40-byte IPv6 header + 20-byte TCP header = 60 bytes of headers. On a 1,500-byte
  Ethernet link, the default MSS is `1,500 − 60 = 1,440` bytes.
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

During the TCP three-way handshake, each side announces its MSS in a TCP option inside the `SYN`
and `SYN-ACK` segments. The catch: each host works out its MSS from its **own interface MTU**. It
has no idea whether a narrower link sits three hops away in the middle of the network.

<details class="deeper"><summary>Going deeper: "MTU" means different numbers on different boxes</summary>

The IP MTU of 1,500 is the payload of an Ethernet frame. The frame itself is bigger: 14 bytes of
header (destination and source Media Access Control (MAC) addresses, EtherType), 4 more for each
802.1Q Virtual LAN (VLAN) tag, and a 4-byte Frame Check Sequence. So a full untagged frame is 1,518 bytes, and 1,522 with one tag.

Vendors don't agree on which number their `mtu` setting means. Some count only the IP packet
(1,500). Others count the Ethernet header too, so their default reads 1,514 (Juniper's "media
MTU" is one). Some set a separate "IP MTU" on the logical interface beneath a larger physical
"port MTU". Two routers
configured with the "same" number can therefore disagree by 14 or 18 bytes. When comparing two
ends of a link, convert both to the IP MTU before deciding they match.

**Jumbo frames** raise the IP MTU to about 9,000 bytes on links where every device supports it,
which is common inside data centers and storage networks. A path that mixes jumbo and standard
links works only if Path MTU Discovery (PMTUD, below) works, or every host is set to the smaller
size.

</details>

```quiz
question: "A host on a 1,500-byte Ethernet link opens an IPv6 TCP connection. What MSS does it advertise in its SYN?"
choices:
  - text: "1,460 bytes"
    why: "That is the IPv4 value: 1,500 minus 20 bytes of IPv4 header and 20 of TCP."
  - text: "1,440 bytes"
    correct: true
    why: "The IPv6 header is 40 bytes, so 1,500 − 40 − 20 leaves 1,440 bytes of TCP data."
  - text: "The smallest MTU on the path, minus headers"
    why: "The host only knows its own link MTU. It can't see a narrower link further along, which is why Path MTU Discovery (PMTUD) exists."
```

## Fragmentation: IPv4 versus IPv6

What happens when a router receives a 1,500-byte IP packet that must leave out a 1,460-byte link?

There are two possible answers: cut the packet into pieces, or drop it and tell the sender. Cutting
it up is called **fragmentation**. IPv4 allows it; IPv6 doesn't.

- **IPv4 (RFC 791):** the IPv4 header has an **Identification** field (16
  bits), a **Don't Fragment (DF)** flag, a **More Fragments (MF)** flag, and a **Fragment Offset**
  (13 bits, in 8-byte units). If `DF = 0`, the router may slice the packet into smaller fragments,
  and the destination puts them back together. If `DF = 1`, the router must not fragment; it drops
  the packet and tells the sender. Modern Linux TCP sets `DF = 1` on every segment. Fragmenting in
  the network wastes router Central Processing Unit (CPU) cycles, fails if any one fragment is lost,
  and confuses firewalls and load balancers.
- **IPv6 (RFC 8200 §4.5):** routers **never** fragment forwarded IPv6 packets. There is no DF bit,
  because "don't fragment" is always on. Every IPv6 link must carry at least **1,280 bytes** (RFC
  8200 §5). Only the host that sends the packet may fragment it, using a Fragment Extension Header,
  if it chooses.

<details class="deeper"><summary>Going deeper: why fragmentation is fragile</summary>

**Reassembly needs every piece.** The receiver holds fragments in memory until all have arrived,
keyed on source, destination, protocol and the 16-bit Identification field. Linux waits 30 seconds
(`ipfrag_time`) and then discards the partial packet. One lost fragment loses the whole packet, so
a 1% fragment loss on a packet split in three is roughly a 3% packet loss.

**The Identification field wraps.** At 16 bits it has 65,536 values. A host sending fast enough can
reuse an Identification while an old fragment with the same value is still waiting, and the receiver
glues a fragment of one packet to another; the checksum usually catches it, but not always (RFC
4963). On a 1 Gbit/s stream of fragmented 1,500-byte packets, wrap-around takes about 0.8 seconds
(65,536 × 1,500 bytes × 8 bits ÷ 10^9).

**Middle boxes can't see ports.** Only the first fragment carries the TCP or User Datagram Protocol
(UDP) header, so a firewall or a load balancer must either reassemble or guess for the rest. Many
simply drop non-first fragments. That is why large UDP replies disappear on some paths, for example
Domain Name System (DNS) answers with security signatures. DNS Flag Day 2020 recommended a default
DNS-over-UDP buffer size of 1,232 bytes for that reason.

</details>

```quiz
question: "A 1,500-byte IPv6 packet reaches a router whose egress link has a 1,350-byte MTU. What does the router do?"
choices:
  - text: "Splits it into two fragments, as an IPv4 router would with DF = 0"
    why: "IPv6 routers never fragment forwarded packets; only the source host may (RFC 8200 §4.5)."
  - text: "Drops it and sends ICMPv6 Packet Too Big, MTU 1,350, back to the source"
    correct: true
    why: "That is the only thing an IPv6 router may do, and the source is expected to send smaller packets."
  - text: "Forwards it anyway, since 1,350 is above the IPv6 minimum of 1,280"
    why: "The 1,280-byte minimum is what every link must carry, not permission to exceed a link's MTU."
```

Why hosts were asked to avoid fragmentation, and to find the path MTU instead, is the 1987 story told in `routing-reading-ipv6-nd-and-mtu`; what went wrong with that fix comes later in this lesson.

## Path MTU Discovery, step by step

Hosts only know the MTU of their own link. So they learn the rest from the network, with **Path MTU
Discovery (PMTUD)**. The idea is simple: send full-size packets that routers may not cut up, and
when one doesn't fit, the router says so and names the size that does. The sender shrinks its
packets to the smallest MTU along the whole path, the **Path MTU (PMTU)**.

- **IPv4 PMTUD (RFC 1191):** the sender sends packets with `DF = 1`. A router whose outgoing link
  is too small for a packet drops it. It sends back an ICMP message:
  **ICMP Type 3, Code 4 (Destination Unreachable: Fragmentation Needed and DF Set)**. The
  low 16 bits of the message's unused header word carry the **Next-Hop MTU** of the narrower link.
- **IPv6 PMTUD (RFC 8201):** a router that can't fit an IPv6 packet onto its outgoing link drops
  it. It sends back an **ICMPv6 Type 2, Code 0 (Packet Too Big, PTB)** message carrying a 32-bit
  **MTU** field.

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
title: ICMP Destination Unreachable, code 4, reporting a 1460-byte next hop
note: "Layout from RFC 792 and RFC 1191."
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
title: ICMPv6 Packet Too Big, reporting a 1460-byte next hop
note: "Layout from RFC 4443."
fields:
  - {name: Type, bits: 8, value: 2, about: "Packet Too Big"}
  - {name: Code, bits: 8, value: 0, about: "Always 0; set by the sender, ignored by the receiver"}
  - {name: Checksum, bits: 16, about: "Error check over the message and an IPv6 pseudo-header"}
  - {name: MTU, bits: 32, value: 1460, highlight: true, about: "Largest packet, in bytes, the next link can carry"}
  - {name: Original packet, bytes: var, value: "as much as fits in 1280 bytes", about: "Start of the dropped packet, so the sender can tell which connection it was"}
```

When the sender receives that error, its operating system first checks the quoted header. It then
**caches** the smaller PMTU for that destination address in its routing cache, for 10 minutes by
default on Linux. It shrinks the TCP segment size and sends the data again. Later packets cross the
narrow link cleanly.

<details class="deeper"><summary>Going deeper: what the sender checks before believing an ICMP error</summary>

A forged "Fragmentation Needed" could make a host shrink its packets to almost nothing, so stacks
don't trust these messages blindly (RFC 5927). Linux checks that the quoted header inside the error
matches a real connection: for TCP, that the quoted sequence number lies in the current send window.
An error that matches nothing is ignored.

There's also a floor. Linux won't lower an IPv4 path MTU below `min_pmtu`, 552 bytes by default; an
error claiming less sets the PMTU to 552 and sends further packets *without* DF, letting routers
fragment instead. IPv6 never goes below 1,280, the guaranteed minimum.

The cached value is per destination and expires (10 minutes on Linux, `mtu_expires`), after which
the host tries full-size packets again. That's deliberate: paths change, and a larger PMTU may be
available now. It also means an intermittent black hole can appear every ten minutes on a path that
works only because an old cached value hides the fault.

</details>

Notice where that ICMP error comes from: the bottleneck router *creates* it. On a Linux router, a
packet the router creates itself passes the local **output** firewall hook. A packet that only
passes through a router passes its **forward** hook instead. Either hook can drop PMTUD errors by
accident.

```show
title: PMTUD shrinks the packets to fit
text: A sender on a 1,500-byte link sends TCP data across a router whose next link carries 1,460 bytes.
simplifies: Generic stage. One data segment, IPv4; the IPv6 version is the same with ICMPv6 Packet Too Big.
stage:
  nodes:
    snd: {at: [60, 160], kind: host, label: sender}
    rtr: {at: [460, 160], label: bottleneck router}
    rcv: {at: [860, 160], kind: host, label: receiver}
  links: [{snd-rtr: 1500 B}, {rtr-rcv: 1460 B}]
tables:
  "sender: cached path MTU to receiver":
    columns: [destination, PMTU]
    rows:
      - [receiver, "1,500 (link MTU)"]
simulate:
  - caption: The sender sends a full 1,500-byte segment with Don't Fragment set. It doesn't fit the 1,460-byte link, so the router drops it.
    send: [{path: [snd, rtr, rcv], label: "1,500 B, DF", color: "#e8590c", drop: "1,500 > 1,460", pdu: {proto: IPv4 + TCP data, total length: "1,500", DF: 1}, tag: [total length, DF]}]
  - caption: The router sends ICMP Destination Unreachable, code 4, Fragmentation Needed, with the next link's MTU in it.
    send: [{from: rtr, to: snd, label: "Frag Needed, MTU 1460", color: "#1c7ed6", pdu: {proto: ICMP Destination Unreachable, Type: 3, Code: 4, Next-Hop MTU: "1,460"}, tag: [Next-Hop MTU]}]
    tables: {"sender: cached path MTU to receiver": {set: [[receiver, "1,460 (learned)"]]}}
  - caption: The sender checks the quoted header, caches the smaller path MTU, and resends the data in segments that fit. They cross cleanly.
    send: [{path: [snd, rtr, rcv], label: "1,460 B, DF", color: "#2b8a3e", pdu: {proto: IPv4 + TCP data, total length: "1,460", DF: 1}, tag: [total length]}]
```

```quiz
question: "Where does the ICMP Fragmentation Needed message come from, and where must it get to?"
choices:
  - text: "From the receiver, back to the sender"
    why: "The receiver never sees the oversized packet; it was dropped at the narrow link."
  - text: "From the router at the narrow link, back to the original sender"
    correct: true
    why: "The bottleneck router generates it, and it is useful only if it reaches the host that can make its packets smaller."
  - text: "From the sender, to warn routers of its packet size"
    why: "The sender only sets Don't Fragment; the routers report back when a packet doesn't fit."
```

## How MTU black holes happen

PMTUD depends completely on ICMP Type 3 Code 4 (IPv4) or ICMPv6 Type 2 (IPv6) reaching the
original sender. A firewall can drop those messages: on the way back, on the sender, or on the
bottleneck router itself. Then the feedback loop breaks:

1. Small packets (pings, Domain Name System (DNS) queries, TCP `SYN` / `SYN-ACK` at ~60 bytes)
   sail through the narrower link without trouble.
2. The sender finishes the TCP handshake and sends its first full-sized data segment (1,500 bytes,
   `DF = 1`).
3. The bottleneck router drops it and sends an ICMP error, which a firewall silently discards.
4. The sender hears nothing, assumes packet loss, and retransmits the **exact same 1,500-byte
   segment** again and again until TCP times out.

Because of this failure mode, **RFC 4890 §4.3.1** explicitly recommends permitting ICMPv6 Type 2
(Packet Too Big) unconditionally through every firewall.

### What went wrong after RFC 1191

Path MTU Discovery brought a failure of its own. Some devices dropped too-big packets without sending
the ICMP message at all. Firewalls near the sender often dropped that message, because ICMP was a
common tool of denial-of-service attacks. RFC 2923 (September 2000) describes the result: pings and
the small handshake work, then the first full-size segment vanishes and the connection hangs, a
**black hole**. It notes that firewalls are often misconfigured to suppress all ICMP.

How common was it? Mogul's 2019 retrospective reports a 2010 measurement by Luckie and Stasiewicz
that found PMTUD failing on 5% to 18% of paths, depending on the MTU of the narrow link.
**RFC 2923's answer was twofold: fix the network so the ICMP gets through, and let TCP notice
repeated timeouts and try smaller packets on its own.** The first became RFC 4890's rule above; the
second is the probing described next.

```show
title: A PMTUD black hole, step by step
text: Host A talks to host B through a router with a narrower next link, and a firewall that drops ICMP.
simplifies: One router, one firewall and one narrow link; real TCP backs off its retransmissions over minutes before it gives up.
stage:
  nodes:
    a: {at: [60, 200], kind: host, label: host A}
    fw: {at: [300, 200], label: firewall}
    r1: {at: [560, 200]}
    b: {at: [880, 200], kind: host, label: host B}
  links: [{a-fw: MTU 1500}, {fw-r1: MTU 1500}, {r1-b: MTU 1400}]
simulate:
  - caption: The handshake's small packets fit every link, so SYN and SYN-ACK get through and the connection opens.
    send:
      - {path: [a, fw, r1, b], label: SYN, color: "#1c7ed6"}
      - {path: [b, r1, fw, a], label: SYN-ACK, color: "#1c7ed6", at: 1.0}
  - caption: A sends its first full-size segment, 1,500 bytes with Don't Fragment set. It is too big for the r1–b link, so r1 drops it and sends ICMP Fragmentation Needed with MTU 1,400.
    send:
      - {path: [a, fw, r1, b], label: "1500, DF", color: "#e8590c", drop: too big}
      - {path: [r1, fw, a], label: "ICMP: MTU 1400", color: "#2b8a3e", at: 1.0, drop: ICMP blocked}
    ports: {fw:a: {text: drops all ICMP, tone: bad}}
  - caption: A never hears why. It thinks the segment was lost and resends the same 1,500 bytes, which is dropped again, until the connection times out.
    send:
      - {path: [a, fw, r1, b], label: "resend 1500", color: "#e8590c", drop: too big}
    ports: {a:fw: {text: retrying, tone: warn}}
  - caption: "In the end, RFC 2923 (2000) called this a black hole and asked for two fixes: let the ICMP through, or have TCP try smaller packets after repeated timeouts. A 2010 study found PMTUD failing on 5–18% of paths."
    ports: {fw:a: {text: allow ICMP, tone: ok}, a:fw: {text: or probe smaller, tone: ok}}
```

### Coping without ICMP: PLPMTUD

What if the ICMP errors never come? Modern stacks can also find the size themselves, with
**Packetization Layer Path MTU Discovery (PLPMTUD)**. RFC 4821 defines it for TCP. RFC 8899 defines
it for datagram transports such as QUIC (RFC 9000; once short for Quick UDP Internet Connections),
which runs over User Datagram Protocol (UDP). Instead of trusting ICMP alone, the transport layer
notices retransmissions that keep vanishing, and probes with smaller segments until
acknowledgments come back. PLPMTUD is a useful safety net. But it is slow to react, off by default
on many hosts, and no substitute for working ICMP or a well-planned MTU.

<details class="deeper"><summary>Going deeper: PLPMTUD in the Linux TCP stack</summary>

Linux controls TCP's packetization-layer probing with `tcp_mtu_probing`, which takes three values:
0 turns it off, 1 leaves it off until the stack detects an ICMP black hole, and 2 always uses it.
The upstream kernel leaves it at 0. With probing on, a connection whose full-size segments keep
timing out turns probing on at the first timeout; at each further timeout it halves the low end of
its search, never starting higher than `tcp_base_mss` (1,024 bytes by default). It then searches
upward from there, testing larger segments and keeping the largest size that is acknowledged. Once
settled it re-probes every 10 minutes by default (`tcp_probe_interval`, following RFC 4821), in case the path
has grown.

What it means in practice: on a default Linux host a black hole stalls the transfer as described
above. With `tcp_mtu_probing = 1`, the same transfer stalls for a few retransmission timeouts, then
resumes with smaller segments, which looks like a slow start to a download rather than a hang. A
capture tells the two apart: segments that shrink after a run of retransmissions, then grow again
in steps, are PLPMTUD at work.

</details>

```show
title: When the ICMP error never arrives
text: The same path as before, but something on the way back discards the ICMP error.
simplifies: Generic stage; where the filter sits is left open on purpose, since it could be on any device the error crosses.
stage:
  nodes:
    snd: {at: [60, 160], kind: host, label: sender}
    rtr: {at: [460, 160], label: bottleneck router}
    rcv: {at: [860, 160], kind: host, label: receiver}
  links: [{snd-rtr: 1500 B}, {rtr-rcv: 1460 B}]
simulate:
  - caption: The handshake's SYN and SYN, ACK are about 60 bytes. They fit everywhere, so the connection opens and looks healthy.
    send:
      - {path: [snd, rtr, rcv], label: "SYN", color: "#e8590c"}
      - {path: [rcv, rtr, snd], label: "SYN, ACK", color: "#2b8a3e", at: 0.6}
  - caption: The first full-size data segment is dropped at the narrow link, and the router sends Fragmentation Needed as before.
    send:
      - {path: [snd, rtr, rcv], label: "1,500 B, DF", color: "#e8590c", drop: "1,500 > 1,460"}
  - caption: This time the error is discarded on its way back. The sender never learns the path MTU.
    send: [{from: rtr, to: snd, label: "Frag Needed", color: "#1c7ed6", drop: "filtered on the way back"}]
  - caption: The sender assumes plain loss and resends the same 1,500-byte segment, again and again, until TCP gives up. Small packets still work, large ones never do.
    send: [{path: [snd, rtr, rcv], label: "1,500 B again", color: "#e8590c", drop: "1,500 > 1,460"}]
```

```show
title: A black hole as the client saw it
text: A throwaway run of tshoot-mtu-blackholes, solved, with one rule added on r2 for this lesson only, dropping the Fragmentation Needed errors it sends. The client then sent 30,000 bytes to a listener on web.
simplifies: The capture on the client is trimmed to one message per kind; the retransmissions are summed up from ss, read about four seconds in. Which router drops the error doesn't matter to the client, so the middle party is just "the router".
scene:
  type: ladder
  parties: [{client: client}, {rtr: the router}, {web: web}]
  from: "throwaway run of tshoot-mtu-blackholes, tcpdump 4.99.4 and ss on client, nft on r2"
simulate:
  - caption: The handshake's segments are 60, 60 and 52 bytes. They fit everywhere, so the connection opens and looks healthy.
    send:
      - {from: client, to: web, label: "SYN, 60 B", time: "+0 ms"}
      - {from: web, to: client, label: "SYN-ACK, 60 B", time: "+0.1 ms"}
      - {from: client, to: web, label: "ACK, 52 B", time: "+0.2 ms"}
  - caption: The client sends full-size 1,500-byte segments with Don't Fragment set. The router can't put them on the 1,400-byte link, so it drops them.
    send:
      - {from: client, to: rtr, label: "data, 1,500 B, DF (x5)", time: "+0.2 ms"}
    mark: {rtr: {text: "too big: 1,500 > 1,400", tone: bad}}
  - caption: The router sends Fragmentation Needed for each, but the added rule drops them on the way out. r2's rule counted 15 by the end.
    send:
      - {from: rtr, to: client, label: "Frag Needed, MTU 1400", drop: "filtered"}
    mark: {rtr: {text: "15 errors filtered", tone: bad}}
  - caption: One shorter segment, 1,004 bytes, fits and arrives. web's 64-byte ACK acknowledges nothing new, because the bytes before it never came.
    send:
      - {from: client, to: web, label: "data, 1,004 B", time: "+0.3 ms"}
      - {from: web, to: client, label: "ACK, 64 B", time: "+0.3 ms"}
  - caption: The client resends the same 1,500-byte segments into the same drop. ss shows the timer backed off four times (rto 3,216 ms), 7,240 bytes resent, cwnd 1 and pmtu still 1500. Small packets still work, large ones never do.
    send:
      - {from: client, to: rtr, label: "data, 1,500 B, again", drop: "1,500 > 1,400"}
    mark: {client: {text: "pmtu 1500, backoff 4", tone: warn}}
  - caption: With the rule removed, the same transfer goes through. The error reaches the client, which learns the path MTU and sends smaller segments.
    mark: {client: {text: "transfer completes", tone: ok}, rtr: null}
```

```quiz
question: "SSH logins work through a link, but a file copy over the same path stalls with no data delivered. Which explanation fits best?"
choices:
  - text: "The route to the server is missing"
    why: "Then the login couldn't open either; it uses the same route."
  - text: "Full-size packets are dropped at a narrow link and the ICMP error never reaches the sender"
    correct: true
    why: "Small packets fit and the handshake succeeds; the first full-size segments vanish and the sender is never told to shrink them."
  - text: "The server's disk is full"
    why: "A full disk is reported by the application, not as a silent stall with retransmissions in a capture."
```

## Encapsulation overhead in overlays

A tunnel puts a whole packet inside another one, like a letter in a second envelope. The inner IP
packet gets an outer header so it can cross the network underneath, the **underlay**. The
underlay's MTU doesn't grow, so every byte of outer header comes straight out of the inner packet's
budget:

| Encapsulation | Typical outer overhead (IPv4 underlay) | Inner IP MTU on a 1,500 B underlay | Safe IPv4 TCP MSS (inner MTU − 40) |
|---|---|---|---|
| None (native IPv4) | 0 B | 1,500 B | 1,460 B |
| IP-in-IP (RFC 2003) | 20 B (outer IPv4) | 1,480 B | 1,440 B |
| Generic Routing Encapsulation (GRE, RFC 2784) | 24 B (20 B IPv4 + 4 B GRE) | 1,476 B | 1,436 B |
| Virtual Extensible LAN (VXLAN, RFC 7348) | 50 B (20 B IPv4 + 8 B UDP + 8 B VXLAN + 14 B inner Eth) | 1,450 B | 1,410 B |
| IPsec Encapsulating Security Payload (ESP) tunnel | ~56–73 B (depends on cipher, padding, and Network Address Translation (NAT) Traversal) | ~1,427–1,444 B | ~1,387–1,404 B |

### Worked byte-budget example (neutral 1,500-byte underlay)

Suppose a Generic Routing Encapsulation (GRE) tunnel runs across a 1,500-byte Ethernet underlay. It
has no optional GRE checksum or key fields, so the GRE header is 4 bytes, and the outer IPv4
header is 20 bytes:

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

Follow one full-size segment through the tunnel and the budget is visible hop by hop. On the client's
LAN it is a plain packet. At the tunnel head-end two headers are added in front; at the far end they
are removed again.

```figure
type: stack
title: One largest-possible TCP segment crossing a GRE tunnel over a 1,500-byte underlay
layers:
  - {name: Outer IPv4, bytes: 20, group: added by the tunnel}
  - {name: GRE, bytes: 4, group: added by the tunnel}
  - {name: Inner IPv4, bytes: 20}
  - {name: TCP, bytes: 20}
  - {name: Data, bytes: 1436, highlight: true}
hops:
  - {at: "client → tunnel edge", values: {Inner IPv4: "1,476 B total", Data: "1,436 B"}, drop: [Outer IPv4, GRE]}
  - {at: "tunnel edge → far end", values: {Outer IPv4: "1,500 B total", GRE: "proto 0x0800", Inner IPv4: "1,476 B total", Data: "1,436 B"}}
  - {at: "far end → server", values: {Inner IPv4: "1,476 B total", Data: "1,436 B"}, drop: [Outer IPv4, GRE]}
```

If the underlay itself has a smaller MTU, say a WAN link narrower than 1,500 bytes, start the
subtraction from **that** MTU, not from 1,500. And if the tunnel interface's MTU is set higher than
the underlay allows, the tunnel head-end builds outer packets that are too big. A router further
along then drops them.

```quiz
question: "A VXLAN overlay (50 bytes of outer headers) runs over a 1,500-byte IPv4 underlay. What is the largest inner IP packet that fits?"
choices:
  - text: "1,500 bytes, because VXLAN hides its own headers"
    why: "Every outer byte comes out of the underlay's 1,500, so the inner packet must shrink."
  - text: "1,450 bytes"
    correct: true
    why: "1,500 − 50 bytes of outer IPv4, UDP, VXLAN and inner Ethernet header leaves 1,450 for the inner IP packet."
  - text: "1,410 bytes"
    why: "That is the inner TCP MSS: 1,450 minus 40 bytes of inner IPv4 and TCP headers."
```

## TCP MSS clamping

Sometimes you can't make PMTUD work end to end. An old server's firewall drops ICMP Fragmentation
Needed and can't be changed, or an outside network strips ICMP errors. For TCP traffic there is a
workaround. A router at the tunnel or WAN edge can stop oversized segments before any data flows,
with **TCP MSS clamping**.

The edge router watches the three-way handshake. It catches the `SYN` and `SYN-ACK` packets that
cross the narrow interface, and lowers the TCP MSS option in them. The new value is `effective IP
MTU − 40` for IPv4, or `effective IP MTU − 60` for IPv6. Both ends then use the smaller MSS from
the first data segment on. No packet ever exceeds the narrow link's MTU, and PMTUD is never needed.

Clamping has one major limitation: it only works for **TCP**, because only TCP negotiates an MSS
option in its handshake. UDP and QUIC carry no TCP MSS option; they still rely on PMTUD, PLPMTUD,
or an accurately sized tunnel MTU.

```show
title: Clamping the MSS at the tunnel edge
text: A Generic Routing Encapsulation (GRE) tunnel over a 1,500-byte underlay carries inner packets of at most 1,476 bytes.
simplifies: Generic stage, using the byte budget from the worked example above; only the handshake is shown.
stage:
  nodes:
    cli: {at: [60, 160], kind: host, label: client}
    edge: {at: [400, 160], label: tunnel edge}
    far: {at: [680, 160], label: far tunnel end}
    srv: {at: [940, 160], kind: host, label: server}
  links: [cli-edge, {edge-far: GRE}, far-srv]
simulate:
  - caption: The client's SYN offers MSS 1,460, worked out from its own 1,500-byte link. It knows nothing about the tunnel.
    send: [{from: cli, to: edge, label: "SYN, MSS 1460", color: "#e8590c", pdu: {proto: TCP, flags: SYN, MSS option: "1,460"}, tag: [MSS option]}]
  - caption: The edge router rewrites the MSS option to 1,436, the tunnel's 1,476-byte inner MTU minus 40 bytes of IPv4 and TCP headers.
    send: [{path: [edge, far, srv], label: "SYN, MSS 1436", color: "#e8590c", pdu: {proto: TCP, flags: SYN, MSS option: "1,436"}, tag: [MSS option], new: [MSS option]}]
  - caption: The SYN, ACK is clamped the same way on its way back. Both ends now send at most 1,436 bytes of data per segment, which fits the tunnel, so no ICMP error is ever needed.
    send: [{path: [srv, far, edge, cli], label: "SYN, ACK, MSS 1436", color: "#2b8a3e", pdu: {proto: TCP, flags: "SYN, ACK", MSS option: "1,436"}, tag: [MSS option]}]
```

```quiz
question: "What exactly does MSS clamping change?"
choices:
  - text: "The MTU of the tunnel interface"
    why: "The interface MTU stays as it is; clamping works on the TCP handshake."
  - text: "The MSS option in TCP SYN and SYN, ACK segments crossing the router"
    correct: true
    why: "Both ends then agree to smaller segments from the first data packet on, so nothing oversized is ever sent."
  - text: "Every TCP data segment, by cutting it to size"
    why: "The router doesn't touch data segments; the hosts send them small because of the clamped MSS."
```

## How to recognize and isolate an MTU fault

When a ticket says "pings work and logins connect, but transfers hang":

1. **Test with sized DF probes:** send an ICMP or ICMPv6 probe with Don't Fragment set and a large
   payload. Halve the gap between sizes that work and fail until you find the largest size that
   succeeds. Add 28 bytes (IPv4) or 48 bytes (IPv6) to get the exact Path MTU.
2. **Compare both ends of each link in IP MTU terms:** vendors count the `mtu` setting differently.
   Two ends that show the "same" number can differ by 14 or 18 bytes (see the fold on MTU numbers
   above).
3. **Watch the ICMP return path:** capture ICMP / ICMPv6 on the bottleneck router's ingress
   interface and hop by hop back toward the sender. Confirm whether Fragmentation Needed / Packet
   Too Big is generated, leaves the bottleneck router, and reaches the sender.
4. **Flush cached PMTU entries** before re-testing, so a 10-minute-old cached value does not hide a
   current failure.
5. **Check encapsulation math and TCP MSS options:** on an overlay, subtract the outer header size
   from the smallest underlay MTU. Check the tunnel interface MTU, and read the `mss` option in
   captured `SYN` and `SYN-ACK` frames.
6. **Know whether the host probes on its own:** with packetization-layer probing on
   (`tcp_mtu_probing`), a black hole looks like a slow start to a transfer rather than a hang (see
   the PLPMTUD fold above).

Step 1 deserves a picture, because the arithmetic trips people up. The probe's payload is not the
packet: an IPv4 ping adds 20 bytes of IPv4 header and 8 of ICMP header, so a 1,472-byte payload makes
a 1,500-byte packet. Halving the gap between the largest size that worked and the smallest that
failed finds the exact limit in about a dozen probes.

```show
title: Finding a path MTU with Don't Fragment pings
text: The search on a real path, client to web in tshoot-mtu-blackholes, whose narrow WAN link carries 1,400 bytes. Each ping sets Don't Fragment (-M do); -s is the payload.
simplifies: Each probe's output is trimmed to the lines that answer it. Between probes the client's cached path MTU was flushed, so each failure shows the router's report again. The run was of the healthy, solved lab.
scene: {type: terminal, host: "client", prompt: "$", from: "throwaway run of tshoot-mtu-blackholes (solved), iputils ping 20240117 on client"}
simulate:
  - caption: "A 1,472-byte payload makes a 1,500-byte packet. The router before the narrow link, 10.0.1.1, drops it and reports Fragmentation Needed with the next hop's MTU, 1,400. From then on the kernel refuses large pings itself."
    run:
      cmd: ping -c 2 -W 1 -M do -s 1472 192.168.2.10
      out: |
        PING 192.168.2.10 (192.168.2.10) 1472(1500) bytes of data.
        From 10.0.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)
        ping: local error: message too long, mtu=1400
        2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1011ms
      hl: {"Frag needed and DF set (mtu = 1400)": warn}
  - caption: Try lower, 1,400 bytes of payload, a 1,428-byte packet. Still too big.
    run:
      cmd: ping -c 2 -W 1 -M do -s 1400 192.168.2.10
      out: |
        PING 192.168.2.10 (192.168.2.10) 1400(1428) bytes of data.
        From 10.0.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)
      hl: {"1400(1428)": warn}
  - caption: 1,372 bytes of payload make a 1,400-byte packet. It fits, and both replies come back.
    run:
      cmd: ping -c 2 -W 1 -M do -s 1372 192.168.2.10
      out: |
        PING 192.168.2.10 (192.168.2.10) 1372(1400) bytes of data.
        1380 bytes from 192.168.2.10: icmp_seq=1 ttl=61 time=0.351 ms
        1380 bytes from 192.168.2.10: icmp_seq=2 ttl=61 time=0.181 ms
        2 packets transmitted, 2 received, 0% packet loss, time 1055ms
      hl: {"1372(1400)": ok, "0% packet loss": ok}
  - caption: One byte more, 1,401 bytes, fails. The gap has closed. The largest working payload plus 28 bytes of headers is the path MTU, 1,372 + 28 = 1,400.
    run:
      cmd: ping -c 2 -W 1 -M do -s 1373 192.168.2.10
      out: |
        PING 192.168.2.10 (192.168.2.10) 1373(1401) bytes of data.
        From 10.0.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)
      hl: {"1373(1401)": bad}
  - caption: tracepath does the same search for you, hop by hop. On the line for 10.0.1.1 at hop 3 it reports pmtu 1400, and its summary says the same.
    run:
      cmd: tracepath -n 192.168.2.10
      out: |
         1?: [LOCALHOST]                      pmtu 1500
         1:  192.168.1.1                                           0.163ms
         1:  192.168.1.1                                           0.022ms
         2:  10.0.1.1                                              0.053ms
         3:  10.0.1.1                                              0.022ms pmtu 1400
         3:  10.0.2.1                                              0.067ms
         4:  192.168.2.10                                          0.076ms reached
             Resume: pmtu 1400 hops 4 back 4
      hl: {"pmtu 1400": ok}
```

## Seen in a running lab

The `tcp-segments-latency-pmtud` lab has a 1,400-byte WAN link between r1 and r2, with 1,500-byte
LANs on either side, so the same search ends at a different number there:

```text
client# ping -c1 -M do -s 1372 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 1372(1400) bytes of data.
1380 bytes from 192.168.2.10: icmp_seq=1 ttl=62 time=41.2 ms
...
client# ping -c1 -M do -s 1373 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 1373(1401) bytes of data.
From 192.168.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)
...
client# ip route get 192.168.2.10
192.168.2.10 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0
    cache expires 600sec mtu 1400
client# ping -c1 -M do -s 1373 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 1373(1401) bytes of data.
ping: local error: message too long, mtu=1400
...
```

ping prints both sizes: `1372(1400)` is the payload and the whole IPv4 packet. The 1,400-byte packet
gets an answer (`1380 bytes` is the reply's ICMP part: the payload plus the 8-byte ICMP header). The
1,401-byte packet doesn't fit r1's WAN link, so r1 (`192.168.1.1`) drops it and sends back
Fragmentation Needed carrying the next-hop MTU, 1400. The client's kernel stores that in its route
cache for this destination (`mtu 1400`, kept for 600 seconds, then forgotten and probed again).
Now the client knows: a second 1,401-byte ping never leaves the host, and fails locally with
`message too long`.

So 1,372 bytes of payload plus 28 bytes of headers is 1,400, the WAN link's MTU.

```quiz
question: "Don't Fragment pings from an IPv4 host succeed with a 1,252-byte payload and fail with 1,253. What is the path MTU?"
choices:
  - text: "1,252 bytes"
    why: "That is only the ICMP data. The packet also carries 20 bytes of IPv4 header and 8 of ICMP header."
  - text: "1,280 bytes"
    correct: true
    why: "1,252 + 28 bytes of IPv4 and ICMP headers makes a 1,280-byte packet, the largest that crosses."
  - text: "1,300 bytes"
    why: "Adding 48 is the IPv6 overhead (40 + 8); this probe was IPv4."
```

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

- `tshoot-mtu-blackholes`: three tickets where small packets get through and bulk transfers stall,
  over IPv4, over IPv6 and through a GRE overlay.
- `tshoot-capstone`: the final lab, a multi-protocol outage across an Open Shortest Path First
  (OSPF) underlay, Border Gateway Protocol (BGP) edge routing and a GRE overlay, where packet size is one of the things you may need to rule in or out.

## Reference

- Jeffrey C. Mogul and Christopher A. Kantarjiev, ["Retrospective on 'Fragmentation Considered Harmful'"](https://ccronline.sigcomm.org/wp-content/uploads/2019/10/acmdl19-328.pdf), ACM SIGCOMM Computer Communication Review, October 2019, §3: devices that drop too-big packets without ICMP, firewalls dropping ICMP as an attack vector, and its report of Luckie and Stasiewicz's 2010 measurement of a 5–18% PMTUD failure rate (What went wrong after RFC 1191)
- Kevin Lahey, ["TCP Problems with Path MTU Discovery"](https://www.rfc-editor.org/rfc/rfc2923), RFC 2923, September 2000, §2.1: black holes, firewalls often misconfigured to suppress all ICMP, the symptom of a working handshake and a stalled transfer, and the fixes of repairing the network and falling back to smaller packets after repeated timeouts (What went wrong after RFC 1191)
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): IPv4 fragmentation fields
- [RFC 8200 §4.5 and §5](https://www.rfc-editor.org/rfc/rfc8200#section-5): IPv6 fragmentation and the 1,280-byte minimum
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191) and [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201): Path MTU Discovery for IPv4 and IPv6
- [RFC 4443 §3.2](https://www.rfc-editor.org/rfc/rfc4443#section-3.2): ICMPv6 Packet Too Big
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890#section-4.3.1): ICMPv6 messages a firewall must not drop
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821) and [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899): packetization-layer PMTUD
- [RFC 4963](https://www.rfc-editor.org/rfc/rfc4963): IPv4 reassembly errors at high data rates
- [RFC 5927](https://www.rfc-editor.org/rfc/rfc5927): ICMP attacks against TCP, and validating ICMP errors
- [RFC 6691](https://www.rfc-editor.org/rfc/rfc6691): TCP options and the MSS
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `ipfrag_time`, `min_pmtu`, `mtu_expires`, `tcp_mtu_probing`, `tcp_base_mss`, `tcp_probe_interval`
- [Linux net/ipv4/tcp_timer.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c): `tcp_mtu_probing()`, black-hole detection on retransmission timeouts
- [Linux net/ipv4/tcp_ipv4.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_ipv4.c) and [include/net/tcp.h](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h): `tcp_sk_init()` sets `tcp_base_mss` to `TCP_BASE_MSS` (1024) and leaves `tcp_mtu_probing` at 0
- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784): the 4-byte GRE header without checksum, key or sequence number
- [Juniper, Media MTU](https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-fundamentals/topics/topic-map/media-mtu.html): a 1,514-byte media MTU for a 1,500-byte IP MTU
- [DNS Flag Day 2020](https://www.dnsflagday.net/2020/): the 1,232-byte default buffer size
