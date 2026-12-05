# Tunnels: GRE and IP-in-IP

## Before you start

- `routing-static`: static routes and next hops.
- `routing-ipv6-mtu`: Maximum Transmission Unit (MTU), Path MTU Discovery (PMTUD) and fragmentation. A tunnel is the most common reason a path's MTU shrinks.
- `routing-vrf-lite` comes before this lab in the course, but nothing here depends on it.

## Scenario

Your company has two offices, west (`h1`) and east (`h2`), each with a private Local Area Network
(LAN): `192.168.1.0/24` and `192.168.2.0/24`. Between them is an Internet Service Provider (ISP),
`r2`, which carries the offices' public addresses (`10.0.1.0` and `10.0.2.1`) and refuses to know
anything about private ones. Each office router can reach the other's public address, but `h1`
can't reach `h2`.

Your job: build a tunnel between the office routers, so the offices talk as if the ISP were a
single cable. Then carry Internet Protocol version 6 (IPv6) through it, though the ISP has no IPv6 at all. Then measure what the
tunnel costs, and break it the way tunnels are most often broken.

| Node | Role | Addresses |
|---|---|---|
| `h1` | west office host | eth1 `192.168.1.10/24`, `2001:db8:1::10/64`, gateway `.1` / `::1` |
| `r1` | west office router, FRRouting (FRR) | eth1 `192.168.1.1/24`, `2001:db8:1::1/64`; eth2 `10.0.1.0/31` public, → r2 |
| `r2` | the ISP, FRR | eth1 `10.0.1.1/31`, eth2 `10.0.2.0/31`; IPv4 only, no office routes |
| `r3` | east office router, FRR | eth1 `10.0.2.1/31` public, → r2; eth2 `192.168.2.1/24`, `2001:db8:2::1/64` |
| `h2` | east office host | eth1 `192.168.2.10/24`, `2001:db8:2::10/64`, gateway `.1` / `::1` |

Inside the tunnels (built in the tasks): `gre1` `10.0.100.0/31` and `2001:db8:0:100::/127`,
`ipip1` `10.0.101.0/31`; `r1` takes the even address, `r3` the odd one. In this lab, `10.0.0.0/8`
plays the part of the public Internet. Every link is a standard 1500-byte Ethernet link.

## Concepts for this lab

If you want the full background on Virtual Routing and Forwarding (VRF), tunnels, and Policy-Based Routing (PBR), read `routing-reading-isolation-tunnels-and-policy`. Everything you need for this lab is taught here.

### Underlay, overlay, and the encapsulation lifecycle

A **tunnel** separates two layers of routing so private or unsupported protocols can cross a transit network that knows nothing about them. Think of sealing a private letter inside a larger postal envelope: the postal carrier reads only the outer address, and the receiving office opens the outer envelope to deliver the inner letter.

- **Underlay:** the transit network (here, the Internet Service Provider (ISP) `r2`) that routes outer packets between the two tunnel endpoints' public addresses (`10.0.1.0` and `10.0.2.1`).
- **Overlay:** the virtual point-to-point link carrying inner packets (private IPv4 or Internet Protocol version 6 (IPv6)) between offices.

Every tunneled packet follows five steps: (1) the ingress endpoint looks up the inner destination IP and finds a route pointing into the tunnel interface (`gre1` or `ipip1`); (2) it prepends the outer header(s) (**encapsulation**); (3) it looks up the outer destination IP (`10.0.2.1`) in its underlay Routing Information Base (RIB) and transmits the packet out its physical link; (4) underlay routers forward strictly on the outer header; (5) the egress endpoint recognizes its own IP plus the tunnel protocol number, strips the outer header(s) (**decapsulation**), and forwards the inner packet using its normal Forwarding Information Base (FIB).

### GRE versus IP-in-IP encapsulation formats

Two classic stateless IPv4 tunnel encapsulations are used in this lab:

