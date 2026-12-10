# MTU black holes

## Before you start

Read `tshoot-reading-mtu-and-pmtud`, and finish `routing-ipv6-mtu` and `tshoot-method` first. This
lab applies hypothesis-driven troubleshooting to three independent Maximum Transmission Unit (MTU)
black holes across a constrained Wide Area Network (WAN) link.

## Scenario

A branch office (`client`) connects over a three-router backbone (`r1`–`r2`–`r3`) to two data
center services: a dual-stack web server (`web`) reached directly over Open Shortest Path First
(OSPF) and static Internet Protocol version 6 (IPv6) routes, and a legacy file server (`files`)
reached through a Generic Routing Encapsulation (GRE) overlay tunnel (`gre1`) between `r1` and
`r3`.

The carrier WAN circuit between `r2` and `r3` has a **fixed 1400-byte MTU** that you cannot raise.
In addition, `files` runs a locked-down legacy host firewall that drops Internet Control Message
Protocol (ICMP) errors and cannot be changed. Three tickets are open:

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

Most connectivity faults break every packet. An MTU black hole breaks only **large** packets: an
84-byte Internet Protocol version 4 (IPv4) ping succeeds, a 60-byte TCP Synchronize (SYN) and
Synchronize-Acknowledgment (SYN-ACK) handshake completes, and a small Domain Name System (DNS)
query answers cleanly—yet the moment a sender transmits a full-sized data segment (typically 1500
bytes on Ethernet), the connection freezes. Every retransmission sends the same oversized packet
into the same narrow link and gets silently discarded again. For the full background, see
`tshoot-reading-mtu-and-pmtud`.

### Path MTU Discovery in IPv4 and IPv6

A sender knows only its own first-hop link MTU, never the smallest MTU along a multi-hop path.
**Path MTU Discovery (PMTUD)** discovers that bottleneck dynamically:

- **IPv4 (Request for Comments (RFC) 1191):** Linux TCP sets the **Don't Fragment (DF)** bit in the
  IPv4 header. When a router must forward a packet larger than its egress link's MTU, it drops the
  packet and returns an **ICMP Type 3, Code 4 (Fragmentation Needed and DF Set)** message carrying
  the 16-bit **Next-Hop MTU** of the narrower link. The sender caches that smaller Path MTU for the
  destination and retransmits smaller segments.
- **IPv6 (RFC 8200 §4.5, RFC 8201):** IPv6 routers never fragment forwarded packets. Any router
  facing an egress link smaller than the packet drops it and returns an **ICMPv6 Type 2, Code 0
  (Packet Too Big, PTB)** message carrying the 32-bit link MTU (at least 1280 bytes, RFC 8200 §5).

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

If *any* firewall drops ICMP Type 3 Code 4 or ICMPv6 Type 2 along the feedback path—whether in the
bottleneck router's own local `output` hook, a transit router's `forward` hook, or the sender's
`input` hook—the sender never learns the smaller Path MTU. Because Linux caches learned Path MTU
values per destination for 10 minutes (`net.ipv4.route.mtu_expires = 600`), always flush the route
cache (`ip route flush cache` / `ip -6 route flush cache`) before every test so an older run does
not mask the current state.

### Overlay encapsulation and TCP Maximum Segment Size

Overlay tunnels wrap an inner Internet Protocol (IP) packet inside an outer header, shrinking the
inner payload budget. Standard GRE over IPv4 (RFC 2784, without optional checksum or key fields)
adds **24 bytes** (20-byte outer IPv4 header + 4-byte GRE header). On a standard 1500-byte Ethernet
underlay, that leaves `1500 − 24 = 1476` bytes for the inner IPv4 packet and `1476 − 40 = 1436`
bytes for TCP payload (subtracting the 20-byte inner IPv4 header and 20-byte TCP header). If the
underlay itself has a smaller MTU, subtract the encapsulation overhead from that smaller underlay
MTU instead.

```mermaid
block-beta
  columns 4
  A["Outer IPv4 (20 B)"] B["GRE (4 B)"] C["Inner IPv4 + TCP (40 B)"] D["TCP payload (MSS)"]
```

During the TCP three-way handshake, each endpoint advertises its **Maximum Segment Size (MSS)**
option (RFC 6691) based on its own local interface (`MTU − 40` for IPv4, `MTU − 60` for IPv6). When
an endpoint blocks ICMP errors so PMTUD cannot reach it, a router along the path can prevent
oversized TCP segments proactively by **clamping** the TCP MSS option downward in `SYN` and
`SYN-ACK` packets so neither side ever builds a segment too large for the encapsulated path.

