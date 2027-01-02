# MSS and path MTU discovery

## Introduction

**The problem.** The Transmission Control Protocol (TCP) cuts its byte stream into segments, and
each segment must fit in one packet on every link of the path. The sender only knows its own link.
A tunnel or any narrower link further on carries smaller packets, and a packet too big for it must
be split into fragments or dropped. So a sender has to learn the largest packet the whole path
carries, its path Maximum Transmission Unit (MTU), and size its segments to fit.

**Where it came from.** **The method, 1990.** Jeffrey Mogul of Digital Equipment Corporation and Steve Deering of Stanford
University published the discovery method in November 1990. They credit Geof Cooper, who had set out
all the basic ideas in two short paragraphs that took the working group months to reinvent ([Request for Comments (RFC)
1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

**Where this lab fits.** This is the first of five labs in the segments and latency series, after the
queue series (`tcp-queues-ecn-ecn`). It shows the method working through a 1,400-byte tunnel. Next,
`tcp-segments-latency-mss-clamping` breaks it, `tcp-segments-latency-nagle` and
`tcp-segments-latency-offloads` look at segments that are too small and too big, and
`tcp-segments-latency-keepalives` at a connection that sends none at all.

## Before you start

- `tcp-connections-handshake`: the three-way handshake, and the options that each side puts in its
  synchronize segment (SYN), the Maximum Segment Size (MSS) among them.

## Scenario

The office reaches the data center through a tunnel. A tunnel adds its own headers, so the Wide
Area Network (WAN) link `r1`–`r2` carries only 1,400-byte packets. Both Local Area Networks (LANs)
carry 1,500. Nobody configured anything about this on `client` or `server`. In this series you'll
see how the Transmission Control Protocol (TCP) copes with the narrow link, and what breaks when it
can't. You'll also meet a few other things that decide how big and how fast a segment is.

| Node | Role | Address |
|---|---|---|
| `client` | office PC | `192.168.1.10/24`, gateway `192.168.1.1`, Maximum Transmission Unit (MTU) 1500 |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24` (MTU 1500), eth2 `10.0.1.0/31` (MTU 1400, 10 ms) |
| `r2` | data center router (FRR) | eth1 `10.0.1.1/31` (MTU 1400, 10 ms), eth2 `192.168.2.1/24` (MTU 1500) |
| `server` | web server (`/report.bin`, 300 kilobytes (KB)) and `rpcd` on TCP 7100 | `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### MTU and MSS: the link's size and the segment's size

Two numbers decide how big a TCP packet can be. One belongs to the link, the other to TCP.

- **MTU** is the biggest Internet Protocol (IP) packet, header and payload together, that one link
  carries without fragmenting. Standard Ethernet carries **1,500 bytes**.
- A tunnel wraps each packet in outer headers, so less room is left inside. Generic Routing
  Encapsulation (GRE), IPsec, Virtual Extensible LAN (VXLAN) and Point-to-Point Protocol over
  Ethernet (PPPoE) all do this. Here the tunnel leaves **1,400 bytes**.
- **MSS** is the biggest TCP payload one segment carries: the MTU minus the basic IP and TCP
  headers (Request for Comments (RFC) 1122 §4.2.2.6, RFC 9293 §3.7.1). On a 1,500-byte IPv4
  Ethernet link, `MSS = 1,500 − 20 (IP) − 20 (TCP) = 1,460 bytes`. Over IPv6, with its 40-byte
  header, it is 1,440 bytes.
- TCP timestamps, when they are on, take 12 more bytes in every segment. Each data segment then
  carries at most `1,460 − 12 = 1,448 bytes` of application data.

Each host announces its MSS during the three-way handshake. It works the number out **only from
its own directly attached link**. Neither `client` nor `server` knows that `r1`–`r2` in the middle
has a 1,400-byte MTU. So both advertise `mss 1460`, and both try to send 1,500-byte IP packets.

<details class="deeper"><summary>Going deeper: how much each kind of tunnel costs</summary>

Every encapsulation adds headers inside the physical 1,500 bytes, so the inner MTU is 1,500 minus
the overhead. Common values over an IPv4 underlay:

| Encapsulation | Added headers | Inner MTU | TCP MSS (IPv4 inside) |
|---|---|---|---|
| PPPoE (Digital Subscriber Line (DSL) broadband) | 8 B (PPPoE 6 + Point-to-Point Protocol 2) | 1,492 | 1,452 |
| GRE | 24 B (outer IP 20 + GRE 4) | 1,476 | 1,436 |
| VXLAN | 50 B (outer IP 20 + User Datagram Protocol (UDP) 8 + VXLAN 8 + inner Ethernet 14) | 1,450 | 1,410 |
| WireGuard | 60 B (outer IP 20 + UDP 8 + WireGuard 32) | 1,440 (wg-quick sets 1,420 on a 1,500-byte route: the route's MTU minus 80, the overhead over an IPv6 underlay) | 1,400 |
| IPsec Encapsulating Security Payload (ESP), tunnel mode | varies with cipher, padding and Network Address Translation (NAT) traversal | depends on the tunnel's settings | inner MTU − 40 |

This lab's 1,400-byte WAN stands in for an IPsec-style tunnel. RFC 7348 §4.3 recommends that the underlay's MTU accommodate the larger VXLAN frame so that
nothing is fragmented; one way is a larger underlay MTU, such as 9,000-byte "jumbo" frames.

</details>

```show
title: Each side advertises its own link, not the path
text: Simulated. Step through the handshake and the first full-size segment.
tables:
  "what each side believes":
    columns: [side, own link MTU, MSS it advertises]
    rows: []
simulate:
  - caption: client's link is 1,500 bytes, so its SYN offers mss 1460 (1,500 − 20 IP − 20 TCP).
    send:
      - {path: [client, r1, r2, server], label: "SYN mss 1460", color: "#1c7ed6"}
    tables: {"what each side believes": {set: [[client, "1500", "1460"]]}}
  - caption: server's link is also 1,500, so its SYN-ACK offers mss 1460 too. Neither has any idea the r1–r2 link carries only 1,400.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK mss 1460", color: "#1c7ed6"}
    tables: {"what each side believes": {set: [[server, "1500", "1460"]]}}
    ports: {r1:eth2: {text: MTU 1400, tone: warn}, r2:eth1: {text: MTU 1400, tone: warn}}
  - caption: server sends its first full segment, 1,448 bytes of data plus 12 of timestamps, 20 of TCP and 20 of IP, a 1,500-byte packet. It fits server's LAN, and stops at r2.
    send:
      - {path: [server, r2], label: "1500 B, DF", color: "#e8590c", drop: too big for r2–r1}
```

### Path MTU Discovery (PMTUD)

A router could cut a too-big packet into fragments. That is slow and fragile, and IPv6 bans it in
routers outright. So Linux TCP avoids it. It sets the **Don't Fragment (DF)** flag in the IPv4
header of every segment, and relies on PMTUD (RFC 1191) to learn the path's real size:

1. The sender sends a full 1,500-byte packet with `DF = 1`.
2. `r2` sees that the packet is bigger than its outgoing link's MTU (1,400 bytes), and `DF = 1`
   says it may not split it. So `r2` drops the packet.
3. `r2` sends an **Internet Control Message Protocol (ICMP)** message back to the sender: **Type 3,
   Code 4** ("Destination Unreachable — Fragmentation Needed and DF Set"). Its header carries the
   outgoing link's **Next-Hop MTU (`1400`)**.
4. The sender checks the message against its open TCP connection. It caches `mtu 1400` for that
   destination (on Linux for `net.ipv4.route.mtu_expires = 600` seconds). It shrinks the
   connection's effective MSS to `1,400 − 40 − 12 = 1,348 bytes`, and at once resends the data in
   smaller segments.

**What hosts did before.** The usual rule was a guess: for any destination beyond the local network,
send packets of at most 576 bytes. That wasted capacity on the many paths that could carry more, and
it still didn't prevent fragmentation on those that carried less ([RFC 1191
§1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

The gain is that packets can be as large as the path really allows, with no change to the header.
The cost is a new dependency: the sender now relies on a router somewhere in the middle being able
to report back. The MSS clamping lab cuts that report off.

<details class="deeper"><summary>Going deeper: why fragmentation is avoided, and IPv6's version of PMTUD</summary>

**Fragmentation is fragile** (RFC 8900). Say a router split the 1,500-byte packet into two
fragments. Three things can go wrong:

- Losing either fragment loses the whole packet.
- Firewalls and Network Address Translation (NAT) devices can't see the TCP ports in the second
  fragment.
- The 16-bit IPv4 Identification field ties fragments together, and it wraps after 65,536 packets.
  At gigabit rates that takes under a second, so fragments of different packets can be glued
  together wrongly (RFC 4963).

Hence TCP sets DF on everything and sizes segments to fit.

**IPv6 never fragments in routers.** An IPv6 router that can't forward a packet always drops it and
returns ICMPv6 **Packet Too Big** (Type 2), carrying the MTU in a 32-bit field (RFC 8201, RFC 4443
§3.2). Every IPv6 link must carry at least 1,280 bytes, so a host can always fall back to that. For
IPv6, blocking Packet Too Big doesn't just slow PMTUD; it removes the only mechanism there is.

</details>

<details class="deeper"><summary>Going deeper: how Linux stores and checks the path MTU</summary>

- **Where it lives.** The learned MTU is a *route exception* attached to the route's next hop, keyed
  by destination address. `ip route get <addr>` shows it as `cache … mtu 1400`, and `ip route flush
  cache` clears every exception.
- **Is the ICMP believable?** The ICMP error quotes the dropped packet's IP header and the first
  bytes of its TCP header, which include the ports and the sequence number. Linux finds the socket by
  the quoted 4-tuple and, following RFC 5927, ignores the message if the quoted sequence number isn't
  within the data it has in flight (between `SND.UNA` and `SND.NXT`). A blind attacker would have to
  guess that too.
- **Too small to trust.** A claimed MTU below `net.ipv4.route.min_pmtu` (552) is raised to 552, and
  Linux stops setting DF on that route so the small-MTU link can fragment. That defeats attacks that
  try to force tiny segments.
- **Growing again.** After `mtu_expires` (600 s) the exception disappears and the next connection
  tries the full 1,500 bytes again, in case the path has changed. RFC 1191 suggests the same
  ten-minute retry.

</details>

```figure
type: header
title: ICMP Destination Unreachable — Fragmentation Needed
note: "Layout from RFC 1191 §4."
fields:
  - {name: Type, bits: 8, value: 3, about: "Destination Unreachable"}
  - {name: Code, bits: 8, value: 4, about: "Fragmentation Needed and DF Set"}
  - {name: Checksum, bits: 16, about: "Covers the ICMP message"}
  - {name: Unused, bits: 16, value: 0, about: "Zero padding (RFC 1191 §4)"}
  - {name: Next-Hop MTU, bits: 16, value: 1400, highlight: true, about: "Egress MTU of the narrow link (r1–r2)"}
  - {name: Original IP Header + 8+ B TCP, bytes: var, about: "Enough of the dropped packet to match the open TCP socket"}
```

For the broader overview of TCP headers and options, see `tcp-primer`.

## Learning the path MTU

Think of a lorry loaded to fit the motorway, heading for a low bridge nobody mentioned. PMTUD is the
sign at the bridge that tells the depot the exact clearance so the next lorry is loaded to fit.

```mermaid
sequenceDiagram
  participant S as server
  participant R as r2
  participant C as client
  S->>R: 1,500-byte packet, DF set
  Note over R: next link is 1,400
  R-->>S: ICMP frag needed, mtu 1400
  Note over S: remember: 1,400 to client
  S->>R: 1,400-byte packets
  R->>C: delivered
```

Look at what `server` knows about the path to `client` now:

```bash on:server
ip route get 192.168.1.10
```

```text
192.168.1.10 via 192.168.2.1 dev eth1 src 192.168.2.10 uid 0
    cache
```

Notice the `cache` line has no `mtu` entry yet: `server` assumes its local 1,500-byte MTU.

**Predict:** `client` downloads `report.bin`. Who sends the "fragmentation needed" message, to whom,
and how much longer than normal will the download take?

```show
title: Learning the path MTU
text: "Simulated. Live: download report.bin while the card runs (clear server's cache first with ip route flush cache)."
live:
  link: r2:eth2
  filter: icmp
  match: Fragmentation|frag
simulate:
  - caption: server sends a full 1,500-byte packet towards client, with Don't Fragment set.
    send:
      - {path: [server, r2], label: "1500 B, DF", color: "#e8590c"}
  - caption: r2's next link carries only 1,400 bytes. It may not fragment, so it drops the packet and tells server why.
    send:
      - {path: [server, r2], label: "1500 B, DF", color: "#e8590c", drop: "next link is 1400"}
      - {path: [r2, server], label: "ICMP frag needed, mtu 1400", color: "#c92a2a", at: 0.8}
  - caption: server remembers 1,400 for client's address and resends the data in smaller segments, which fit.
    send:
      - {path: [server, r2, r1, client], label: "1400 B", color: "#2b8a3e"}
    ports: {server:eth1: {text: "pmtu 1400", tone: ok}}
```

**Task 1.** Capture on `server` while `client` downloads the file, then look at the route again:

```bash on:server
tcpdump -l -n -i eth1 -c 12 'icmp or tcp[tcpflags] & tcp-syn != 0 or (tcp src port 80 and greater 1300)'
```

```bash on:client
curl -s -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/report.bin
```

```bash on:server
ip route get 192.168.1.10
```

```vendors
ios-xe:
  cmd: |
    ! path MTU discovery for sessions the router starts (off by default on IOS)
    ip tcp path-mtu-discovery
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-i2.html
```

### What happened

```text
IP 192.168.1.10.57858 > 192.168.2.10.80: Flags [S], ... options [mss 1460,...]
IP 192.168.2.10.80 > 192.168.1.10.57858: Flags [S.], ... options [mss 1460,...]
IP 192.168.2.10.80 > 192.168.1.10.57858: Flags [.], seq 206:1654, ... length 1448
IP 192.168.2.1 > 192.168.2.10: ICMP 192.168.1.10 unreachable - need to frag (mtu 1400), length 556
...
192.168.1.10 via 192.168.2.1 dev eth1 src 192.168.2.10 uid 0
    cache expires 596sec mtu 1400
```

Reading every line:

- Both `SYN`s advertised `mss 1460`, so `server` sent its first full segment at `length 1448`
  (`1,448 + 12 TS + 20 TCP + 20 IP = 1,500 bytes`).
- `r2` (using `192.168.2.1`, its address facing `server`) dropped that packet and returned
  `ICMP ... unreachable - need to frag (mtu 1400)`.
- `ip route get 192.168.1.10` now prints `cache expires 596sec mtu 1400`. Linux cached the
  1,400-byte path MTU for 600 seconds (10 minutes). It re-sliced the unacknowledged bytes into
  1,348-byte segments and finished the 300 KB download in 0.17 s.
- PMTUD costs barely one extra round trip, as long as the ICMP message reaches the sender.

```show
title: Task 1, one extra round trip
text: Simulated, from the capture above. Step through the download as server learns the path MTU.
tables:
  "server: route cache for 192.168.1.10":
    columns: [field, value]
    rows:
      - [mtu, "- (assumes 1500)"]
      - [segment size, "1448"]
simulate:
  - caption: server's first full 1,500-byte segment, Don't Fragment set, reaches r2, which drops it.
    send:
      - {path: [server, r2], label: "1500 B, DF", color: "#e8590c", drop: need to frag}
  - caption: r2 answers from 192.168.2.1, its address facing server, with ICMP need to frag (mtu 1400). The message quotes the dropped packet's headers so server can match it to the connection.
    send:
      - {path: [r2, server], label: "ICMP need frag mtu 1400", color: "#c92a2a"}
  - caption: server caches mtu 1400 for client's address for 10 minutes and re-slices the unacknowledged bytes into 1,348-byte segments.
    tables: {"server: route cache for 192.168.1.10": {set: [[mtu, "1400 (expires 600 s)"], [segment size, "1348"]]}}
    ports: {server:eth1: {text: pmtu 1400, tone: ok}}
  - caption: The smaller segments fit every link, and the 300 KB file arrives in 0.17 s, about one round trip slower than it would otherwise.
    send:
      - {path: [server, r2, r1, client], label: "1400 B segments", color: "#2b8a3e"}
```

```show
title: Task 1, read on server
text: Step through server's capture and its route cache after the download.
simplifies: Four of the capture's twelve lines, with the timestamps and most options cut.
scene: {type: terminal, host: server, prompt: "#", from: "tcp-segments-latency-pmtud Task 1, tcpdump and ip route on server (README output)"}
simulate:
  - caption: Both SYNs advertise mss 1460, each from its own 1,500-byte link. Neither knows about the 1,400-byte link between r1 and r2.
    run:
      cmd: "tcpdump -l -n -i eth1 -c 12 'icmp or tcp[tcpflags] & tcp-syn != 0 or (tcp src port 80 ...)'"
      out: |
        IP 192.168.1.10.57858 > 192.168.2.10.80: Flags [S], ... options [mss 1460,...]
        IP 192.168.2.10.80 > 192.168.1.10.57858: Flags [S.], ... options [mss 1460,...]
      hl: {"mss 1460": info}
  - caption: server's first full segment carries 1,448 bytes of data, a 1,500-byte packet.
    run:
      out: "IP 192.168.2.10.80 > 192.168.1.10.57858: Flags [.], seq 206:1654, ... length 1448"
      hl: {"length 1448": warn}
  - caption: r2 can't forward it with Don't Fragment set, so it drops it and answers from 192.168.2.1 with the next link's MTU.
    run:
      out: |
        IP 192.168.2.1 > 192.168.2.10: ICMP 192.168.1.10 unreachable - need to frag (mtu 1400), length 556
        ...
      hl: {"need to frag (mtu 1400)": bad}
  - caption: server keeps that MTU for client's address in its route cache for 10 minutes, and cuts the rest of the download to fit.
    run:
      cmd: ip route get 192.168.1.10
      out: |
        192.168.1.10 via 192.168.2.1 dev eth1 src 192.168.2.10 uid 0
            cache expires 596sec mtu 1400
      hl: {"mtu 1400": ok, "expires 596sec": info}
```

```quiz
question: "Both SYNs said `mss 1460`, yet the r1–r2 link carries only 1,400 bytes. Why didn't the handshake catch that?"
choices:
  - text: "Each host derives its MSS from its own directly attached link, and both of those are 1,500 bytes"
    correct: true
    why: "The MSS option says what a host can receive on its own link; it knows nothing about links in the middle of the path."
  - text: "r1 and r2 removed the real MSS from the SYNs"
    why: "Routers forward SYNs unchanged unless MSS clamping is configured (the next lab)."
  - text: "The MSS is only checked after the first data packet"
    why: "The MSS is fixed in the SYNs; nothing re-checks it. Path MTU discovery is a separate mechanism."
```

```quiz
question: "Which device sends the ICMP 'fragmentation needed' message, and to whom?"
choices:
  - text: "r2, to server, because r2 had to drop server's 1,500-byte packet at the 1,400-byte link"
    correct: true
    why: "The router that can't forward a DF packet tells the packet's source the next-hop MTU."
  - text: "client, to server, to say the packet arrived too big"
    why: "The big packet never reached client; it was dropped at r2."
  - text: "r1, to client"
    why: "The big packets were server's, traveling towards client; client's own small ACKs fit fine."
```

```quiz
question: "After the download, `ip route get` on server shows `cache expires 596sec mtu 1400`. What happens on a new download within the next 10 minutes?"
choices:
  - text: "server sends 1,400-byte packets from the start, with no ICMP and no extra round trip"
    correct: true
    why: "The path MTU is cached per destination, so new connections to client use it until the entry expires."
  - text: "The same drop and ICMP happen again"
    why: "That only happens once the cache entry expires and server tries 1,500 bytes again."
  - text: "client now advertises mss 1360 in its SYN"
    why: "The cache is on server and covers only server's sending; client's SYN still advertises its own link."
```

## Summary

- The MTU is the largest IP packet a link carries. The MSS is the largest TCP payload in one
  segment, which is the MTU less the IP and TCP headers.
- Each host works out its MSS from its own link, so neither end knows about a narrower link in the
  middle of the path.
- Linux sets Don't Fragment on every TCP segment. A router that can't forward such a packet drops it
  and reports the next link's MTU in an ICMP message.
- The sender remembers that size for the destination and resends the data in smaller segments.
- You captured this on the server: a 1,500-byte packet was refused, r2 reported 1,400, and the route
  cache then held 1,400 for ten minutes.
- The discovery costs barely one extra round trip, as long as the ICMP message reaches the sender.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Maximum Transmission Unit (MTU) | The biggest IP packet that one link carries without fragmenting | MTU and MSS: the link's size and the segment's size |
| Maximum Segment Size (MSS) | The biggest TCP payload one segment carries, announced in the handshake | MTU and MSS: the link's size and the segment's size |
| Don't Fragment (DF) | The IPv4 flag that forbids routers to split a packet | Path MTU Discovery (PMTUD) |
| Path MTU Discovery (PMTUD) | Learning the path's real size from the packets that routers refuse | Path MTU Discovery (PMTUD) |
| Fragmentation needed | The ICMP message, Type 3 Code 4, that a router sends when a packet is too big and may not be split | Path MTU Discovery (PMTUD) |
| Next-hop MTU | The outgoing link's MTU, carried in that message | Path MTU Discovery (PMTUD) |
| Packet Too Big | IPv6's version of the message; IPv6 routers never fragment | Path MTU Discovery (PMTUD) |

## Verify

```console
labctl check tcp-segments-latency-pmtud
```

## Security lens

- "Fragmentation needed" changes how a host sends. A forged one with a tiny MTU can make a host send
  small, slow segments. For that reason Linux raises any claimed MTU below 552 bytes (`min_pmtu`)
  to 552.
- Notice it: `ip route get <host>` showing an MTU smaller than any link you own; a capture with
  "need to frag" from an address that isn't one of your routers.
- Stop it: don't block these messages (next lab), but do check they come from inside the path.
  RFC 5927 describes the checks TCP does on ICMP errors.

## Further consideration

1. IPv6 routers never fragment, and the message is ICMPv6 "Packet Too Big". What does that change
   about how important it is to let it through?
2. Why can't the routers just tell both ends the path MTU during the handshake?

## Reference

- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): path MTU discovery for IPv4; by J. Mogul and S. Deering, November 1990; §1 the 576-byte rule it replaced, and the credit to Geof Cooper
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): the MSS option, and why it can't know the path
- [RFC 1122 §4.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#page-85): the MSS is the MTU less the headers
- [RFC 5927](https://www.rfc-editor.org/rfc/rfc5927.html): ICMP attacks against TCP
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `ip_no_pmtu_disc`, `route/min_pmtu` (552) and `route/mtu_expires` (600 s)
- [RFC 8900](https://www.rfc-editor.org/rfc/rfc8900.html): IP fragmentation considered fragile
- [RFC 4963](https://www.rfc-editor.org/rfc/rfc4963.html): IPv4 reassembly errors at high data rates
- [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201.html) and [RFC 4443 §3.2](https://www.rfc-editor.org/rfc/rfc4443.html#section-3.2): path MTU discovery for IPv6 and Packet Too Big
- [RFC 2516 §7](https://www.rfc-editor.org/rfc/rfc2516.html#section-7): PPPoE's maximum receive unit of 1,492
- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html): GRE's 4-byte basic header
- [RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3): sizing the underlay MTU so VXLAN frames aren't fragmented; [§5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the frame format behind the 50 bytes (outer IP 20 + UDP 8 + VXLAN 8 + inner Ethernet 14)
- [WireGuard protocol](https://www.wireguard.com/protocol/): 16-byte data header plus 16-byte authentication tag
- [wireguard-tools wg-quick/linux.bash](https://git.zx2c4.com/wireguard-tools/tree/src/wg-quick/linux.bash): set_mtu_up() sets the endpoint route's MTU (1,500 if unknown) minus 80, so 1,420 by default; [wg-quick(8)](https://man7.org/linux/man-pages/man8/wg-quick.8.html): the MTU is determined automatically unless set
- [RFC 8200 §5](https://www.rfc-editor.org/rfc/rfc8200.html#section-5): IPv6's 1,280-byte minimum link MTU
- [RFC 5927 §4.1](https://www.rfc-editor.org/rfc/rfc5927.html#section-4.1): checking the sequence number quoted in an ICMP error
- [RFC 1191 §6.3](https://www.rfc-editor.org/rfc/rfc1191.html#section-6.3): retrying a larger PMTU after about 10 minutes
- [Linux `tcp_ipv4.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_ipv4.c?h=v6.8): `tcp_v4_err()` drops ICMP errors whose quoted sequence number is outside `SND.UNA`–`SND.NXT`
- [Linux `route.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/route.c?h=v6.8): `__ip_rt_update_pmtu()` stores the exception, raises MTUs below `min_pmtu` and locks the MTU so DF is no longer set