- **Generic Routing Encapsulation (GRE)** (Request for Comments (RFC) 2784): prepends a 20-byte outer IPv4 header with IP protocol **47** plus a 4-byte mandatory GRE header containing flags (`C` Checksum, plus RFC 2890 optional `K` Key and `S` Sequence Number), Version (`0`), and a 16-bit **Protocol Type** (standard EtherType: `0x0800` for IPv4, `0x86DD` for IPv6, `0x8847` for Multiprotocol Label Switching (MPLS)). Total mandatory overhead is **24 bytes**, leaving a **1476-byte** inner Maximum Transmission Unit (MTU) on a 1500-byte link. Each optional RFC 2890 field adds another 4 bytes.
- **IP-in-IP** (RFC 2003): prepends only a 20-byte outer IPv4 header with IP protocol **4** directly before the inner IPv4 header. Overhead is **20 bytes** (**1480-byte** inner MTU), saving 4 bytes per packet, but it can carry **only IPv4** because it has no Protocol Type field.

Both GRE and IP-in-IP are **stateless**: they have no built-in handshake or keepalive, so a tunnel interface stays `UP` even if the remote endpoint fails unless you layer a liveness protocol such as Bidirectional Forwarding Detection (BFD) over it.

```figure
type: header
title: GRE header (RFC 2784 §2, with the RFC 2890 key and sequence extensions)
fields:
  - {name: C, bits: 1, highlight: true, about: "Checksum Present: Checksum and Reserved1 fields are included"}
  - {name: Reserved, short: Rsv, bits: 1, about: "Must be 0"}
  - {name: K, bits: 1, highlight: true, about: "Key Present: the Key field is included (RFC 2890)"}
  - {name: S, bits: 1, highlight: true, about: "Sequence Number Present: the Sequence Number field is included (RFC 2890)"}
  - {name: Reserved0, short: Rsv0, bits: 9, about: "Must be 0"}
  - {name: Version, short: Ver, bits: 3, value: 0, about: "GRE version"}
  - {name: Protocol Type, short: Protocol, bits: 16, about: "EtherType of the payload (0x0800 IPv4, 0x86DD IPv6, 0x8847 MPLS)"}
  - {name: Checksum, bits: 16, about: "Optional; present only when C is 1"}
  - {name: Reserved1, short: Rsv1, bits: 16, about: "Optional; present only when C is 1"}
  - {name: Key, bits: 32, about: "Optional; present only when K is 1: a tunnel identifier, not encryption"}
  - {name: Sequence Number, short: Sequence, bits: 32, about: "Optional; present only when S is 1: orders packets"}
```
```figure
type: stack
title: An IPv4 packet inside IP-in-IP (RFC 2003), outermost header first
layers:
  - {name: Outer IPv4, bytes: 20, note: "protocol 4", about: "Added by the tunnel entrance; protocol 4 means another IPv4 header follows"}
  - {name: Inner IPv4, bytes: 20, note: "the original header", about: "The IPv4 header of the packet that entered the tunnel", highlight: true}
  - {name: Payload, note: "TCP, UDP or ICMP data", about: "Everything after the inner IPv4 header"}
```

### Inner vs outer TTL, tunnel MTU, and recursive routing

Three operational behaviors govern every IP tunnel (RFC 4459):

1. **Time to Live (TTL) decoupling:** configuring a fixed outer TTL (`ttl 64`) ensures underlay routers decrement only the outer TTL, while only the two tunnel endpoints decrement the inner TTL. An inner `traceroute` therefore sees the entire multi-hop ISP as a single logical hop (whereas `ttl inherit` copies inner TTL to outer TTL and exposes underlay hops).
2. **MTU reduction and Path MTU Discovery (PMTUD):** encapsulation headers consume part of the 1500-byte Ethernet MTU. **Worked example:** if a host sends a 1500-byte IPv4 packet with the Don't Fragment (DF) bit set toward a 1476-byte GRE tunnel, the ingress router drops it and returns Internet Control Message Protocol (ICMP) Type 3 Code 4 (*Fragmentation Needed*, `next-hop MTU = 1476`). The sender caches that limit and lowers its Transmission Control Protocol (TCP) Maximum Segment Size (MSS) to `1476 − 40 = 1436` bytes (20-byte IPv4 + 20-byte TCP headers).
3. **Recursive routing failure:** a router must always reach the remote tunnel endpoint (`10.0.2.1`) via the **underlay**, never through the tunnel itself. If a more-specific route points `10.0.2.1` into `gre1`, every encapsulated packet re-enters `gre1` to be encapsulated again in an infinite loop; Linux detects the recursion, drops the packet, and increments the tunnel interface's `errors` and `collsns` counters.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `mtu 1476` / `mtu 1480` (`ip -d link show`) | Kernel-calculated inner MTU (underlay 1500 minus 24-byte GRE or 20-byte IP-in-IP) |
| `proto GRE (47)` / `GREv0` (`tcpdump`) | Outer IPv4 protocol 47 and GRE version 0 header before the inner IPv4/IPv6 packet |
| `proto IPIP (4)` (`tcpdump`) | Outer IPv4 protocol 4 directly followed by the inner IPv4 header |
| `Frag needed and DF set (mtu = 1476)` (`ping -M do`) | ICMP Type 3 Code 4 from `r1` reporting the GRE tunnel's MTU limit |
| `dev gre1` (`ip route get 10.0.2.1`) | Proves recursive routing: the tunnel's own remote endpoint resolves into the tunnel |
| `TX: errors / collsns` (`ip -s link show gre1`) | Linux increments `collsns` when it catches and drops a recursive tunnel loop |

