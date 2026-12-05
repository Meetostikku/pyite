# IPv6 extension headers, fragmentation and PMTUD

## Before you start

- `routing-ipv6-nd`: Internet Protocol version 6 (IPv6) addresses and Neighbor Discovery (ND).
- `basics-packets`: Maximum Transmission Unit (MTU), and why a packet's size matters. That lab showed IPv4's Don't Fragment (DF) bit; this one shows what IPv6 did instead.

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

If you want the full background on IPv6 addressing, Neighbor Discovery, and Path MTU Discovery (PMTUD), read `routing-reading-ipv6-nd-and-mtu`. Everything you need for this lab is taught here.

### The fixed 40-byte IPv6 base header and extension header chain

IPv4 headers vary from 20 to 60 bytes because optional fields sit inside the base header, forcing every router to calculate header length and punt option-bearing packets to software. IPv6 (Request for Comments (RFC) 8200 §3–4) fixes the base header at **40 bytes** with no options and no header checksum. Optional features move into **extension headers** linked by an 8-bit **Next Header** field, forming a chain from the base header to the upper-layer protocol (Transmission Control Protocol (TCP) `6`, User Datagram Protocol (UDP) `17`, or Internet Control Message Protocol version 6 (ICMPv6) `58`).

RFC 8200 §4.1 defines a strict recommended order for extension headers: Hop-by-Hop Options (`0`) → Destination Options (`60`) → Routing (`43`) → Fragment (`44`) → Authentication (`51`) → Encapsulating Security Payload (`50`) → upper-layer header. Transit routers examine **only** Hop-by-Hop Options (if present); every other extension header is skipped at line rate and processed only by the destination host.

```figure
type: header
title: IPv6 base header (RFC 8200 §3), 40 bytes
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

### Source-only fragmentation and the Fragment extension header

IPv4 allowed intermediate routers to fragment oversized packets in flight, which burdened router Central Processing Units (CPUs), broke hardware fast paths, and amplified packet loss (losing one fragment discards the entire packet). IPv6 forbids router fragmentation completely (RFC 8200 §5): **only the originating host may fragment**, using the 8-byte **Fragment extension header** (Next Header `44`, RFC 8200 §4.5):

- **Next Header (8 bits):** identifies the first header of the fragmentable part (e.g., `58` for ICMPv6).
- **Fragment Offset (13 bits):** offset of this fragment's payload in **8-byte units** relative to the start of the fragmentable part. Every non-final fragment's payload length must therefore be a multiple of 8 bytes.
- **M flag (1 bit):** `1` = More Fragments follow; `0` = last fragment.
- **Identification (32 bits):** unique value shared by every fragment of the same original packet so the receiver can reassemble them.

Only the **first fragment** (`offset 0`) contains the upper-layer TCP, UDP, or ICMPv6 header; subsequent fragments carry raw payload bytes with no port numbers.

```figure
type: header
title: IPv6 Fragment extension header (RFC 8200 §4.5), 8 bytes
fields:
  - {name: Next Header, bits: 8, about: "What follows the fragment header (for example 6 TCP, 17 UDP, 58 ICMPv6)"}
  - {name: Reserved, bits: 8, about: "Must be 0"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, highlight: true, about: "Where this fragment's data starts in the original packet, in 8-byte units"}
  - {name: Res, bits: 2, about: "Reserved, must be 0"}
  - {name: M, bits: 1, highlight: true, about: "More Fragments: 1 on every fragment except the last"}
  - {name: Identification, short: ID, bits: 32, about: "Same value on every fragment of one packet; chosen by the sender"}
```

### Packet Too Big, PMTUD, and the 1280-byte floor

When an IPv6 router must forward a packet larger than the outgoing interface's MTU, it drops the packet and returns an **ICMPv6 Packet Too Big (PTB)** message (Type `2`, Code `0`, RFC 4443 §3.2) containing the 32-bit MTU of the constraining link plus as much of the dropped packet as fits within 1280 bytes. The sender caches this Path MTU per destination (**PMTUD**, RFC 8201) — in Linux for `net.ipv6.route.mtu_expires` (600 seconds) — and shrinks future packets:

- **TCP** shrinks its **Maximum Segment Size (MSS)** so each segment fits without fragmentation: `1400 − 40 (IPv6) − 20 (TCP) − 12 (TCP timestamps) = 1328` bytes of payload per segment (or `1340` without TCP timestamps).
- **UDP and ICMPv6** cannot resize an already-built datagram, so the sender fragments it at the source using the Fragment extension header.

Every IPv6-capable link MUST support a minimum MTU of **1280 bytes** (RFC 8200 §5). If an interface's MTU is lowered below 1280 bytes, Linux disables IPv6 on that interface altogether rather than violating the specification.

```figure
type: header
title: ICMPv6 Packet Too Big message (RFC 4443 §3.2)
fields:
  - {name: Type, bits: 8, value: 2, about: "Message type 2: Packet Too Big"}
  - {name: Code, bits: 8, value: 0, about: "Always 0 for this message"}
  - {name: Checksum, bits: 16, about: "Covers the ICMPv6 message and an IPv6 pseudo-header"}
  - {name: MTU, bits: 32, highlight: true, about: "Maximum Transmission Unit of the link that could not carry the packet"}
  - {name: Invoking Packet, short: Invoking Pkt, bits: var, about: "As much of the packet that was too big as fits without exceeding 1280 bytes in the message"}
