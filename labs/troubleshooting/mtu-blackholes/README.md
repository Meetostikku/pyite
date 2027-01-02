# MTU black holes

## Introduction

**What this lab is.** This lab applies hypothesis-driven troubleshooting to three independent Maximum Transmission Unit (MTU)
black holes. All three cross one narrow Wide Area Network (WAN) link.

**A quick recap.** The reading `tshoot-reading-mtu-and-pmtud` tells this topic's story: why every
link has a largest packet, how a sender learns what a whole path can carry, and what tunnels add. The
method you use here is the one from `tshoot-primer` and `tshoot-method`: state the symptom exactly,
compare it with something that still works, narrow it down by layer and by hop, and test one
hypothesis at a time. For this kind of fault the most useful comparison is often by size: the same
path, a small packet and a large one.

**Where this lab fits.** It is the troubleshooting module's second lab. It follows the reading
`tshoot-reading-mtu-and-pmtud` and the lab `tshoot-method`. The next pair is
`tshoot-reading-ecmp-and-asymmetry` and `tshoot-asymmetry-ecmp`, and the module ends with
`tshoot-capstone`.

## Before you start

Work through these first:

- `tshoot-reading-mtu-and-pmtud`: how a packet's size is counted, how a sender learns what a path can
  carry, and how much room a tunnel's headers take.
- `routing-ipv6-mtu`: how Internet Protocol version 6 (IPv6) handles a packet too big for a link.
- `tshoot-method`: the troubleshooting loop, and captures taken hop by hop.

## Scenario

A branch office (`client`) connects over a three-router backbone (`r1`–`r2`–`r3`) to two data
center services:

- a dual-stack web server (`web`), reached directly over Open Shortest Path First (OSPF) and static
  IPv6 routes;
- a legacy file server (`files`), reached through a Generic Routing Encapsulation (GRE) overlay
  tunnel (`gre1`) between `r1` and `r3`.

The routers run FRRouting (FRR).

The carrier WAN circuit between `r2` and `r3` has a **fixed 1400-byte MTU** that you cannot raise.
`files` also runs a locked-down legacy host firewall that drops Internet Control Message Protocol
(ICMP) errors, and you cannot change it. Three tickets are open:

1. **Ticket 1 (IPv4 web upload):** `client` can ping `web` (`192.168.2.10`) and open a Transmission
   Control Protocol (TCP) connection, but any bulk upload stalls with zero data transferred.
2. **Ticket 2 (IPv6 web upload):** `client` can ping `web` over IPv6 (`2001:db8:2::10`), yet IPv6
   bulk uploads stall in the same way.
3. **Ticket 3 (file server download over GRE):** `client` can ping `files` (`192.168.3.10`), but
   downloading bulk data from `files` over `gre1` stalls completely.

Keep the carrier WAN MTU on `r2`–`r3` at `1400` and do not alter `files`'s host firewall.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `client` | Branch host | — | eth1 `192.168.1.10/24`, `2001:db8:1::10/64` (MTU 1500) |
| `r1` | Branch edge (FRR) | `10.255.0.1/32` | eth1 `192.168.1.1/24`, `2001:db8:1::1/64`; eth2 `10.0.1.0/31`, `2001:db8:0:1::0/127`; gre1 `10.0.10.0/31` → r3 |
| `r2` | WAN core (FRR) | `10.255.0.2/32` | eth1 `10.0.1.1/31`, `2001:db8:0:1::1/127` (MTU 1500); eth2 `10.0.2.0/31`, `2001:db8:0:2::0/127` (**MTU 1400**) |
| `r3` | Data center edge (FRR) | `10.255.0.3/32` | eth1 `10.0.2.1/31`, `2001:db8:0:2::1/127` (**MTU 1400**); eth2 `192.168.2.1/24`, `2001:db8:2::1/64`; eth3 `192.168.3.1/24`; gre1 `10.0.10.1/31` → r1 |
| `web` | Dual-stack server | — | eth1 `192.168.2.10/24`, `2001:db8:2::10/64` (MTU 1500) |
| `files` | Legacy file server | — | eth1 `192.168.3.10/24` (MTU 1500; locked firewall) |