## Part 1 — A tunnel is just one more header

### The idea

`r2` drops anything addressed to `192.168.2.10`, because it has no route for it. But it happily
forwards a packet from `10.0.1.0` to `10.0.2.1`. So `r1` puts `h1`'s whole packet *inside* a new
packet addressed to `r3`'s public address. `r2` sees only the outside. `r3` takes the outside off
and forwards what was inside as if it had arrived on a cable from `r1`.

It's like posting a sealed envelope inside a bigger one: the postal service reads only the outer
address, and the office at the other end opens it and delivers the inner letter. That's
**encapsulation**, and the pair of routers doing it are the tunnel's **endpoints**.

**Generic Routing Encapsulation (GRE)** (Request for Comments (RFC) 2784) adds two headers in front of the original
packet: a new 20-byte IPv4 header with protocol number 47, and a 4-byte GRE header saying what is
inside.

```mermaid
block-beta
  columns 4
  a["outer IPv4<br/>10.0.1.0 → 10.0.2.1<br/>protocol 47"] b["GRE<br/>type 0x0800<br/>(IPv4)"] c["inner IPv4<br/>192.168.1.10 →<br/>192.168.2.10"] d["ICMP<br/>echo"]
```

**Predict:** before any tunnel exists, how far does a traceroute from `h1` to `h2` get, and why?

```bash on:h1
traceroute -n -q1 -w1 -m5 192.168.2.10
```

```on:r2
show ip route
```

