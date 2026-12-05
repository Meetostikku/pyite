# A PMTUD black hole and MSS clamping

## Scenario

A security review at the data centre says "block Internet Control Message Protocol (ICMP), it's used
for scanning". The next morning, the office can open the web server's home page but every download
of `report.bin` hangs. Nothing else changed. In this lab you make that mistake on purpose, see why
only big transfers break, and fix it so that it no longer matters.

## Concepts for this lab

In `tcp-segments-latency-pmtud` you saw Path MTU Discovery (PMTUD) — learning the smallest Maximum
Transmission Unit (MTU) along a path — rely on ICMP Type 3 Code 4 ("fragmentation needed") to shrink
a Transmission Control Protocol (TCP) sender's segment size to fit a 1,400-byte tunnel (see
`tcp-primer` for the overview). Blocking that single ICMP message breaks TCP in a distinctive,
confusing way.

### The PMTUD black hole (Request for Comments (RFC) 2923 §2.1)

When a firewall drops ICMP Type 3 Code 4 (or ICMPv6 Packet Too Big) on its way back to the sender,
the sender never learns that a link ahead is narrower than 1,500 bytes:

- **Small packets succeed:** the 3-way handshake (`SYN`/`SYN-ACK`/`ACK` are ~60 bytes), Secure Shell
  (SSH) logins, and tiny Hypertext Transfer Protocol (HTTP) responses (18 bytes) are well under
  1,400 bytes, so they cross the tunnel effortlessly.
- **Full-size packets vanish:** the moment the sender transmits a 1,500-byte Internet Protocol (IP)
  packet with Don't Fragment (`DF`) set, `r2` drops it and generates an ICMP error that the firewall
  silently discards. The sender's retransmission timeout (RTO) expires and it resends the **exact
  same 1,500-byte packet**, which is dropped again, until the application gives up with 0 bytes
  delivered.

### MSS clamping and Packetization Layer Path MTU Discovery (PLPMTUD)

The cleanest fix is always to allow ICMP Type 3 Code 4 (and ICMPv6 Type 2, per RFC 4890 §4.3.1).
Because you often don't control every firewall on the Internet, networks deploy two defences:

1. **Maximum Segment Size (MSS) clamping:** a router at the tunnel edge inspects every forwarded
   TCP synchronise (`SYN`) packet and rewrites its MSS option down to `tunnel_MTU − 40` (here
   `1,400 − 40 = 1,360` bytes) if the advertised MSS is larger. Because the MSS a host *receives*
   caps what it *sends*, clamping `client`'s `SYN` to 1,360 forces `server` never to send packets
   larger than 1,400 bytes — bypassing PMTUD entirely. (On a Linux router this is done with
   `nftables`/`iptables` `TCPMSS` rules; FRR itself is a routing daemon, so in this lab `client`
   sets `advmss 1360` on its route, which produces the exact same `SYN`.)
2. **Packetization Layer Path MTU Discovery (PLPMTUD, RFC 4821):** enabled on Linux via
   `net.ipv4.tcp_mtu_probing`, which detects black holes from repeated timeouts and probes smaller
   segment sizes without needing ICMP at all.

```mermaid
sequenceDiagram
  participant C as client
  participant R as r2 (MTU 1400)
  participant S as server
  Note over C,S: PMTUD black hole (ICMP Type 3 Code 4 blocked)
  S->>R: 1,500 B data (DF=1)
  R--xS: ICMP frag needed (dropped)
  Note over S: RTO expires, retries same 1,500 B
  S->>R: 1,500 B retry (dropped again)
  Note over C,S: With MSS clamping (mss=1360)
  C->>S: SYN (mss=1360)
  S->>R: 1,400 B data
  R->>C: delivered (no ICMP needed)
```

## Before you start

- `tcp-segments-latency-pmtud`: the MSS, and how "fragmentation needed" tells a sender the path Maximum Transmission Unit (MTU).

## A black hole

Think of the lorry again: the bridge's height sign has been taken down, so every lorry turns back at
the bridge, and the depot never hears why.

**Predict:** you'll drop "fragmentation needed" on its way to `server`. The home page is 18 bytes;
`report.bin` is 300,000. Which download works?

**Task 1.** On `r2`, drop ICMP type 3 code 4 heading to `server`, and clear what `server` learned in
the last lab:

```bash on:r2
tc qdisc replace dev eth2 clsact
tc filter replace dev eth2 egress pref 10 protocol ip flower ip_proto icmp type 3 code 4 action drop
```

```bash on:server
ip route flush cache
```

Then try both downloads, and count what the filter dropped:

```bash on:client
curl -s -m 8 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/
curl -s -m 8 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/report.bin
```

```bash on:r2
tc -s filter show dev eth2 egress | grep -E 'action|Sent'
```