```

### PMTUD black holes and RFC 4890 ICMPv6 filtering

If a firewall between the constraining router and the sender drops ICMPv6 Type 2 (Packet Too Big), the sender never learns the smaller Path MTU. Small packets (TCP handshake, Hypertext Transfer Protocol (HTTP) `GET`, short pages) succeed, while full-size data segments are silently dropped in a loop — a **PMTUD black hole** (RFC 2923). RFC 4890 §4.3 mandates that firewalls MUST NOT drop ICMPv6 error messages: Type 1 (Destination Unreachable), Type 2 (Packet Too Big), Type 3 (Time Exceeded), and Type 4 (Parameter Problem).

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
header ended, and packets with options were sent to the slow path of the router. IPv6 fixed the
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
| 0 | Hop-by-Hop Options: the only one every router must read | router alerts in multicast labs |
| 43 | Routing header: a list of places to visit | the SRv6 module |
| 44 | Fragment header | this lab |
| 60 | Destination Options: read only by the final receiver | rarely |
| 6, 17, 58 | the payload: Transmission Control Protocol (TCP), User Datagram Protocol (UDP) or ICMPv6 | everywhere |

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

`h1` split the packet itself. A 2000-byte ping payload plus 8 bytes of ICMPv6 header makes 2008 bytes to fragment. On `h1`'s 1500-byte LAN, subtracting the 40-byte IPv6 base header and 8-byte Fragment header leaves 1452 bytes; because every non-final fragment's length must be a multiple of 8 bytes (RFC 8200 §4.5), `h1` rounds down to **1448** bytes for the first fragment and puts the remaining 560 bytes in the second. Each piece's base header says `next-header Fragment (44)`, followed by
`frag (0x…:0|1448)`: the fragment header's 32-bit **identification** (identical across every piece of
one packet), the **offset** of this piece (`0`) and its length (`1448`). The second piece starts at
offset `1448` with the `M` (More Fragments) flag cleared. Only the first piece says `ICMP6, echo request`: the rest carry no upper-layer header
at all, which matters for firewalls (Security lens).

The first ping didn't make it, and `r1` answered `packet too big, mtu 1400`. For the second ping, `h1` recalculated against the 1400-byte Path MTU (`1400 − 40 − 8 = 1352`, already a multiple of 8), sending pieces of **1352** and **656** bytes instead, and its reply came back the same way. That's Part 2.

## Part 2 — Routers never fragment: Packet Too Big

### The idea

An IPv4 router facing a packet too big for the next link could split it there. That was expensive
for the router, and one lost fragment meant the receiver threw the whole packet away. IPv6 forbids
it (Request for Comments (RFC) 8200 §5): **only the sender fragments**. A router that can't forward a packet drops it and
tells the sender with an Internet Control Message Protocol version 6 (ICMPv6) **Packet Too Big**
message, carrying the MTU that would fit.

The sender stores that size for the destination and uses it from then on. That's **Path MTU
Discovery (PMTUD)** (RFC 8201): the path's smallest MTU is learned from the router that hits it.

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

`ip -6 route get` shows `expires 5xxsec mtu 1400`: the kernel made a temporary route exception
for this one destination, valid for 10 minutes, then forgets it and tries 1500 again in case the
path changed. FRR's `show interface eth2` shows the `mtu 1400` the exception came from.

TCP gets the same benefit: when the stored MTU drops, the next segments are made smaller, so TCP
needs no fragments at all. Fragmenting is the fallback for protocols that can't resize, like a
large ping or a big Domain Name System (DNS) answer over UDP.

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
the address within a second or two. Cisco's documentation states the same floor for `ipv6 mtu`.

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
  - {path: [h1, r1, r2, h2], label: "GET big.bin (small)", color: "#e8590c", at: 0}
  - {from: h2, to: r2, label: "1500-byte segment", color: "#c2255c", at: 2.5}
  - {from: r2, to: h2, label: "Packet Too Big: 1400", color: "#c92a2a", at: 3.5}
  - {from: h2, to: r2, label: "retransmit, 1500 again", color: "#c2255c", at: 5}
```

### What happened

The home page arrives: it fits in one small packet. The download prints `got 0 bytes` after five
seconds, and the big ping gets no answer: `h1`'s request learns its way through, but `h2`'s
1500-byte reply hits the same wall.