### Diagnostic commands for MTU faults

Know what each command measures and what its output fields mean:

- **`ping -M do -s <payload> <dst>`** (IPv4) and **`ping -6 -M do -s <payload> <dst>`** (IPv6):
  sets `DF = 1` and sends a probe of exact total IP size `payload + 28` bytes (IPv4: 20 B IPv4 + 8
  B ICMP) or `payload + 48` bytes (IPv6: 40 B IPv6 + 8 B ICMPv6). Binary-searching `-s` reveals the
  exact Path MTU; if PMTUD works, `ping` prints `Frag needed and DF set (mtu = ...)`.
- **`ip link show`** and **`show interface <name>` (FRR):** display each interface's configured
  Layer 3 MTU (`mtu 1500`, `mtu 1400`, etc.) and tunnel encapsulation parameters.
- **`ip route get <dst>`** and **`ip -6 route get <dst>`:** show the resolved next hop, outgoing
  interface, and any kernel-cached Path MTU (`cache <expires ...sec mtu ...>`).
- **`tcpdump -lni <iface> "icmp or icmp6"`** and **`tcpdump -lni <iface> "tcp[tcpflags] & tcp-syn != 0"`**:
  verify whether Fragmentation Needed / Packet Too Big messages are generated and forwarded, and
  read the `mss <value>` option inside TCP `SYN` and `SYN-ACK` segments.
- **`nft list ruleset`** (Linux shell on FRRouting (FRR) routers): inspects active
  `nftables` tables, hooks (`input`, `forward`, `output`), rules, and packet counters.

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

When `client` opens an IPv4 TCP connection to `web` (`192.168.2.10`), the small `SYN` and `SYN-ACK`
segments cross the 1400-byte `r2`–`r3` link easily. As soon as `client` sends a 1500-byte data
segment with `DF = 1`, `r2` cannot fit it onto `eth2` (MTU 1400). Healthy IPv4 PMTUD depends on
`r2` generating ICMP Type 3 Code 4 and every device along the return path delivering that error to
`client`.

```show
title: Healthy IPv4 PMTUD across a 1400-byte WAN link
text: "Simulated. r2 drops the 1500-byte segment and returns ICMP Frag Needed so client shrinks to 1400 bytes."
simulate:
  - {path: [client, r1, r2], label: "TCP 1500 B (DF=1)", color: "#e8590c"}
  - {path: [r2, r1, client], label: "ICMP Frag Needed (1400)", color: "#c92a2a", at: 1.4}
  - {path: [client, r1, r2, r3, web], label: "TCP 1400 B (DF=1)", color: "#2b8a3e", at: 2.8}
```

Reproduce Ticket 1 with **Ticket 1: IPv4 transfer client → web (3 s)** and **Ticket 1: DF ping probe
(1450 B) client → web** in **Tests**, or run directly on `client`:

```bash on:client
ip route flush cache
ping -M do -s 1450 -c3 -W1 192.168.2.10
```

**Predict:** A payload of `1450` bytes makes a `1478`-byte IPv4 packet (`1450 + 20 + 8`). If you
capture ICMP hop by hop along the return path (`r2` → `r1` → `client`) during that probe, what will
tell you whether `r2` failed to originate ICMP Fragmentation Needed or a downstream device dropped
it?

Trace the ICMP error hop by hop with `tcpdump` while sending DF pings from `client`, and inspect
both interface state and data-plane rules on the router where the error stops.

**Task 1.** Restore IPv4 Path MTU Discovery between `client` and `web` so a 5 Mbit/s `iperf3`
transfer completes over the 1400-byte `r2`–`r3` link.

Verify on `client` with `ip route flush cache && iperf3 -c 192.168.2.10 -t 3 -b 5M`, and run
`ip route get 192.168.2.10` immediately afterward to confirm the kernel cached `mtu 1400`.

### What happened

Tracing ICMP Type 3 Code 4 hop by hop from the bottleneck router back to `client` isolated the exact
point where the PMTUD feedback loop broke. Once the error reached `client`, its kernel cached
`mtu 1400` for `192.168.2.10` and resized TCP segments automatically—without raising the carrier's
1400-byte WAN MTU.

## Part 2 — Ticket 2: IPv6 bulk upload to web stalls

### Why IPv6 depends strictly on Packet Too Big