It stops at `192.168.1.1`, marked `!N`: `r1` answered "network unreachable". `r1` has a route only for `10.0.0.0/8` (the ISP's addresses), so it
has nowhere to send `192.168.2.10`. And even if it sent the packet to the ISP, `r2`'s table has
only `10.0.x` routes.

**Task 1.** Build a GRE tunnel `gre1` between `r1` and `r3`, address it, and route each office's
LAN into it. Linux makes tunnels in its shell; FRR then addresses them and routes over them. In
`r1`'s **shell** (not vtysh):

```bash on:r1
ip link add gre1 type gre local 10.0.1.0 remote 10.0.2.1 ttl 64
ip link set gre1 up
ip -d link show gre1
```

Then in `r1`'s FRR:

```on:r1
configure terminal
interface gre1
 ip address 10.0.100.0/31
exit
ip route 192.168.2.0/24 10.0.100.1
end
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip address 10.0.100.0 255.255.255.254
     tunnel source 10.0.1.0
     tunnel destination 10.0.2.1
     tunnel mode gre ip
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/interface/command/ir-t2.html
junos:
  cmd: |
    set interfaces gr-0/0/0 unit 0 tunnel source 10.0.1.0
    set interfaces gr-0/0/0 unit 0 tunnel destination 10.0.2.1
    set interfaces gr-0/0/0 unit 0 family inet address 10.0.100.0/31
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-security-devices/topics/concept/gre-key-support.html
```

Do the mirror image on `r3`: `local 10.0.2.1 remote 10.0.1.0`, address `10.0.100.1/31`, and
`ip route 192.168.1.0/24 10.0.100.0`.

```show
title: The ISP sees only the outer header
text: Live on r1–r2 after Task 1. Ping h2 from h1; every packet crossing the ISP is GRE.
live:
  link: r1:eth2
  filter: proto 47 or proto 4
simulate:
  - {from: h1, to: r1, label: "192.168.1.10 → .2.10", color: "#e8590c", at: 0}
  - {path: [r1, r2, r3], label: "GRE: 10.0.1.0 → 10.0.2.1", color: "#1c7ed6", at: 1}
  - {from: r3, to: h2, label: "192.168.1.10 → .2.10", color: "#e8590c", at: 2.6}
  - {path: [h2, r3, r2, r1, h1], label: "reply, GRE in the middle", color: "#c2255c", at: 4}
```

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 -m5 192.168.2.10
```

```bash on:r2
timeout 5 tcpdump -lnvi eth1 -c2 proto 47
```

Run the `tcpdump` on `r2`, then the ping again within five seconds.

### What happened

The ping works and the traceroute has three hops: `192.168.1.1`, `10.0.100.1`, `h2`. The ISP isn't
in it. The traceroute's probes expire inside the *inner* packet, whose Time to Live (TTL) only the
endpoints decrement; `r2` decrements the outer TTL, which never runs out. To the offices, the
tunnel is one hop.

`r2`'s capture shows both layers: an outer `10.0.1.0 > 10.0.2.1 … proto GRE (47)`, then
`GREv0`, then the inner `192.168.1.10 > 192.168.2.10`. `r2` forwarded the packet using only the
first line. And `ip -d link show gre1` told you the tunnel's MTU before you sent anything:
`mtu 1476`. Part 3 explains that number.

## Part 2 — GRE carries anything

### The idea

The 4-byte GRE header is mostly one field: **Protocol Type**, the same EtherType an Ethernet frame
uses to say what it carries. `0x0800` is IPv4, `0x86DD` is IPv6, `0x8847` is Multiprotocol Label Switching (MPLS). So one GRE tunnel
can carry several protocols at once, and the network in the middle only needs to forward the
outer IPv4 packets. That's how many networks first carried IPv6 across an IPv4-only core.

```mermaid
block-beta
  columns 3
  a["outer IPv4<br/>protocol 47"] b["GRE<br/>type 0x86DD"] c["inner IPv6<br/>2001:db8:1::10 →<br/>2001:db8:2::10"]
```

<details class="deeper"><summary>Going deeper: GRE's optional fields</summary>

RFC 2890 added three optional fields, each turned on by a flag bit: a **checksum** over the GRE
packet, a 32-bit **key** that lets two endpoints run several tunnels between the same pair of
addresses, and a **sequence number** to detect reordering. Linux sets them with `key`, `csum` and
`seq` on `ip link add … type gre`. Each adds 4 bytes, and the key is a label, not a password.

</details>

**Predict:** the ISP has no IPv6 address and no IPv6 route anywhere. Can `h1` reach `h2` over IPv6
once the tunnel carries it?

**Task 2.** Give `gre1` IPv6 addresses and route each office's IPv6 LAN into it:

```on:r1
configure terminal
interface gre1
 ipv6 address 2001:db8:0:100::/127
exit
ipv6 route 2001:db8:2::/64 2001:db8:0:100::1
end
```

Mirror it on `r3`: `2001:db8:0:100::1/127`, and `ipv6 route 2001:db8:1::/64 2001:db8:0:100::`.

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -q1 -w1 -m5 2001:db8:2::10
```

```bash on:r2
timeout 5 tcpdump -lnvi eth1 -c2 proto 47
```

### What happened

IPv6 works end to end. On `r2`, the outer header is still IPv4 `proto GRE (47)`, and inside
`GREv0` the next line is `IP6 … 2001:db8:1::10 > 2001:db8:2::10`. The ISP forwarded IPv6 without
knowing it. Only the endpoints needed IPv6.

## Part 3 — What the extra header costs

### The idea

Every link here carries 1500-byte packets, and GRE adds 24 bytes in front. So the largest inner
packet that fits is 1500 − 24 = **1476**. That's why Linux gave `gre1` an MTU of 1476.

A 1500-byte packet from `h1` doesn't fit, and `r1` handles it exactly as a router facing a narrow
link would (`routing-ipv6-mtu`): with the Don't Fragment (DF) bit set, it drops the packet and
tells `h1` the size that fits. Transmission Control Protocol (TCP) hosts learn from that and send smaller segments.

**IP-in-IP** (RFC 2003) is GRE without the GRE header: the outer IPv4 header says protocol 4,
"IPv4 inside", and nothing more. It saves 4 bytes and can carry only IPv4.

| Tunnel | Overhead | Inner MTU on a 1500 link | Carries |
|---|---|---|---|
| GRE | 20 + 4 = 24 bytes | 1476 | IPv4, IPv6, MPLS, Ethernet… |
| IP-in-IP | 20 bytes | 1480 | IPv4 only |

**Predict:** `ping -M do -s 1452` sends a 1480-byte packet (1452 bytes of data, 8 of Internet Control Message Protocol (ICMP), 20 of
IPv4) with DF set. Does it reach `h2` through `gre1`?

```bash on:h1
ip route flush cache
ping -c2 -W1 -M do -s 1452 192.168.2.10
```

No: `From 192.168.1.1 … Frag needed and DF set (mtu = 1476)`, then `message too long`. `h1` has
learned the tunnel's limit. `ip route flush cache` makes `h1` forget it again.

**Task 3.** Build an IP-in-IP tunnel `ipip1` between the same two public addresses, and move the
IPv4 office traffic onto it. IPv6 stays on `gre1`, because IP-in-IP can't carry it. In `r1`'s
shell:

```bash on:r1
ip link add ipip1 type ipip local 10.0.1.0 remote 10.0.2.1 ttl 64
ip link set ipip1 up
ip link show ipip1
```

Then in `r1`'s FRR:

```on:r1
configure terminal
interface ipip1
 ip address 10.0.101.0/31
exit
no ip route 192.168.2.0/24 10.0.100.1
ip route 192.168.2.0/24 10.0.101.1
end
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip mtu 1476
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/interface/command/ir-t2.html
```

Mirror it on `r3`: `local 10.0.2.1 remote 10.0.1.0`, address `10.0.101.1/31`, and swap
`192.168.1.0/24` from `10.0.100.0` to `10.0.101.0`.

```bash on:h1
ip route flush cache
ping -c2 -W1 -M do -s 1452 192.168.2.10
traceroute -n -q1 -w1 -m5 192.168.2.10
```

### What happened

`ipip1` has `mtu 1480`, and the same 1480-byte ping now arrives whole. The traceroute's middle hop
is `10.0.101.1`: IPv4 takes the new tunnel. Run the `tcpdump` on `r2` again and IPv4 packets show
`proto IPIP (4)` with the inner packet straight after, 20 bytes longer than the original, while
IPv6 still shows `GREv0`.

Four bytes rarely decide anything. The real lesson is that every tunnel shrinks the path, and
tunnels stack: GRE inside IPsec inside a carrier's MPLS can eat over 100 bytes. Tunnel routers
often also rewrite TCP's Maximum Segment Size (MSS) in passing connections, so hosts never need
the "too big" message at all (`tshoot-mtu-blackholes`).

## Part 4 — Recursive routing, and what overlays learned

### The idea

A tunnel only works while the route to its **remote endpoint** goes the normal way, over the ISP.
If that route ever points into the tunnel itself, the router wraps a packet, looks up the outer
destination, finds the tunnel again, wraps it again… That's **recursive routing**, and the tunnel
dies the moment the route appears.

It usually happens by accident: someone routes a summary into the tunnel ("all of the east
office's addresses go via the tunnel"), and the summary happens to cover the tunnel's own
destination. Or a routing protocol running over the tunnel learns the endpoint's prefix through
the tunnel and prefers it.

### What if the east office's public block goes into the tunnel?

A colleague routes `10.0.2.0/24`, "the east office's block", into `gre1`. **Predict:** what
happens to IPv6, which still uses `gre1`?

```on:r1
configure terminal
ip route 10.0.2.0/24 10.0.100.1
end
```

```bash on:r1
ip route get 10.0.2.1
ping -6 -c2 -W1 2001:db8:2::10
ip -s link show gre1
```

Then undo it:

```on:r1
configure terminal
no ip route 10.0.2.0/24 10.0.100.1
end
```

`ip route get 10.0.2.1` now says `dev gre1`: the tunnel's destination is reached through the
tunnel. IPv6 fails, and `gre1`'s transmit `errors` and `collsns` counters go up. Linux counts the
loop it caught as a "collision" and drops the packet instead of wrapping forever. The longer
`/24` beat the ISP's `/8`, by longest match (`routing-static`). Removing it fixes everything at once.

The rule: never let a tunnel's endpoint be reachable through that tunnel. Pin it with a host
route, or filter it out of any routing protocol that runs over the tunnel.

### From tunnels to overlays

Everything in this lab is the core of the overlays used today. Only the outer headers change:

```mermaid
block-beta
  columns 3
  a["VXLAN: outer IPv4 + UDP + VXLAN"] b["carries"] c["an Ethernet frame"]
  d["SRv6: outer IPv6 + routing header"] e["carries"] f["IPv4, IPv6 or Ethernet"]
  g["GRE: outer IPv4 + GRE"] h["carries"] i["IPv4, IPv6, MPLS"]
```

Virtual Extensible LAN (VXLAN) wraps whole Ethernet frames, so a data center can stretch a
LAN across a routed network (`dc-evpn-vxlan-l2`). SRv6 puts a list of waypoints in the outer IPv6
header (`srv6-locators-sids`). Both inherit the same three problems you just met: overhead that
shrinks the MTU, endpoints that must be reachable outside the overlay, and a middle network
that can't see what's inside.

## Security lens

- **No secrecy, no proof of origin.** GRE and IP-in-IP are not encrypted, so the ISP (or anyone on
  the path) can read every inner packet. And `r3` decapsulates any GRE packet whose outer source
  is `10.0.1.0`; a forged one injects traffic straight into the east office's LAN.
- **How you'd notice:** `tcpdump -ni eth1 'proto 47 or proto 4'` on `r3` shows each tunnel packet's
  outer source; anything other than the peer's address is an attack. `ip -s link show gre1`
  counts what was decapsulated.
- **How you'd stop it:** run the tunnel inside IPsec or WireGuard, which encrypt and authenticate;
  filter incoming protocol 47 and 4 to the peer's address only; ask the ISP for source-address
  filtering. A GRE key is a label, not a password.

## Implementation notes

- **Linux makes tunnels, FRR routes over them.** FRR has no command to create a GRE or IP-in-IP
  interface; on FRR routers the kernel does it (`ip link add … type gre`) and FRR treats it as any
  other interface. Cisco and Juniper do both in one configuration.
- **The kernel's own tunnels.** Creating the first GRE and IP-in-IP tunnels also created `gre0`,
  `gretap0` and `tunl0` (see `ip -br link`). They catch packets for tunnels nobody configured and
  stay down; ignore them.
- **TTL.** `ttl 64` gives the outer packets a fixed TTL of their own instead of copying the inner
  packet's (`ip-link(8)`), so the ISP's hops never touch the inner TTL.
- **MTU is computed once.** Linux set 1476 and 1480 from the route to the remote endpoint when you
  created each tunnel. If the path later shrinks, set it by hand: `ip link set gre1 mtu 1400`.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-tunnels
```

## Further consideration

1. The two offices become ten, all fully meshed. How many GRE tunnels is that, what do you do when
   one office's public address changes, and why did this push the industry toward MPLS Virtual Private Networks (VPNs)?
2. You run Open Shortest Path First (OSPF) over `gre1` so the offices learn each other's LANs. Which route must OSPF never
   learn through the tunnel, and how would you make sure it doesn't?
3. GRE over IPsec costs about 70 bytes per packet. For a voice call of small packets and a backup
   job of large ones, which notices more, and what would you change for each?

## Reference

- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784): GRE: the header, Protocol Type, IP protocol 47 (Parts 1–2)
- [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890): GRE key and sequence number extensions (Part 2)
- [RFC 2003](https://www.rfc-editor.org/rfc/rfc2003): IP encapsulation within IP, protocol 4 (Part 3)
- [RFC 4459](https://www.rfc-editor.org/rfc/rfc4459): MTU and fragmentation issues with in-the-network tunneling (Part 3)
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348): VXLAN (Part 4)
- [RFC 8986](https://www.rfc-editor.org/rfc/rfc8986): SRv6 network programming (Part 4)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type gre`, `type ipip`, `local`, `remote`, `ttl` (Tasks 1 and 3)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): `ip route` and `ipv6 route` over a tunnel interface (Tasks 1–3)
- [Cisco: tunnel mode, source, destination](https://www.cisco.com/en/US/docs/ios-xml/ios/interface/command/ir-t2.html): GRE tunnel interfaces (vendor tabs)
- [Juniper: GRE tunnel key support](https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-security-devices/topics/concept/gre-key-support.html): gr-0/0/0 tunnel source and destination (vendor tabs)