The evidence is on `h2`. In `tc -s filter show`, the filter with `icmp_type 2` (Packet Too Big)
shows `dropped` packets: `r2`'s messages arrived, and the filter threw them away. And
`ip -6 route get` shows no `mtu 1400` for `h1`: `h2` never learned. (This filter is Linux traffic
control (`tc`), standing in for the server team's firewall; any firewall rule has the same effect.)

Why didn't TCP avoid the problem? Each end announces the largest segment it can receive, the
Maximum Segment Size (MSS), based on its *own* link: both say 1440 (1500 minus 60 bytes of
headers). Neither end can see the 1400-byte link in the middle.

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
Too Big reached `h2`, which stored `mtu 1400` for `h1` and resent the data in segments that fit (`1328` bytes of payload each: `1400` MTU minus `40` IPv6, `20` TCP, and `12` bytes of TCP timestamps option).
The download paused for a fraction of a second, then ran at full speed. One ICMPv6 message type
was the difference between a working server and a broken one.

## Part 4 — Which ICMPv6 to never filter

### The idea

In IPv4, blocking all of ICMP was a bad habit that mostly broke ping and traceroute. In IPv6 it
breaks the network: ICMPv6 carries neighbor discovery, PMTUD and the error messages hosts rely on.
RFC 4890 lists what a firewall must let through, and the errors head the list:

| Type | Message | Without it |
|---|---|---|
| 1 | Destination Unreachable | connections to a dead port hang until timeout instead of failing fast |
| 2 | Packet Too Big | the PMTUD black hole you just fixed |
| 3 | Time Exceeded | traceroute shows only `*`, and routing loops go unnoticed |
| 4 | Parameter Problem | a host never learns its packet had a header the receiver rejected |

An error message is only sent in reply to a packet the host sent itself, so letting errors in
gives an attacker little: they can't open a connection with one.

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

Every hop is `*`. Traceroute sends packets with a hop limit of 1, 2, 3, and each router that drops
one replies with Time Exceeded (type 3); the final host replies Destination Unreachable (type 1).
`h2` drops both.

**Task 2.** Remove the remaining drops (types 1, 3 and 4), so `h2`'s filter follows RFC 4890:

```bash on:h2
for t in 1 3 4; do tc filter del dev eth1 ingress pref $t; done
tc filter show dev eth1 ingress
traceroute -6 -n -q1 -w1 -m4 2001:db8:1::10
```

### What happened

The traceroute now shows `2001:db8:2::1`, then `2001:db8:0:1::` (`r1`, answering from the
interface it received the probe on), then `h1`. The filter is gone, but the "hardening" the
server team wanted is still possible. RFC 4890 doesn't say "allow all ICMPv6": it lists the
informational types that are safe to drop at the edge, such as router renumbering.

## Security lens

- **Fragments can hide a port.** Only the first fragment carries the TCP or UDP header, as you saw
  in Part 1. A firewall that judges later fragments alone can't tell where they're going. RFC 7112
  requires the whole header chain in the first fragment, and firewalls drop first fragments that
  break the rule.
- **Forged Packet Too Big.** An attacker can send one to make a host shrink its packets. The
  1280-byte minimum limits the damage, and for TCP, Linux checks that the message quotes a
  connection it really has open.
- **Extension headers as a weapon.** A long chain of Hop-by-Hop or Destination Options can send
  packets to a router's slow path. Many networks drop unusual extension headers at the edge,
  which is why some IPv6 packets with them get lost on the Internet (RFC 7872).
- **How you'd notice:** `tc -s filter show` (or your firewall's counters) for drops of ICMPv6
  errors, and `tcpdump 'ip6[6] == 44'` for fragments arriving where you don't expect them.

## Implementation notes

- **Linux forgets in 10 minutes.** A learned path MTU expires after `net.ipv6.route.mtu_expires`
  (600 s). `ip -6 route flush cache` forgets it now, which is how Part 1 starts clean.
- **FRR doesn't set MTUs.** FRR reports the kernel's MTU but doesn't configure it, so this lab sets
  the link MTUs at boot (`exec` in `lab.yaml`). Containerlab's own default is 9500 bytes, which
  would hide the whole problem.
- **Routers rate-limit ICMPv6.** Linux sends at most one ICMPv6 error per second per destination by
  default (`net.ipv6.icmp.ratelimit`). The routers here set it to 0, so traceroutes answer every
  probe; on a real router, rate limiting is good practice.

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

- [RFC 8200 §4 and §5](https://www.rfc-editor.org/rfc/rfc8200#section-4): extension headers and the header chain, the 1280-byte minimum, fragmentation only at the source (Parts 1–2)
- [RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200#section-4.5): the Fragment header: identification, offset, M flag (Part 1)
- [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201): Path MTU Discovery for IPv6 (Part 2)
- [RFC 4443 §3](https://www.rfc-editor.org/rfc/rfc4443#section-3): ICMPv6 error messages, types 1–4 (Parts 2–4)
- [RFC 4890 §4.3](https://www.rfc-editor.org/rfc/rfc4890#section-4.3): ICMPv6 messages that must not be dropped (Part 4)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923): TCP problems with PMTUD, including black holes (Part 3)
- [RFC 7112](https://www.rfc-editor.org/rfc/rfc7112): the header chain must be in the first fragment (Security lens)
- [RFC 7872](https://www.rfc-editor.org/rfc/rfc7872): IPv6 packets with extension headers dropped on the Internet (Security lens)
- [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899): packetization-layer PMTUD (Further consideration)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `mtu_expires`, `icmp/ratelimit` (Implementation notes)
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): matching ICMPv6 type in a `tc` filter (Part 3)