## Concepts for this lab

### Why MTU black holes look strange

Most connectivity faults break every packet. An MTU black hole breaks only **large** packets, so
everything small still works:

- an 84-byte Internet Protocol version 4 (IPv4) ping succeeds;
- the 60-byte TCP Synchronize (SYN) and Synchronize-Acknowledgment (SYN-ACK) handshake completes;
- a small Domain Name System (DNS) query gets its answer.

Then the sender sends a full-sized data segment (typically 1500 bytes on Ethernet), and the
connection freezes. Each retransmission sends the same oversized packet into the same narrow link,
and it is silently discarded again. For the full background, see `tshoot-reading-mtu-and-pmtud`.

### Path MTU Discovery in IPv4 and IPv6

A sender knows only the MTU of its own first link. It does not know the smallest MTU along a
multi-hop path. **Path MTU Discovery (PMTUD)** finds that bottleneck while traffic flows:

- **IPv4 (Request for Comments (RFC) 1191):** Linux TCP sets the **Don't Fragment (DF)** bit in the
  IPv4 header. Suppose a router must forward a packet larger than its outgoing link's MTU. It drops
  the packet and returns an **ICMP Type 3, Code 4 (Fragmentation Needed and DF Set)** message. That
  message carries the 16-bit **Next-Hop MTU** of the narrower link. The sender caches that smaller
  Path MTU for the destination and retransmits smaller segments.
- **IPv6 (RFC 8200 §4.5, RFC 8201):** IPv6 routers never fragment forwarded packets. A router whose
  outgoing link is smaller than the packet drops it. It returns an **ICMPv6 Type 2, Code 0 (Packet
  Too Big, PTB)** message carrying the 32-bit link MTU, which is at least 1280 bytes (RFC 8200 §5).

```mermaid
sequenceDiagram
  participant S as Sender (MTU 1500)
  participant R as Bottleneck router (egress 1460)
  participant D as Receiver
  S->>R: TCP data (1500 B, DF=1)
  R--xD: Dropped (1500 > 1460)
  R->>S: ICMP Frag Needed / ICMPv6 PTB (MTU 1460)
  S->>R: TCP data (1460 B, DF=1)
  R->>D: Forwarded cleanly
```

