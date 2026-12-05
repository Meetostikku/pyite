# MSS and path MTU discovery

## Scenario

The office reaches the data centre through a tunnel, and a tunnel adds its own headers, so the
Wide Area Network (WAN) link `r1`–`r2` carries only 1,400-byte packets. Both Local Area Networks
(LANs) carry 1,500. Nobody configured anything about this on `client` or `server`. In this series
you'll see how the Transmission Control Protocol (TCP) copes with the narrow link, what breaks when
it can't, and a few other things that decide how big and how fast a segment is.

| Node | Role | Address |
|---|---|---|
| `client` | office PC | `192.168.1.10/24`, gateway `192.168.1.1`, MTU 1500 |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24` (MTU 1500), eth2 `10.0.1.0/31` (MTU 1400, 10 ms) |
| `r2` | data centre router (FRR) | eth1 `10.0.1.1/31` (MTU 1400, 10 ms), eth2 `192.168.2.1/24` (MTU 1500) |
| `server` | web server (`/report.bin`, 300 kilobytes (KB)) and `rpcd` on TCP 7100 | `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### Maximum Transmission Unit (MTU) versus Maximum Segment Size (MSS)

Two numbers govern how large a TCP packet can be:

- **Maximum Transmission Unit (MTU):** the largest Internet Protocol (IP) packet (header plus
  payload) a single link will carry without fragmenting. Standard Ethernet is **1,500 bytes**; a
  tunnel (Generic Routing Encapsulation (GRE), IPsec, Virtual Extensible LAN (VXLAN), or
  Point-to-Point Protocol over Ethernet (PPPoE)) shrinks the inner MTU to leave room for outer
  encapsulation headers — here **1,400 bytes**.
- **Maximum Segment Size (MSS):** the largest TCP payload inside one segment: MTU minus the base
  IP and TCP headers (Request for Comments (RFC) 1122 §4.2.2.6, RFC 9293 §3.7.1). On a 1,500-byte
  IPv4 Ethernet link, `MSS = 1,500 − 20 (IP) − 20 (TCP) = 1,460 bytes` (and 1,440 bytes over IPv6's
  40-byte header). When 12-byte TCP timestamps are active, each data segment carries at most
  `1,460 − 12 = 1,448 bytes` of application data.

During the three-way handshake, each host advertises an MSS derived **only from its own directly
attached interface**. Neither `client` nor `server` knows that `r1`–`r2` in the middle has a
1,400-byte MTU, so both advertise `mss 1460` and try to send 1,500-byte IP packets.

### Path MTU Discovery (PMTUD, RFC 1191)

IP fragmentation on routers is slow, fragile, and banned outright in IPv6. Instead, Linux TCP sets
the **Don't Fragment (DF)** flag in the IPv4 header of every segment and relies on **Path MTU
Discovery (PMTUD)** (RFC 1191):

1. The sender transmits a full 1,500-byte packet with `DF = 1`.
2. When `r2` sees that the packet is larger than its egress link's MTU (1,400 bytes) and `DF = 1`,
   `r2` drops the packet and sends an **Internet Control Message Protocol (ICMP)** **Type 3, Code 4**
   ("Destination Unreachable — Fragmentation Needed and DF Set") message back to the sender, carrying
   the egress link's **Next-Hop MTU (`1400`)** in its header.
3. The sender validates the ICMP message against its open TCP connection, caches `mtu 1400` in its
   routing cache for that destination (for `net.ipv4.route.mtu_expires = 600` seconds on Linux),
   shrinks the connection's effective MSS to `1,400 − 40 − 12 = 1,348 bytes`, and immediately
   retransmits the data in smaller segments.

```figure
type: header
title: ICMP Destination Unreachable — Fragmentation Needed (RFC 1191 §4)
fields:
  - {name: Type, bits: 8, value: 3, about: "Destination Unreachable"}
  - {name: Code, bits: 8, value: 4, about: "Fragmentation Needed and DF Set"}
  - {name: Checksum, bits: 16, about: "Covers the ICMP message"}
  - {name: Unused, bits: 16, value: 0, about: "Zero padding (RFC 1191 §4)"}
  - {name: Next-Hop MTU, bits: 16, value: 1400, highlight: true, about: "Egress MTU of the narrow link (r1–r2)"}
  - {name: Original IP Header + 8+ B TCP, bytes: var, about: "Enough of the dropped packet to match the open TCP socket"}
```

For the broader overview of TCP headers and options, see `tcp-primer`.

## Before you start

- `tcp-connections-handshake`: the MSS option in the synchronise segment (SYN).

## Two sizes: MTU and MSS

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
- `ip route get 192.168.1.10` now prints `cache expires 596sec mtu 1400` — Linux cached the 1,400 B
  path MTU for 600 seconds (10 minutes), re-sliced the unacknowledged bytes into 1,348-byte segments,
  and finished the 300 KB download in 0.17 s. PMTUD costs barely one extra round trip — as long as
  the ICMP message reaches the sender.

## Verify

```console
labctl check tcp-segments-latency-pmtud
```

## Security lens

- "Fragmentation needed" changes how a host sends. A forged one with a tiny MTU can make a host send
  small, slow segments; Linux ignores MTUs below 552 bytes (`min_pmtu`) for that reason.
- Notice it: `ip route get <host>` showing an MTU smaller than any link you own; a capture with
  "need to frag" from an address that isn't one of your routers.
- Stop it: don't block these messages (next lab), but do check they come from inside the path.
  RFC 5927 describes the checks TCP does on ICMP errors.

## Further consideration

1. IPv6 routers never fragment, and the message is ICMPv6 "Packet Too Big". What does that change
   about how important it is to let it through?
2. Why can't the routers just tell both ends the path MTU during the handshake?

## Reference

- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191): path MTU discovery for IPv4
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293#section-3.7.1): the MSS option, and why it can't know the path
- [RFC 1122 §4.2.2.6](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.2.6): the MSS is the MTU less the headers
- [RFC 5927](https://www.rfc-editor.org/rfc/rfc5927): ICMP attacks against TCP
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `ip_no_pmtu_disc`, `min_pmtu`, `mtu_expires`