In IPv4, routers may still fragment packets when `DF = 0`. IPv6 (RFC 8200 §4.5) removed in-network
fragmentation completely: only the source host may fragment, and only if it receives **ICMPv6 Type
2 (Packet Too Big)** from the router facing the narrower link (RFC 8201). Any filter that drops
ICMPv6 Type 2 turns every lower-MTU link into a silent black hole for IPv6 bulk traffic.

```show
title: Healthy IPv6 PMTUD across a 1400-byte WAN link
text: "Simulated. r2 returns ICMPv6 Packet Too Big (MTU 1400) so client shrinks its IPv6 segments."
simulate:
  - {path: [client, r1, r2], label: "IPv6 TCP 1500 B", color: "#e8590c"}
  - {path: [r2, r1, client], label: "ICMPv6 PTB (1400)", color: "#c92a2a", at: 1.4}
  - {path: [client, r1, r2, r3, web], label: "IPv6 TCP 1400 B", color: "#2b8a3e", at: 2.8}
```

Reproduce Ticket 2 with **Ticket 2: IPv6 transfer client → web (3 s)** in **Tests**, or test with a
large IPv6 probe from `client`:

```bash on:client
ip -6 route flush cache
ping -6 -M do -s 1420 -c3 -W1 2001:db8:2::10
```

**Predict:** A payload of `1420` bytes makes a `1468`-byte IPv6 packet (`1420 + 40 + 8`). If you
capture `icmp6` on `r2` `eth1` and `r1` `eth1` during that probe, how will you distinguish a router
that never sent Packet Too Big from a transit router that dropped it?

Capture `icmp6` along the return path while sending the IPv6 probe, and inspect the data-plane
filtering rules on whichever router fails to emit or forward Packet Too Big.

**Task 2.** Restore IPv6 Path MTU Discovery between `client` and `web` so a 5 Mbit/s IPv6 `iperf3`
transfer completes over the 1400-byte WAN link.

Verify on `client` with `ip -6 route flush cache && iperf3 -6 -c 2001:db8:2::10 -t 3 -b 5M`, and
confirm `ip -6 route get 2001:db8:2::10` now shows `mtu 1400`.

### What happened

Checking whether ICMPv6 Type 2 actually left the bottleneck router before checking transit hops
separated a local drop from a transit drop in one capture. Restoring ICMPv6 Packet Too Big allowed
`client`'s IPv6 stack to cache the 1400-byte Path MTU and complete bulk transfers cleanly.

## Part 3 — Ticket 3: Downloads from files over GRE stall

### Why overlays complicate MTU when endpoints block ICMP

Traffic between `client` (`192.168.1.10`) and `files` (`192.168.3.10`) rides inside the `gre1`
overlay tunnel between `r1` and `r3`, which itself crosses the 1400-byte `r2`–`r3` WAN link. Every
packet entering `gre1` gets wrapped in an outer IPv4 header and a GRE header before crossing `r2`,
shrinking the maximum inner packet that fits inside the 1400-byte underlay without outer
fragmentation. Because `files` runs a locked-down firewall that drops ICMP errors, `files` cannot
rely on PMTUD to shrink its segments after the connection opens.

```show
title: Encapsulated download path from files to client over gre1
text: "Simulated. Data from files is wrapped in outer IPv4 + GRE headers across the 1400-byte WAN link."
simulate:
  - {path: [client, r1, r2, r3, files], label: "TCP SYN (in GRE)", color: "#1c7ed6"}
  - {path: [files, r3, r2, r1, client], label: "TCP SYN-ACK (in GRE)", color: "#2b8a3e", at: 1.5}
  - {path: [files, r3, r2, r1, client], label: "Encapsulated TCP data", color: "#e8590c", at: 3.0}
```

Reproduce Ticket 3 with **Ticket 3: Download from files → client over gre1 (3 s)** in **Tests**, or
run directly on `client`:

```bash on:client
ip route flush cache
ping -c2 -W1 192.168.3.10
timeout 8 iperf3 -c 192.168.3.10 -R -t 3 -b 5M
```

**Predict:** Given the 1400-byte WAN MTU on `r2`–`r3` and GRE's 24-byte encapsulation overhead, what
is the largest inner IPv4 packet that fits inside `gre1` without exceeding 1400 bytes on the wire,
and what is the matching IPv4 TCP MSS? If `files` drops ICMP errors, how can you keep `files` from
ever building segments larger than that MSS?

Inspect the tunnel interfaces (`ip link show dev gre1`) and capture the TCP handshake
(`tcp[tcpflags] & tcp-syn != 0`) across the overlay to compare the advertised MSS against the
encapsulated path budget.