### What happened

```text
200 18 0.043578
200 0 8.008001
	action order 1: gact action drop
	Sent 10030 bytes 17 pkt (dropped 17, overlimits 0 requeues 0)
```

Reading those lines together:

- `200 18 0.043578`: the tiny home page returned HTTP 200 and all 18 bytes in 44 ms.
- `200 0 8.008001`: for `report.bin`, the small HTTP response header crossed (`200`), then the
  first full 1,500-byte data segment hit `r2`'s 1,400-byte link and vanished; `curl` timed out after
  8 seconds with **0 bytes** of file body.
- `dropped 17`: `r2` generated 17 ICMP "fragmentation needed" errors (one for each initial segment
  and retransmission), and the egress `tc` filter dropped every single one before it reached
  `server`.

## The fix: announce a smaller MSS

```mermaid
flowchart TD
  A["client SYN: mss 1460"] --> B{"router clamps<br/>MSS?"}
  B -->|no| C["server sends 1,500-byte packets"]
  C --> D["dropped at the tunnel,<br/>ICMP blocked: hang"]
  B -->|yes| E["SYN now says mss 1360"]
  E --> F["server sends 1,400-byte packets:<br/>they fit"]
```

```show
title: MSS clamping on a router
text: Simulated. How a router that clamps would do it. FRR can't, so in this lab client announces the smaller MSS itself.
simulate:
  - caption: client's SYN offers an MSS of 1,460, from its own 1,500-byte link.
    send:
      - {path: [client, r1], label: "SYN mss 1460", color: "#1c7ed6"}
  - caption: r1 knows its tunnel carries 1,400. It rewrites the MSS option in the SYN to 1,360 and forwards it.
    send:
      - {path: [r1, r2, server], label: "SYN mss 1360", color: "#2b8a3e"}
    ports: {r1:eth2: {text: "clamp 1360", tone: info}}
  - caption: server now never sends client a segment bigger than 1,360 bytes of data, so its packets fit the tunnel with no ICMP needed.
    send:
      - {path: [server, r2, r1, client], label: "1400 B packets", color: "#e8590c"}
```

**Task 2.** Make `client` announce an MSS of 1,360 on its default route, then capture the handshake
and download again:

```bash on:client
ip route replace default via 192.168.1.1 advmss 1360
tcpdump -l -n -i eth1 -c 2 'tcp port 80 and tcp[tcpflags] & tcp-syn != 0' &
sleep 0.5; curl -s -m 8 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/report.bin
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip tcp adjust-mss 1360
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-i2.html
junos:
  cmd: set interfaces ge-0/0/1 unit 0 family inet tcp-mss 1360
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/statement/tcp-mss-edit-interfaces-unit-family.html
eos:
  cmd: |
    interface Ethernet2
     tcp mss ceiling ipv4 1360
  doc: https://www.arista.com/en/um-eos/eos-section-28-9-tcp-mss-clamping
```

### What happened

```text
IP 192.168.1.10.49306 > 192.168.2.10.80: Flags [S], ... options [mss 1360,...]
IP 192.168.2.10.80 > 192.168.1.10.49306: Flags [S.], ... options [mss 1460,...]
200 300000 0.158268
```

`client`'s `SYN` now advertises `mss 1360` (`1,400 − 20 IP − 20 TCP`), so `server` caps every
outgoing segment at 1,360 bytes (1,348 bytes of payload plus 12 bytes of timestamps = 1,400-byte IP
packet). All 300,000 bytes arrived in 0.16 s with the ICMP drop filter still active — zero ICMP
messages were ever needed.

## Verify

```console
labctl check tcp-segments-latency-mss-clamping
```

## Security lens

- Blocking all ICMP looks safe and breaks things that need it. RFC 4890 (for ICMPv6) and most
  firewall guides list "fragmentation needed" or "packet too big" as messages to allow.
- Notice it: small requests work and big ones hang; a capture on the sender shows the same
  full-size segment retransmitted again and again.
- Stop it: allow ICMP type 3 code 4 through firewalls, and clamp the MSS on tunnel interfaces.
  Linux also has `tcp_mtu_probing`, which finds the path MTU with no ICMP at all (RFC 4821).

## Further consideration

1. MSS clamping only changes TCP. What happens to a big User Datagram Protocol (UDP) packet, such as
   a Domain Name System (DNS) reply, crossing the same black hole?
2. A router clamps the MSS in SYNs it forwards. Why does it need to see both directions of the
   connection to do that?

## Reference

- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923#section-2.1): the PMTUD black hole
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821): packetization layer path MTU discovery, without ICMP
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890#section-4.3.1): ICMPv6 messages that must not be dropped
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `advmss`
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): the filter on `r2`