Why learn the size by losing a packet? Before RFC 1191 appeared in 1990, senders played safe with 576 bytes to any distant
network, which wasted capacity on many paths. RFC 1191 reused a flag and an error message that
already existed, so routers needed only one small change: to report the MTU
([RFC 1191 §1–§2](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

IPv6 kept the same idea. The
trade-off is the same in both versions: by our reading, no setup and no extra traffic when packets fit, but complete
dependence on an error message coming back. The reading lesson tells the longer story.

PMTUD only works if the error reaches the sender. If ICMP Type 3 Code 4 or ICMPv6 Type 2 is lost
anywhere on the way back, the sender never learns the smaller Path MTU. On Linux routers and hosts
the error can be lost in several places. (A hook is a point in the kernel's packet path where filter
rules are checked.)

- the router that should send it has a rate limit, so some errors are never sent (Linux limits
  other ICMP Destination Unreachable errors with `net.ipv4.icmp_ratelimit` and `icmp_ratemask`, but
  exempts Fragmentation Needed; other vendors' routers may not);
- the sender's own host firewall drops it on arrival, in an `nftables` `input` hook;
- the error is sent, but the router that sends it has no route back to the sender's address;
- the router that should send it filters its own outgoing messages, in an `output` hook;
- a transit router or firewall drops it while forwarding it, in a `forward` hook.

Linux caches a learned Path MTU per destination for 10 minutes (`net.ipv4.route.mtu_expires =
600`). So flush the route cache (`ip route flush cache` / `ip -6 route flush cache`) before every
test, or an older run can hide the current state.

### Overlay encapsulation and TCP Maximum Segment Size

An overlay tunnel wraps an inner Internet Protocol (IP) packet inside an outer header. That outer
header takes room, so less is left for the inner packet. Standard GRE over IPv4 (RFC 2784, without
the optional checksum or key fields) adds **24 bytes**: a 20-byte outer IPv4 header and a 4-byte
GRE header.

On a standard 1500-byte Ethernet underlay, that leaves `1500 − 24 = 1476` bytes for the inner IPv4
packet. Take away the 20-byte inner IPv4 header and the 20-byte TCP header, and `1476 − 40 = 1436`
bytes are left for TCP payload. If the underlay itself has a smaller MTU, start from that smaller
number instead.

```mermaid
block-beta
  columns 4
  A["Outer IPv4 (20 B)"] B["GRE (4 B)"] C["Inner IPv4 + TCP (40 B)"] D["TCP payload (MSS)"]
```

The sender can't know that its packet will be wrapped, so the network has to make room for the extra
bytes somehow. RFC 4459 compares four ways: fragment the wrapped packet, signal the senders to use
smaller packets, give the underlay a larger MTU, or fragment the packet before wrapping it. Each has
a price, such as router work, reliance on ICMP, control over every link, or bending the Don't
Fragment rule, and the RFC finds no single best answer ([RFC 4459 §3–§4](https://www.rfc-editor.org/rfc/rfc4459.html#section-3)).

During the TCP three-way handshake, each endpoint advertises its **Maximum Segment Size (MSS)**
option (RFC 6691). It bases the value on its own interface: `MTU − 40` for IPv4, `MTU − 60` for
IPv6. That value says nothing about the narrowest link further along.

That isn't an oversight. The option was meant to say how much the *receiver* can accept, and each side
announces its own limit without negotiating
([RFC 879 §3](https://www.rfc-editor.org/rfc/rfc879.html#section-3)).

An endpoint that blocks ICMP errors can't learn about that link through PMTUD. A router on the path
can step in before any data flows. It **clamps** the MSS option, rewriting it to a smaller value in
the `SYN` and `SYN-ACK` packets it forwards. Neither side then builds a segment too large for the
path.

### Diagnostic commands for MTU faults

Know what each command measures and what its output fields mean.

- **`ping -M do -s <payload> <dst>`** (IPv4) and **`ping -6 -M do -s <payload> <dst>`** (IPv6):
  sets `DF = 1` and sends a probe of an exact total IP size. For IPv4 that is `payload + 28` bytes
  (20 B IPv4 + 8 B ICMP). For IPv6 it is `payload + 48` bytes (40 B IPv6 + 8 B ICMPv6). A binary
  search over `-s` finds the exact Path MTU. If PMTUD works, `ping` prints `Frag needed and DF set
  (mtu = ...)`.
- **`ip link show`** and **`show interface <name>` (FRR):** display each interface's configured
  Layer 3 MTU (`mtu 1500`, `mtu 1400`, etc.) and tunnel encapsulation parameters.
- **`ip route get <dst>`** and **`ip -6 route get <dst>`:** show the resolved next hop, the outgoing
  interface and any kernel-cached Path MTU (`cache <expires ...sec mtu ...>`).
- **`tcpdump -lni <iface> "icmp or icmp6"`** and **`tcpdump -lni <iface> "tcp[tcpflags] & tcp-syn != 0"`**:
  show whether Fragmentation Needed or Packet Too Big messages are sent and forwarded. The second
  one also shows the `mss <value>` option inside TCP `SYN` and `SYN-ACK` segments.
- **`nft list ruleset`** (Linux shell on FRR routers): lists the active `nftables`
  tables, hooks (`input`, `forward`, `output`), rules and packet counters.

<details class="deeper"><summary>Going deeper: probing a path precisely</summary>

**Binary search with the lab's numbers.** The probe size is the IP packet, so for IPv4 the `-s`
value is the MTU minus 28. A path whose narrowest link is 1,400 bytes passes `-s 1372` and fails
`-s 1373`; on IPv6 the matching pair is `-s 1352` and `-s 1353` (MTU minus 48). Start at the
sender's own MTU, halve the gap after each answer, and you reach the exact value in about ten
probes.

**Two different errors.** `ping` reports "message too long" when the *sender's own* interface or
its cached path MTU is too small, before anything leaves the host. It prints a line starting
"From <router>" with "Frag needed and DF set" when a router on the path sends the ICMP error back.
Silence, with no error at all, means the probe or its error was lost somewhere.

**`tracepath`** (from the same iputils package) automates the search: it sends probes with rising Time to Live
(TTL), reads each ICMP error, and prints `pmtu <value>` when the path MTU changes, naming the hop.

</details>

```on:r2
show interface eth2
```

```vendors
ios-xe:
  cmd: show interfaces GigabitEthernet0/1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/interface/command/ir-cr-book/ir-s2.html
```

```on:r2
show ip route
```

```vendors
ios-xe:
  cmd: show ip route
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
```

```on:r2
show ipv6 route
```

```vendors
ios-xe:
  cmd: show ipv6 route
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipv6/command/ipv6-cr-book/ipv6-s1.html
```

## Part 1 — Ticket 1: IPv4 bulk upload to web stalls

### Why it happens and what to watch

When `client` opens an IPv4 TCP connection to `web` (`192.168.2.10`), the small `SYN` and
`SYN-ACK` segments cross the 1400-byte `r2`–`r3` link easily. Then `client` sends a 1500-byte data
segment with `DF = 1`, and `r2` cannot fit it onto `eth2` (MTU 1400). Healthy IPv4 PMTUD now needs
two things: `r2` must send ICMP Type 3 Code 4, and every device on the way back must deliver that
error to `client`.

```show
title: Healthy IPv4 PMTUD across a 1400-byte WAN link
text: "Simulated. r2 drops the 1500-byte segment and returns ICMP Frag Needed so client shrinks to 1400 bytes."
simulate:
  - {path: [client, r1, r2], label: "TCP 1500 B (DF=1)", color: "#e8590c"}
  - {path: [r2, r1, client], label: "ICMP Frag Needed (1400)", color: "#c92a2a", at: 1.4}
  - {path: [client, r1, r2, r3, web], label: "TCP 1400 B (DF=1)", color: "#2b8a3e", at: 2.8}
```

Reproduce Ticket 1 with **Ticket 1: IPv4 transfer client → web (3 s)** and **Ticket 1: DF ping probe
(1450 B) client → web** in **Tests**. Or run this on `client`:

```bash on:client
ip route flush cache
ping -M do -s 1450 -c3 -W1 192.168.2.10
```

**Predict:** A payload of `1450` bytes makes a `1478`-byte IPv4 packet (`1450 + 20 + 8`). Suppose
you capture ICMP hop by hop along the return path (`r2` → `r1` → `client`) during that probe. What
in those captures tells you whether `r2` never sent ICMP Fragmentation Needed, or a device after
it dropped the error?

Trace the ICMP error hop by hop with `tcpdump` while you send DF pings from `client`. On the router
where the error stops, inspect its interface state, its routes back to `client` and its data-plane
rules.

**Task 1.** Restore IPv4 Path MTU Discovery between `client` and `web` so a 5 Mbit/s `iperf3`
transfer completes over the 1400-byte `r2`–`r3` link.

Verify on `client` with `ip route flush cache && iperf3 -c 192.168.2.10 -t 3 -b 5M`. Run
`ip route get 192.168.2.10` straight afterwards to confirm the kernel cached `mtu 1400`.

### What happened

Tracing ICMP Type 3 Code 4 hop by hop, from the bottleneck router back to `client`, found the point
where the PMTUD feedback loop broke. Once the error reached `client`, its kernel cached `mtu 1400`
for `192.168.2.10` and sent smaller TCP segments on its own. The carrier's 1400-byte WAN MTU never
had to change. In your close-out, name the capture that showed where the error was last seen.

## Part 2 — Ticket 2: IPv6 bulk upload to web stalls

### Why IPv6 depends strictly on Packet Too Big

In IPv4, routers may still fragment packets when `DF = 0`. IPv6 (RFC 8200 §4.5) removed
fragmentation inside the network completely. Only the source host may fragment, and it only knows
to when it receives **ICMPv6 Type 2 (Packet Too Big)** from the router in front of the narrower link
(RFC 8201). So losing ICMPv6 Type 2 anywhere turns every smaller-MTU link into a silent black hole
for IPv6 bulk traffic.

```show
title: Healthy IPv6 PMTUD across a 1400-byte WAN link
text: "Simulated. r2 returns ICMPv6 Packet Too Big (MTU 1400) so client shrinks its IPv6 segments."
simulate:
  - {path: [client, r1, r2], label: "IPv6 TCP 1500 B", color: "#e8590c"}
  - {path: [r2, r1, client], label: "ICMPv6 PTB (1400)", color: "#c92a2a", at: 1.4}
  - {path: [client, r1, r2, r3, web], label: "IPv6 TCP 1400 B", color: "#2b8a3e", at: 2.8}
```

Reproduce Ticket 2 with **Ticket 2: IPv6 transfer client → web (3 s)** in **Tests**. Or send a
large IPv6 probe from `client`:

```bash on:client
ip -6 route flush cache
ping -6 -M do -s 1420 -c3 -W1 2001:db8:2::10
```

**Predict:** A payload of `1420` bytes makes a `1468`-byte IPv6 packet (`1420 + 40 + 8`). Suppose
you capture `icmp6` on `r2` `eth1` and `r1` `eth1` during that probe. How do you tell a router that
never sent Packet Too Big from a transit router that dropped it?

Capture `icmp6` along the return path while you send the IPv6 probe. Then inspect the router where
Packet Too Big is last seen, or never appears: its interfaces, its IPv6 routes back to `client`
and its data-plane rules.

**Task 2.** Restore IPv6 Path MTU Discovery between `client` and `web` so a 5 Mbit/s IPv6 `iperf3`
transfer completes over the 1400-byte WAN link.

Verify on `client` with `ip -6 route flush cache && iperf3 -6 -c 2001:db8:2::10 -t 3 -b 5M`, and
confirm `ip -6 route get 2001:db8:2::10` now shows `mtu 1400`.

### What happened

The first capture to take is the one that shows whether ICMPv6 Type 2 left the bottleneck router
at all. That one capture tells "never sent" apart from "lost on the way back". Once Packet Too Big
reached `client`, its IPv6 stack cached the 1400-byte Path MTU and bulk transfers completed. In
your close-out, say which of the two it was, and the evidence.

## Part 3 — Ticket 3: Downloads from files over GRE stall

### Why overlays complicate MTU when endpoints block ICMP

Traffic between `client` (`192.168.1.10`) and `files` (`192.168.3.10`) rides inside the `gre1`
overlay tunnel between `r1` and `r3`. That tunnel itself crosses the 1400-byte `r2`–`r3` WAN link.
Every packet entering `gre1` is wrapped in an outer IPv4 header and a GRE header before it crosses
`r2`. So the largest inner packet that fits in the 1400-byte underlay, without fragmenting the outer
packet, is smaller than 1400. `files` runs a locked-down firewall that drops ICMP errors. It cannot
rely on PMTUD to shrink its segments after the connection opens.

```show
title: Encapsulated download path from files to client over gre1
text: "Simulated. Data from files is wrapped in outer IPv4 + GRE headers across the 1400-byte WAN link."
simulate:
  - {path: [client, r1, r2, r3, files], label: "TCP SYN (in GRE)", color: "#1c7ed6"}
  - {path: [files, r3, r2, r1, client], label: "TCP SYN-ACK (in GRE)", color: "#2b8a3e", at: 1.5}
  - {path: [files, r3, r2, r1, client], label: "Encapsulated TCP data", color: "#e8590c", at: 3.0}
```

Reproduce Ticket 3 with **Ticket 3: Download from files → client over gre1 (3 s)** in **Tests**. Or
run this on `client`:

```bash on:client
ip route flush cache
ping -c2 -W1 192.168.3.10
timeout 8 iperf3 -c 192.168.3.10 -R -t 3 -b 5M
```

**Predict:** The WAN MTU on `r2`–`r3` is 1400 bytes, and GRE adds 24 bytes. What is the largest
inner IPv4 packet that fits inside `gre1` without going over 1400 bytes on the wire? What is the
matching IPv4 TCP MSS? And since `files` drops ICMP errors, how could you keep `files` from ever
building segments larger than that MSS?

Inspect the tunnel interfaces (`ip link show dev gre1`). Capture the TCP handshake
(`tcp[tcpflags] & tcp-syn != 0`) across the overlay, and compare the advertised MSS with the
budget you worked out above.

**Task 3.** Restore bulk TCP downloads from `files` (`192.168.3.10`) to `client` (`192.168.1.10`)
over `gre1` (`iperf3 -c 192.168.3.10 -R -t 3 -b 5M`) without modifying `files`'s firewall or
raising the `r2`–`r3` WAN MTU.

Verify on `client` with `ip route flush cache && iperf3 -c 192.168.3.10 -R -t 3 -b 5M`. Capture the
TCP handshake on `files` `eth1` and confirm that the `SYN` reaching `files` carries an MSS that fits
the overlay. That value caps the segments `files` sends. On that link, `files`' own `SYN-ACK` can
still show `mss 1460`, if the MSS is rewritten further along the path.

### What happened

Even with PMTUD working on the native paths, an endpoint whose firewall drops ICMP Fragmentation
Needed cannot learn a smaller overlay MTU after the handshake. So the limit has to be in place
before the first data segment is built. Your budget from the Predict is the number to compare
against. In your close-out, name the evidence that showed where sizes on the path disagreed with
that budget, and what you changed.

## Implementation notes

- **Linux PMTU cache:** Linux caches learned Path MTU values per destination in the route cache for
  600 seconds (`net.ipv4.route.mtu_expires`). Always run `ip route flush cache` / `ip -6 route flush
  cache` between MTU experiments. Otherwise an earlier probe's cached value can hide a current
  fault.
- **Return routing on `r3`:** only traffic from `files` (`192.168.3.0/24`) to the branch goes back
  through `gre1`. A Linux policy rule chooses that path (`ip rule show` on `r3`: lookup table
  `100`), and FRR's `show ip route` doesn't list it. `web`'s replies follow the native OSPF route through `r2`, so
  each ticket's traffic stays on its own path in both directions. `ip route get 192.168.1.10 from
  192.168.3.10 iif eth3` on `r3` shows the tunnel path.
- **Router-originated versus forwarded traffic in `nftables`:** Packets passing through a Linux
  router go through the `forward` hook. ICMP or ICMPv6 errors that the router itself sends go
  through the `output` hook. Packets addressed to the router go through `input`.
- **Data-plane packet manipulation on FRR:** FRR manages control-plane routing tables and leaves
  data-plane filtering and TCP option rewriting to the Linux kernel (`nftables`). On hardware
  routers such as Cisco IOS-XE, interface-level commands (such as `ip tcp adjust-mss`) program the
  same behavior into the forwarding plane.

## Summary

- An MTU black hole breaks only large packets. Pings and the TCP handshake succeed, and the first
  full-sized data segment vanishes.
- A sender knows only its own link's MTU. Path MTU Discovery teaches it the rest, by an error message
  from the router that couldn't forward a packet.
- IPv4 and IPv6 use different error messages for this, so test each version separately.
- The error has to be sent, and then has to cross every device on the way back. Captures taken hop
  by hop show how far it got.
- A Don't Fragment ping measures a path exactly: add 28 bytes to the payload for IPv4, or 48 bytes
  for IPv6.
- Headers added by a tunnel come out of the inner packet's room. Work out the budget from the
  narrowest link underneath, then compare it with the sizes you see.
- Linux remembers a learned Path MTU for 10 minutes. Flush the route cache before every test, or an
  older result can hide the current state.
- You restored three bulk transfers with the WAN link still at 1400 bytes, and proved each one by
  repeating the transfer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MTU black hole | a path that silently discards large packets while everything small still works | Why MTU black holes look strange |
| Path MTU Discovery (PMTUD) | finding the smallest MTU along a path while traffic flows | Path MTU Discovery in IPv4 and IPv6 |
| Don't Fragment (DF) | the IPv4 header bit that forbids routers to cut the packet up | Path MTU Discovery in IPv4 and IPv6 |
| Fragmentation Needed | the ICMP error, type 3 code 4, that tells an IPv4 sender the next link's MTU | Path MTU Discovery in IPv4 and IPv6 |
| Packet Too Big (PTB) | the ICMPv6 error, type 2, that tells an IPv6 sender the next link's MTU | Path MTU Discovery in IPv4 and IPv6 |
| Generic Routing Encapsulation (GRE) | a tunnel that wraps a packet in an outer IPv4 header and a 4-byte GRE header | Overlay encapsulation and TCP Maximum Segment Size |
| Maximum Segment Size (MSS) | the TCP option in which each side announces its own limit, worked out from its own interface | Overlay encapsulation and TCP Maximum Segment Size |
| Binary search | halving the gap between a probe size that works and one that fails | Diagnostic commands for MTU faults |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tshoot-mtu-blackholes
```

All three **Baseline** checks must stay green alongside Tasks 1–3.

## Further consideration

1. Everything in this lab was TCP. What happens to a User Datagram Protocol (UDP) or QUIC
   (historically Quick UDP Internet Connections, RFC 9000) application that sends 1450-byte
   datagrams through a tunnel with a smaller MTU? How does Packetization Layer Path MTU Discovery
   (PLPMTUD, RFC 4821 / RFC 8899) handle that?
2. Why does RFC 4890 §4.3.1 list ICMPv6 Type 2 (Packet Too Big) among the messages a firewall must
   not drop, even under strict security policies?
3. Suppose you add Internet Protocol Security (IPsec) Encapsulating Security Payload (ESP) tunnel
   mode or Virtual Extensible LAN (VXLAN) on top of a 1500-byte underlay. How do you calculate the
   new safe TCP MSS? Why is clamping slightly below the theoretical maximum common in production?
4. In an anycast or Equal-Cost Multi-Path (ECMP) load-balanced topology, why can ICMP Fragmentation
   Needed messages sent back to a Virtual IP (VIP) sometimes miss the server that owns the TCP
   connection?

## Reference

- [RFC 1191 §3–§4](https://www.rfc-editor.org/rfc/rfc1191.html#section-3): Path MTU Discovery (IPv4)
- [RFC 1191 §1–§2](https://www.rfc-editor.org/rfc/rfc1191.html#section-1): the 576-byte practice before Path MTU Discovery, and the one change it asked of routers
- [RFC 879 §3](https://www.rfc-editor.org/rfc/rfc879.html#section-3): the MSS option as the receiver's announcement
- [RFC 4459 §3–§4](https://www.rfc-editor.org/rfc/rfc4459.html#section-3): four ways to handle tunnel overhead, and their costs
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784.html#section-2): Generic Routing Encapsulation (GRE) header format
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1): Recommendations for Filtering ICMPv6 Messages in Firewalls (Packet Too Big)
- [RFC 6691 §2](https://www.rfc-editor.org/rfc/rfc6691.html#section-2): TCP Options and Maximum Segment Size (MSS)
- [RFC 8200 §4.5, §5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5): Internet Protocol, Version 6 (IPv6) fragmentation and minimum MTU
- [RFC 8201 §3](https://www.rfc-editor.org/rfc/rfc8201.html#section-3): Path MTU Discovery for IP version 6
- [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): Packetization Layer Path MTU Discovery for Datagram Transports
- [RFC 9000 §1](https://www.rfc-editor.org/rfc/rfc9000.html#section-1): QUIC: A UDP-Based Multiplexed and Secure Transport
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `mtu_expires`, and the ICMP error rate limit (`icmp_ratelimit`, `icmp_ratemask`)
- [Linux net/ipv4/icmp.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/icmp.c): the ICMP rate limit skips Fragmentation Needed
- [tracepath(8)](https://man7.org/linux/man-pages/man8/tracepath.8.html): path MTU discovery from the command line
- [nft(8)](https://manpages.debian.org/testing/nftables/nft.8.en.html): Linux packet filtering, hooks and TCP option clamping
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): DF probing with `-s` and `-M do`, and the errors it prints