**Task 3.** Restore bulk TCP downloads from `files` (`192.168.3.10`) to `client` (`192.168.1.10`)
over `gre1` (`iperf3 -c 192.168.3.10 -R -t 3 -b 5M`) without modifying `files`'s firewall or
raising the `r2`–`r3` WAN MTU.

Verify on `client` with `ip route flush cache && iperf3 -c 192.168.3.10 -R -t 3 -b 5M`, and capture
the TCP handshake on `files` `eth1` to confirm the `SYN` that reaches `files` carries an MSS that
fits the overlay: that value caps the segments `files` sends. `files`' own `SYN-ACK` still offers
`mss 1460` there if the MSS is rewritten further along the path.

### What happened

Even with PMTUD working on the native paths, an endpoint whose firewall drops ICMP Fragmentation
Needed cannot learn a smaller overlay MTU after the handshake. Aligning the tunnel MTU with the
underlay budget and ensuring the TCP handshake negotiates an MSS that fits inside the encapsulated
path prevented oversized segments from ever being sent.

## Implementation notes

- **Linux PMTU cache:** Linux caches learned Path MTU values per destination in the route cache for
  600 seconds (`net.ipv4.route.mtu_expires`). Always run `ip route flush cache` / `ip -6 route flush
  cache` between MTU experiments, or an earlier probe's cached value will hide a current fault.
- **Return routing on `r3`:** only traffic from `files` (`192.168.3.0/24`) to the branch goes back
  through `gre1`, chosen by a Linux policy rule (`ip rule show` on `r3`: lookup table `100`), which
  FRR's `show ip route` doesn't list. `web`'s replies follow the native OSPF route through `r2`, so
  each ticket's traffic stays on its own path in both directions. `ip route get 192.168.1.10 from
  192.168.3.10 iif eth3` on `r3` shows the tunnel path.
- **Router-originated versus forwarded traffic in `nftables`:** Packets passing through a Linux
  router traverse the `forward` hook, whereas ICMP or ICMPv6 error messages originated by the
  router itself traverse the `output` hook, and packets destined to the router traverse `input`.
- **Data-plane packet manipulation on FRR:** FRR manages control-plane routing tables and leaves
  data-plane filtering and TCP option rewriting to the Linux kernel (`nftables`). On hardware
  routers such as Cisco IOS-XE, interface-level commands (such as `ip tcp adjust-mss`) program the
  same behaviour into the forwarding plane.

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
2. Why does RFC 4890 §4.3.1 recommend permitting ICMPv6 Type 2 (Packet Too Big) unconditionally at
   every firewall, even under strict security policies?
3. If you add Internet Protocol Security (IPsec) Encapsulating Security Payload (ESP) tunnel mode or
   Virtual Extensible LAN (VXLAN) on top of a 1500-byte underlay, how do you calculate the new safe
   TCP MSS, and why is clamping slightly below the theoretical maximum common in production?
4. In an anycast or Equal-Cost Multi-Path (ECMP) load-balanced topology, why can ICMP Fragmentation
   Needed messages sent back to a Virtual IP (VIP) sometimes miss the server that owns the TCP
   connection?

## Reference

- [RFC 1191 §3–§4](https://www.rfc-editor.org/rfc/rfc1191#section-3): Path MTU Discovery (IPv4)
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784#section-2): Generic Routing Encapsulation (GRE) header format
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890#section-4.3.1): Recommendations for Filtering ICMPv6 Messages in Firewalls (Packet Too Big)
- [RFC 6691 §2](https://www.rfc-editor.org/rfc/rfc6691#section-2): TCP Options and Maximum Segment Size (MSS)
- [RFC 8200 §4.5, §5](https://www.rfc-editor.org/rfc/rfc8200#section-4.5): Internet Protocol, Version 6 (IPv6) fragmentation and minimum MTU
- [RFC 8201 §3](https://www.rfc-editor.org/rfc/rfc8201#section-3): Path MTU Discovery for IP version 6
- [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899): Packetization Layer Path MTU Discovery for Datagram Transports
- [RFC 9000 §1](https://www.rfc-editor.org/rfc/rfc9000#section-1): QUIC: A UDP-Based Multiplexed and Secure Transport
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `mtu_expires`
- [tracepath(8)](https://man7.org/linux/man-pages/man8/tracepath.8.html): path MTU discovery from the command line
- [nft(8)](https://manpages.debian.org/testing/nftables/nft.8.en.html) and [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): Linux packet filtering, TCP option clamping, and DF probing
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-s`, `-M do` and the errors it prints
