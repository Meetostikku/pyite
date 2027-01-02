# Tunnels: GRE and IP-in-IP

## Introduction

**What a tunnel is.** A tunnel puts one packet inside another. The entrance router wraps each packet in a new outer header that the network in between can route, and the exit router unwraps it. That lets private addresses, or a protocol the middle doesn't run at all, cross a transit network that knows nothing about them. This lab builds the two classic Internet Protocol (IP) tunnels: Generic Routing Encapsulation (GRE) and IP-in-IP.

**Why two formats exist.** They were written for different jobs. GRE set out to carry any network-layer protocol inside any other, so its header says which protocol is inside. IP-in-IP came out of mobility: delivering datagrams to a node that is away from its home network. The reading `routing-reading-isolation-tunnels-and-policy` tells the story of both.

**Where they came from.** GRE's first specification was Request for Comments (RFC) 1701, published in October 1994 by S. Hanks of NetSmiths and T. Li, D. Farinacci and P. Traina of cisco Systems ([RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html)). IP-in-IP followed in RFC 2003 (October 1996, C. Perkins of International Business Machines (IBM)), which says the Mobile IP working group had chosen encapsulation to deliver datagrams from a mobile node's "home network" to an agent near wherever the node currently is ([RFC 2003 §2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2)).

It also explains why a tunnel beats IP's loose source routing option for steering a packet. Source routing has unsolved security problems, routers of the time had performance problems forwarding packets with IP options, and firewalls may drop source-routed packets.

**Where this lab fits.** This is the second of the module's three labs on isolation, tunnels and policy, after `routing-vrf-lite`. It joins two offices across an Internet Service Provider (ISP) that routes only public addresses, then measures what the extra header costs and what happens when a tunnel's own route runs through itself. The next lab, `routing-pbr`, bends forwarding by policy instead.

## Before you start

This lab assumes two earlier labs:

- `routing-static`: static routes and next hops, and the rule that the longest matching prefix wins.
- `routing-ipv6-mtu`: the Maximum Transmission Unit (MTU), Path MTU Discovery (PMTUD) and fragmentation. A tunnel is one way a path's MTU shrinks.

`routing-vrf-lite` comes before this lab in the course, but nothing here depends on it.

## Scenario

Your company has two offices, west (`h1`) and east (`h2`), each with a private Local Area Network
(LAN): `192.168.1.0/24` and `192.168.2.0/24`. Between them is an Internet Service Provider (ISP),
`r2`, which carries the offices' public addresses (`10.0.1.0` and `10.0.2.1`) and refuses to know
anything about private ones. Each office router can reach the other's public address, but `h1`
can't reach `h2`.

Your job: build a tunnel between the office routers, so the offices talk as if the ISP were a
single cable. Then carry Internet Protocol version 6 (IPv6) through it, though the ISP has no IPv6 at all. Then measure what the
tunnel costs, and break it in a classic way.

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

For the wider background on Virtual Routing and Forwarding (VRF), tunnels and Policy-Based Routing (PBR), read `routing-reading-isolation-tunnels-and-policy`. This lab teaches everything it uses.

### Underlay and overlay: a network inside a network

**The problem.** The ISP routes only public addresses. It has no route for the offices' private addresses, and no IPv6 at all.

**The gist.** A **tunnel** hides each private packet inside a new packet that the ISP can route. That splits routing into two layers:

| Layer | What it is | In this lab |
|---|---|---|
| **Underlay** | the transit network that routes the outer packets between the two tunnel endpoints' public addresses | the ISP `r2`, between `10.0.1.0` and `10.0.2.1` |
| **Overlay** | the virtual point-to-point link that carries the inner packets | `gre1` and `ipip1`, carrying private IPv4 or IPv6 between the offices |

### A tunneled packet, step by step

1. The entrance endpoint looks up the inner destination IP address. The route points into a tunnel interface (`gre1` or `ipip1`).
2. It adds the outer header or headers in front of the packet. This is **encapsulation**.
3. It looks up the outer destination (`10.0.2.1`) in its underlay Routing Information Base (RIB), and sends the packet out its physical link.
4. Underlay routers forward on the outer header only.
5. The exit endpoint recognizes its own address and the tunnel's protocol number. It strips the outer header or headers (**decapsulation**), and forwards the inner packet using its normal Forwarding Information Base (FIB).

### Two tunnel formats: GRE and IP-in-IP

This lab builds two classic IPv4 tunnels.

**GRE** (RFC 2784) adds two headers in front of the packet:

- a 20-byte outer IPv4 header, with IP protocol **47**;
- a 4-byte GRE header. It holds flags, a Version (`0`), and a 16-bit **Protocol Type** that says what's inside. Protocol Type uses the standard EtherType values, the same ones an Ethernet frame uses to say what it carries: `0x0800` for IPv4, `0x86DD` for IPv6, `0x8847` for Multiprotocol Label Switching (MPLS).

The flags turn on optional fields: `C` for a checksum, and, from RFC 2890, `K` for a key and `S` for a sequence number. Each optional field adds 4 bytes. Without them GRE costs **24 bytes**, which leaves a **1476-byte** inner MTU on a 1500-byte link.

**IP-in-IP** (RFC 2003) adds only a 20-byte outer IPv4 header, with IP protocol **4**, straight in front of the inner IPv4 header. It costs **20 bytes** (a **1480-byte** inner MTU), 4 bytes less than GRE per packet. But it has no Protocol Type field, so it can carry **only IPv4**.

**No handshake, no keepalive.** Both formats are **stateless**: neither sends anything of its own. So a tunnel interface stays `UP` even when the far end has failed, unless you run a liveness protocol over it, such as Bidirectional Forwarding Detection (BFD).

```figure
type: header
title: GRE header
note: "Layout from RFC 2784 §2, with the RFC 2890 key and sequence extensions."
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
title: An IPv4 packet inside IP-in-IP, outermost header first
note: "Encapsulation from RFC 2003."
layers:
  - {name: Outer IPv4, bytes: 20, note: "protocol 4", about: "Added by the tunnel entrance; protocol 4 means another IPv4 header follows"}
  - {name: Inner IPv4, bytes: 20, note: "the original header", about: "The IPv4 header of the packet that entered the tunnel", highlight: true}
  - {name: Payload, note: "TCP, UDP or ICMP data", about: "Everything after the inner IPv4 header"}
```

<details class="deeper"><summary>Going deeper: how the egress endpoint matches a packet to a tunnel, and why tunnels look "up" when they aren't</summary>

When a protocol-47 packet arrives at `r3`, the kernel's GRE receive code has to pick which tunnel interface it belongs to. It can then hand the inner packet up as if it had arrived on that interface. It matches, most specific first:

1. Outer source = the tunnel's `remote` **and** outer destination = its `local` (and, if the tunnel has a `key`, the same key). `gre1` on `r3` matches packets from `10.0.1.0` to `10.0.2.1`.
2. Tunnels with only a `local` or only a `remote` set, which accept a wider range of peers.
3. A fallback device `gre0`, if one exists and is up. PYITE's virtual machine (VM) creates no fallback devices inside lab nodes (`net.core.fb_tunnels_only_for_init_net = 1`), so here there is none.

If nothing matches, the kernel drops the packet and sends the outer source an Internet Control Message Protocol (ICMP) "port unreachable". The inner packet never appears anywhere. No tunnel counter moves, and only a capture on the physical interface shows it arriving, with the ICMP error going back. Here a packet was sent from `r1` with a key that `r3`'s `gre1` doesn't expect, and a capture on `r3` showed:

```text
eth1  In  IP 10.0.1.0 > 10.0.2.1: GREv0, key=0x5, length 92: IP 192.0.2.1 > 192.0.2.2: ICMP echo request, id 2149, seq 1, length 64
eth1  Out IP 10.0.2.1 > 10.0.1.0: ICMP 10.0.2.1 protocol 47 port 2048 unreachable, length 120
```

That's the classic symptom of a tunnel whose two ends disagree about the addresses, for instance after one office's public address changes.

The opposite trap is the interface's state. GRE and IP-in-IP send nothing of their own, so Linux keeps `gre1` up as long as it exists and has been set up. A dead far end, or an ISP that drops protocol 47, leaves it `UP` with its routes installed, and traffic is black-holed: dropped, with nobody told. Three common fixes:

- **Run something end to end over the tunnel** that does notice: a routing protocol's hellos (Open Shortest Path First (OSPF) in FRR declares a neighbor dead after 40 seconds by default, per the [FRR OSPF docs](https://docs.frrouting.org/en/latest/ospfd.html); Border Gateway Protocol (BGP) waits for its hold time), or BFD, whose detection time is set by its configured timers.
- **GRE keepalives**, a Cisco feature outside RFC 2784 (Cisco's Internetwork Operating System (IOS) sends them). The router sends a GRE packet whose inner packet is addressed back to itself, so the far end decapsulates it and returns it. After several go missing (three by default), it brings the tunnel's line protocol down. Linux's `ip link` has no keepalive option (the ip-link(8) man page). A Linux far end decapsulates such a packet like any other and routes the inner packet onward by its destination.
- **Track the far end** with a probe, such as a ping every few seconds, and remove the static routes when it stops answering.

</details>

### Three things every tunnel must get right

These come from RFC 2003 §3.1 (the outer Time to Live, TTL) and RFC 4459 (the MTU).

1. **Two TTLs.** With a fixed outer TTL (`ttl 64`), underlay routers lower only the outer TTL, and only the two tunnel endpoints lower the inner one. So an inner `traceroute` sees the whole multi-hop ISP as a single hop. With `ttl inherit`, the inner TTL is copied into the outer one, and the underlay hops show.
2. **A smaller MTU.** The tunnel headers use up part of the 1500-byte Ethernet MTU. **Worked example:** a host sends a 1500-byte IPv4 packet with the Don't Fragment (DF) bit set toward a 1476-byte GRE tunnel. The entrance router drops it and returns an Internet Control Message Protocol (ICMP) Type 3 Code 4 message (*Fragmentation Needed*, `next-hop MTU = 1476`). That's PMTUD at work.

   The sender caches the limit for that destination. Its Transmission Control Protocol (TCP) then sends segments of at most `1476 − 40 = 1436` bytes of data (20 bytes of IPv4 header plus 20 of TCP header), whatever Maximum Segment Size (MSS) was agreed in the handshake.
3. **Reach the endpoint the normal way.** A router must always reach the remote tunnel endpoint (`10.0.2.1`) through the **underlay**, never through the tunnel itself. A route that sends the endpoint into its own tunnel causes **recursive routing**. Part 4 lets you make that mistake and watch what Linux does.

<details class="deeper"><summary>Going deeper: which inner header fields reach the outer header</summary>

Encapsulation builds a brand-new outer IPv4 header, so the tunnel entrance has to decide each field. Linux's choices, set per tunnel with `ip link`:

| Outer field | Linux default | Option | Why it matters |
|---|---|---|---|
| TTL | `inherit`: copy the inner TTL | `ttl 64`, as in this lab | Fixed: the ISP never touches the inner TTL. Inherited: a looping inner packet still dies, and traceroute sees the ISP's hops |
| Type of Service (TOS) byte, whose top 6 bits are the Differentiated Services Code Point (DSCP) | `0` (best effort) | `tos inherit` | Without inheriting, the ISP can't see the traffic's class, so voice and backups queue together in its Quality of Service (QoS) |
| DF bit | Set (`pmtudisc`) | `nopmtudisc` | On: too-big packets are refused and the sender is told. Off: the outer packet may be fragmented in the ISP, and `r3` must reassemble it |
| Explicit Congestion Notification (ECN) bits | Copied in and back out (RFC 6040) | none in `ip link` | Lets a congested ISP router mark instead of drop, and the mark survives decapsulation |
| Identification | Fresh value per packet | none | Needed only if the outer packet is fragmented |

RFC 4459 §3 compares four approaches. Three of them are choices the tunnel entrance makes for a packet too big for the tunnel:

1. Refuse it and send Fragmentation Needed (what `r1` does).
2. Fragment the *inner* packet before encapsulating (allowed only if its DF bit is clear).
3. Fragment the *outer* packet and leave the reassembly to the far endpoint.

The third is the most transparent and the most expensive. Reassembly costs `r3` memory and central processing unit (CPU) time, and a single lost fragment loses the whole packet.

</details>

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `mtu 1476` / `mtu 1480` (`ip -d link show`) | Kernel-calculated inner MTU (underlay 1500 minus 24-byte GRE or 20-byte IP-in-IP) |
| `proto GRE (47)` / `GREv0` (`tcpdump`) | Outer IPv4 protocol 47 and GRE version 0 header before the inner IPv4/IPv6 packet |
| `proto IPIP (4)` (`tcpdump`) | Outer IPv4 protocol 4 directly followed by the inner IPv4 header |
| `Frag needed and DF set (mtu = 1476)` (`ping -M do`) | ICMP Type 3 Code 4 from `r1` reporting the GRE tunnel's MTU limit |
| `dev gre1` (`ip route get 10.0.2.1`) | Which interface the route to the tunnel's own remote endpoint uses (Part 4) |
| `TX: errors / collsns` (`ip -s link show gre1`) | The tunnel's transmit error counters (Part 4) |

## Part 1 — A tunnel is just one more header

### The idea

`r2` drops anything addressed to `192.168.2.10`, because it has no route for it. But it happily
forwards a packet from `10.0.1.0` to `10.0.2.1`. So `r1` puts `h1`'s whole packet *inside* a new
packet addressed to `r3`'s public address. `r2` sees only the outside. `r3` takes the outside off
and forwards what was inside as if it had arrived on a cable from `r1`.

It's like posting a sealed envelope inside a bigger one: the postal service reads only the outer
address, and the office at the other end opens it and delivers the inner letter. That's
**encapsulation**, and the pair of routers doing it are the tunnel's **endpoints**.

**GRE** (RFC 2784) adds two headers in front of the original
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
only `10.0.x` routes (plus `172.20.20.0/24`, the lab's management network on eth0).

```show
title: Before the tunnel - the office addresses go nowhere
text: r1 has a route only for 10.0.0.0/8; r2 knows only 10.0.x routes.
tables:
  "r1: routes":
    columns: [prefix, via]
    rows: [["192.168.1.0/24", eth1 (connected)], ["10.0.0.0/8", "10.0.1.1 (r2)"]]
simulate:
  - caption: h1's traceroute probe for 192.168.2.10 reaches r1, which has no route covering it. r1 drops it and answers Destination Net Unreachable, shown as !N.
    send:
      - {from: h1, to: r1, label: "dst 192.168.2.10", color: "#c92a2a", drop: "no route"}
      - {from: r1, to: h1, label: "!N", color: "#1c7ed6", at: 0.7, pdu: {proto: ICMP Destination Unreachable, Type/Code: 3 / 0, Source IP: "192.168.1.1"}, tag: [Type/Code]}
  - caption: Even a packet r1 did forward would die at r2, the ISP, which has no office routes. But r2 happily forwards packets between the public addresses 10.0.1.0 and 10.0.2.1.
    send: [{path: [r1, r2, r3], label: "10.0.1.0 → 10.0.2.1", color: "#2b8a3e"}]
```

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
  - caption: "h1 sends an ordinary packet: source 192.168.1.10, destination 192.168.2.10. r1's route for 192.168.2.0/24 points into gre1."
    send:
      - from: h1
        to: r1
        label: "192.168.1.10 → .2.10"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}
        tag: [Destination IP]
  - caption: "r1 wraps it in a GRE header and an outer IPv4 header with source 10.0.1.0, destination 10.0.2.1 and protocol 47. r2, the ISP, reads only that outer header and forwards it to r3."
    send:
      - path: [r1, r2, r3]
        label: "GRE: 10.0.1.0 → 10.0.2.1"
        color: "#1c7ed6"
        pdu: {proto: GRE in IPv4, Outer source IP: 10.0.1.0, Outer dest IP: 10.0.2.1, Protocol: 47 (GRE), Inner: 192.168.1.10 → .2.10}
        tag: [Outer dest IP, Protocol]
  - caption: "r3 sees its own address and protocol 47, strips the outer header and the GRE header, and routes the original packet out of eth2 to h2."
    send:
      - {from: r3, to: h2, label: "192.168.1.10 → .2.10", color: "#e8590c"}
  - caption: "h2's reply makes the same trip in reverse: plain on the office links, wrapped in GRE between r3 and r1."
    send:
      - {path: [h2, r3, r2, r1, h1], label: "reply, GRE in the middle", color: "#c2255c"}
```

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 -m5 192.168.2.10
```

```bash on:r2
timeout 5 tcpdump -lnvi eth1 -c2 proto 47
```

Run the `tcpdump` on `r2`, then the ping again within five seconds. The **Ping h1 → h2 (IPv4)** and
**Traceroute h1 → h2** tests in **Tests** run the same ping and traceroute in one click.

### What happened

The capture on `r2` shows only the outer header. Step through one Echo Request to see every header it carries, hop by hop:

```show
title: GRE, header by header
text: After Task 1. One Echo Request from h1 (192.168.1.10) for h2 (192.168.2.10).
simulate:
  - caption: h1's packet reaches r1 unchanged. r1's route 192.168.2.0/24 via 10.0.100.1 points into gre1.
    send: [{from: h1, to: r1, label: "inner only", color: "#e8590c", pdu: {proto: IPv4 + ICMP Echo, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", TTL: "64"}, tag: [Destination IP, TTL]}]
  - caption: r1 lowers the inner TTL to 63, adds a GRE header (type 0x0800) and an outer IPv4 header with protocol 47, TTL 64, and the public endpoints as source and destination.
    send: [{path: [r1, r2, r3], label: "GRE", color: "#1c7ed6", pdu: {proto: Outer IPv4 + GRE, Outer src: "10.0.1.0", Outer dst: "10.0.2.1", IP protocol: 47 (GRE), Outer TTL: 64 then 63, GRE type: 0x0800 (IPv4), Inner src: "192.168.1.10", Inner dst: "192.168.2.10", Inner TTL: "63"}, tag: [Outer dst, Inner dst]}]
  - caption: r2 decrements only the outer TTL. r3 sees its own address and protocol 47, strips both headers, and routes the inner packet out eth2 with TTL 62.
    send: [{from: r3, to: h2, label: "inner, TTL 62", color: "#2b8a3e"}]
```

The ping works and the traceroute has three hops: `192.168.1.1`, `10.0.100.1`, `h2`. The ISP isn't
in it. The traceroute's probes expire inside the *inner* packet, whose TTL only the
endpoints decrement; `r2` decrements the outer TTL, which never runs out. To the offices, the
tunnel is one hop.

`r2`'s capture shows both layers: an outer `10.0.1.0 > 10.0.2.1 … proto GRE (47)`, then
`GREv0`, then the inner `192.168.1.10 > 192.168.2.10`. `r2` forwarded the packet using only the
first line. And `ip -d link show gre1` told you the tunnel's MTU before you sent anything:
`mtu 1476`. Part 3 explains that number.

```quiz
question: "Why does h1's traceroute through gre1 show three hops and never the ISP router r2?"
choices:
  - text: "r2 decrements only the outer TTL; the inner TTL that traceroute watches is lowered only by the tunnel endpoints"
    correct: true
    why: "To the inner packet the whole ISP is one hop."
  - text: "Because r2 is configured not to answer traceroute"
    why: "r2 never sees the inner probe expire, so it has nothing to answer."
  - text: "Because GRE packets have no TTL"
    why: "Both headers have a TTL; only the outer one changes inside the ISP."
```

```quiz
question: "What does r2, the ISP, need to know to forward h1's tunneled packets?"
choices:
  - text: "Only a route for the outer destination address, 10.0.2.1"
    correct: true
    why: "r2 reads only the outer header. It never needs routes for the offices."
  - text: "Routes for both offices' LANs"
    why: "That's what the tunnel avoids; r2 still has only 10.0.x routes."
  - text: "The GRE key the endpoints use"
    why: "Transit routers don't look at GRE at all, and this tunnel has no key."
```

## Part 2 — GRE carries anything

### The idea

The 4-byte GRE header is mostly one field: **Protocol Type**, the same EtherType an Ethernet frame
uses to say what it carries. `0x0800` is IPv4, `0x86DD` is IPv6
([RFC 7676 §3](https://www.rfc-editor.org/rfc/rfc7676.html#section-3)), `0x8847` is MPLS. So one GRE tunnel
can carry several protocols at once, and the network in the middle only needs to forward the
outer IPv4 packets. So a GRE tunnel is one way to carry IPv6 across an IPv4-only network.

```mermaid
block-beta
  columns 3
  a["outer IPv4<br/>protocol 47"] b["GRE<br/>type 0x86DD"] c["inner IPv6<br/>2001:db8:1::10 →<br/>2001:db8:2::10"]
```

<details class="deeper"><summary>Going deeper: GRE's optional fields</summary>

GRE has three optional fields, each turned on by a flag bit: a **checksum** over the GRE
packet (RFC 2784), and, added by RFC 2890, a 32-bit **key** that lets two endpoints run several tunnels between the same pair of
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

The **Ping h1 → h2 (IPv6)** test in **Tests** runs the same IPv6 ping.

### What happened

IPv6 works end to end. On `r2`, the outer header is still IPv4 `proto GRE (47)`, and inside
`GREv0` the next line is `IP6 … 2001:db8:1::10 > 2001:db8:2::10`. The ISP forwarded IPv6 without
knowing it. Only the endpoints needed IPv6.

```show
title: IPv6 across an IPv4-only ISP
text: After Task 2. h1 (2001:db8:1::10) pings h2 (2001:db8:2::10).
simulate:
  - caption: r1 routes 2001:db8:2::/64 via 2001:db8:0:100::1 on gre1. The GRE Protocol Type says 0x86DD, IPv6 inside; the outer header is still IPv4.
    send: [{path: [r1, r2, r3], label: "GRE, IPv6 inside", color: "#1c7ed6", pdu: {proto: Outer IPv4 + GRE, Outer src: "10.0.1.0", Outer dst: "10.0.2.1", IP protocol: 47 (GRE), GRE type: 0x86DD (IPv6), Inner src: "2001:db8:1::10", Inner dst: "2001:db8:2::10"}, new: [GRE type], tag: [GRE type, Inner dst]}]
  - caption: r2 forwards it like any IPv4 packet. Only the endpoints needed IPv6.
    send: [{from: r3, to: h2, label: "IPv6", color: "#2b8a3e"}]
```

```quiz
question: "How does r3 know whether a GRE packet carries IPv4 or IPv6?"
choices:
  - text: "From the GRE header's Protocol Type, which uses EtherType values: 0x0800 for IPv4, 0x86DD for IPv6"
    correct: true
    why: "That one field is why GRE can carry several protocols over one tunnel."
  - text: "From the outer IP protocol number"
    why: "That's 47 for any GRE packet; it says GRE, not what's inside."
  - text: "It guesses from the first byte"
    why: "GRE labels its payload explicitly."
```

```quiz
question: "The ISP has no IPv6 anywhere. Why does IPv6 still work between the offices?"
choices:
  - text: "The IPv6 packets travel inside IPv4 GRE packets, so the ISP only forwards IPv4"
    correct: true
    why: "Only the endpoints need IPv6; r2 reads just the outer IPv4 header."
  - text: "Because r2 learns IPv6 routes from the tunnel"
    why: "r2 doesn't run IPv6 at all and never sees the inner header."
  - text: "Because IPv6 can be routed over IPv4 addresses directly"
    why: "Not without encapsulation; the tunnel is what makes it possible."
```

## Part 3 — What the extra header costs

### The idea

Every link here carries 1500-byte packets, and GRE adds 24 bytes in front. So the largest inner
packet that fits is 1500 − 24 = **1476**. That's why Linux gave `gre1` an MTU of 1476.

A 1500-byte packet from `h1` doesn't fit. `r1` handles it exactly as a router facing a narrow
link would (`routing-ipv6-mtu`): with the DF bit set, it drops the packet and tells `h1` the
size that fits. TCP hosts learn from that and send smaller segments.

**IP-in-IP** (RFC 2003) is GRE without the GRE header: the outer IPv4 header says protocol 4,
"IPv4 inside", and nothing more. It saves 4 bytes and can carry only IPv4.

| Tunnel | Overhead | Inner MTU on a 1500 link | Carries |
|---|---|---|---|
| GRE | 20 + 4 = 24 bytes | 1476 | IPv4, IPv6, MPLS, Ethernet… |
| IP-in-IP | 20 bytes | 1480 | IPv4 only |

**Predict:** `ping -M do -s 1452` sends a 1480-byte packet (1452 bytes of data, 8 of ICMP, 20 of
IPv4) with DF set. Does it reach `h2` through `gre1`?

```bash on:h1
ip route flush cache
ping -c2 -W1 -M do -s 1452 192.168.2.10
```

No: `From 192.168.1.1 … Frag needed and DF set (mtu = 1476)`, then `message too long`. `h1` has
learned the tunnel's limit. `ip route flush cache` makes `h1` forget it again.

```show
title: A 1,480-byte packet doesn't fit in gre1
text: "h1 pings with -M do -s 1452: 1452 + 8 + 20 = 1,480 bytes, Don't Fragment set."
simulate:
  - caption: Wrapped in GRE it would be 1,480 + 24 = 1,504 bytes, more than r1's 1,500-byte eth2. gre1's MTU is 1476, so r1 drops it.
    send: [{from: h1, to: r1, label: "1480 bytes, DF", color: "#c92a2a", drop: "gre1 MTU 1476"}]
  - caption: r1 answers Fragmentation Needed with the tunnel's MTU, and h1 remembers it for this destination.
    send: [{from: r1, to: h1, label: Frag Needed, color: "#1c7ed6", pdu: {proto: ICMP Fragmentation Needed, Type/Code: 3 / 4, Source IP: "192.168.1.1", Next-hop MTU: "1476"}, tag: [Next-hop MTU]}]
```

<details class="deeper"><summary>Going deeper: overhead of common tunnels, and how they stack</summary>

Overhead adds up header by header. On a 1500-byte underlay:

| Encapsulation | Added bytes | Inner MTU |
|---|---|---|
| IP-in-IP (IPv4 outer) | 20 | 1480 |
| GRE | 24 | 1476 |
| GRE with key | 28 | 1472 |
| GRE over an IPv6 underlay (`ip6gre`) | 44 | 1456 |
| IPv6 in IPv4 (protocol 41, "6in4", Linux `sit`) | 20 | 1480 |
| Virtual Extensible LAN (VXLAN): IPv4 + User Datagram Protocol (UDP) + VXLAN + inner Ethernet | 50 | 1450 |
| WireGuard over IPv4 | 60 | 1440 |
| IPsec Encapsulating Security Payload (ESP), tunnel mode, with a 16-byte block cipher and a 12-byte integrity check | 58–73: 20 outer IPv4 + 8 ESP + 16 initialization vector (IV) + 2 trailer + 12 integrity check value (ICV), plus 0–15 padding | about 1427–1442 |
| Each MPLS label | 4 | MTU minus 4 per label |

GRE inside IPsec, the classic secure site-to-site setup, adds both: roughly 60 to 100 bytes, depending on the IPsec mode and cipher.

The IPsec figure varies with the cipher, because block ciphers pad the payload to their block size. That's why designers usually pick a round number well under the worst case (Cisco recommends an IP MTU of 1400 for GRE over IPsec) and clamp the TCP MSS to 1360 (1400 minus 40 bytes of IPv4 and TCP headers) at the tunnel, instead of calculating it exactly.

Two ways the number goes wrong in production: someone adds a layer (a carrier's MPLS, a second tunnel) and nobody lowers the inner MTU; or the underlay's real MTU is smaller than 1500 (Point-to-Point Protocol over Ethernet (PPPoE) broadband leaves 1492) and the tunnel was sized from the wrong figure. Small packets keep working either way, which is what makes the fault hard to spot.

</details>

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

The **Largest packet that fits: 1480 bytes, Don't Fragment** test in **Tests** sends the same
1480-byte ping.

### What happened

`ipip1` has `mtu 1480`, and the same 1480-byte ping now arrives whole. The traceroute's middle hop
is `10.0.101.1`: IPv4 takes the new tunnel. Run the `tcpdump` on `r2` again and IPv4 packets show
`proto IPIP (4)` with the inner packet straight after, 20 bytes longer than the original, while
IPv6 still shows `GREv0`.

Four bytes rarely decide anything. The real lesson is that every tunnel shrinks the path, and
tunnels stack: GRE inside IPsec inside a carrier's MPLS can eat over 100 bytes. Some tunnel routers
also rewrite TCP's MSS in passing connections, so hosts never need
the "too big" message at all (`tshoot-reading-mtu-and-pmtud` explains how).

```show
title: IP-in-IP saves the 4-byte GRE header
text: After Task 3. IPv4 office traffic uses ipip1; IPv6 stays on gre1.
simulate:
  - caption: The same 1,480-byte packet now gets only a 20-byte outer header with protocol 4. 1,500 bytes fits.
    send: [{path: [r1, r2, r3], label: "IPIP 1500 bytes", color: "#2b8a3e", pdu: {proto: Outer IPv4 (IP-in-IP), Outer src: "10.0.1.0", Outer dst: "10.0.2.1", IP protocol: 4 (IPIP), Total length: "1500", Inner dst: "192.168.2.10"}, tag: [IP protocol, Total length]}]
  - caption: IPv6 still crosses in GRE, because IP-in-IP has no field to say what's inside and can carry only IPv4.
    send: [{path: [r1, r2, r3], label: "GRE, IPv6", color: "#1c7ed6"}]
```

```quiz
question: "Why does Linux give gre1 an MTU of 1476 on a 1,500-byte path?"
choices:
  - text: "GRE adds a 20-byte outer IPv4 header and a 4-byte GRE header, so the inner packet can be at most 1,476"
    correct: true
    why: "Every tunnel shrinks the path by its overhead; IP-in-IP leaves 1,480."
  - text: "Because GRE reserves 24 bytes for a checksum"
    why: "The basic GRE header has no checksum. The 24 bytes are the two headers."
  - text: "It's a Linux default unrelated to the path"
    why: "Linux computed it from the route to the remote endpoint when the tunnel was made."
```

```quiz
question: "Why can't you move IPv6 onto ipip1 as well?"
choices:
  - text: "IP-in-IP's outer header says protocol 4, IPv4 inside, and has no field for another protocol"
    correct: true
    why: "GRE's Protocol Type is what lets one tunnel carry IPv4, IPv6 and MPLS."
  - text: "Because ipip1 has no IPv6 address"
    why: "Even with one, the encapsulation can only say IPv4 is inside."
  - text: "Because IPv6 packets are too big for ipip1"
    why: "Size isn't the issue; the format can't label IPv6."
```

## Part 4 — Recursive routing, and what overlays learned

### The idea

A tunnel only works while the route to its **remote endpoint** goes the normal way, over the ISP.
If that route ever points into the tunnel itself, the router wraps a packet and looks up the outer
destination. It finds the tunnel again, and wraps it again… That's **recursive routing**, and the tunnel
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

```show
title: The tunnel routes into itself
text: A colleague adds 10.0.2.0/24 via 10.0.100.1 (gre1) on r1.
tables:
  "r1: route for 10.0.2.1":
    columns: [prefix, via]
    rows: [["10.0.0.0/8", "eth2 toward r2"]]
simulate:
  - caption: The /24 is longer than the ISP's /8, so longest match now sends the tunnel's own destination 10.0.2.1 into gre1.
    tables: {"r1: route for 10.0.2.1": {set: [["10.0.2.0/24", "gre1 (loop)"]]}}
  - caption: An IPv6 packet enters gre1. r1 wraps it, looks up the outer destination 10.0.2.1, finds gre1 again, and would wrap it again for ever. Linux catches the loop, counts a collision and drops the packet.
    send: [{from: h1, to: r1, label: "IPv6 for h2", color: "#c92a2a", drop: "recursive routing"}]
    ports: {r1:eth2: {text: "gre1 errors rising", tone: bad}}
  - caption: Removing the /24 puts 10.0.2.1 back on the ISP route, and the tunnel works again.
    tables: {"r1: route for 10.0.2.1": {set: [["10.0.0.0/8", "eth2 toward r2"]], del: ["10.0.2.0/24"]}}
    ports: {r1:eth2: null}
    send: [{path: [r1, r2, r3], label: "GRE", color: "#2b8a3e"}]
```

```show
title: The loop in r1's tables
text: Step through r1's route for the tunnel's far end, and gre1's counters, before, during and after the /24.
simplifies: "Two fields of each route and four of gre1's counters; ip's other counters are left out."
scene:
  type: table
  refs: {"r1: route for 10.0.2.1": {out of: "r1: tunnels"}}
  from: "routing-tunnels after Task 2, show ip route, ip route get and ip -s link on r1 (FRR 10.4)"
tables:
  "r1: route for 10.0.2.1":
    columns: [prefix, via, out of]
    rows: [["10.0.0.0/8", "10.0.1.1 (r2, the ISP)", eth2]]
  "r1: tunnels":
    columns: [tunnel, far end, TX errors, collsns]
    rows: [[gre1, "10.0.2.1", "0", "0"]]
simulate:
  - caption: "gre1's far end is 10.0.2.1. r1 reaches it by the ISP's 10.0.0.0/8, out of eth2. The tunnel's own packets go the normal way."
    mark: {"r1: route for 10.0.2.1": {"10.0.0.0/8": ok}}
  - caption: "The colleague's 10.0.2.0/24 via 10.0.100.1 is longer than the /8, so it wins for 10.0.2.1. ip route get 10.0.2.1 now says dev gre1: the far end is reached through the tunnel itself."
    tables: {"r1: route for 10.0.2.1": {set: [["10.0.2.0/24", "10.0.100.1 (gre1's far side)", gre1]]}}
    mark: {"r1: route for 10.0.2.1": {"10.0.2.0/24": bad}}
  - caption: "r1's two IPv6 pings get no answer. Linux catches the loop and drops each packet: gre1's TX errors and collsns both go to 2. Nothing was received."
    tables: {"r1: tunnels": {set: [[gre1, "10.0.2.1", "2", "2"]]}}
    mark: {"r1: tunnels": {gre1: {TX errors: bad, collsns: bad}}}
  - caption: "Removing the /24 puts 10.0.2.1 back on the /8, out of eth2. The next two pings get replies; the counters keep the 2 they had."
    tables: {"r1: route for 10.0.2.1": {del: ["10.0.2.0/24"]}}
    mark: {"r1: route for 10.0.2.1": {"10.0.0.0/8": ok}}
```

```quiz
question: "Why did adding 10.0.2.0/24 via gre1 break the tunnel, even though the ISP route 10.0.0.0/8 still existed?"
choices:
  - text: "Longest prefix match chose the /24, so the tunnel's own destination 10.0.2.1 resolved through the tunnel"
    correct: true
    why: "The /8 was still there but lost to the more specific route. Pin endpoints with a host route or filter them."
  - text: "Because two routes for 10.0.2.1 load-shared"
    why: "Different prefix lengths never share; the /24 simply wins."
  - text: "Because r2 dropped the outer packets"
    why: "They never reached r2; r1 dropped them when it detected the loop."
```

```quiz
question: "Virtual Extensible LAN (VXLAN) and Segment Routing over IPv6 (SRv6) overlays inherit which lessons from this lab?"
choices:
  - text: "Extra headers shrink the MTU, endpoints must be reachable outside the overlay, and the middle can't see inside"
    correct: true
    why: "Only the outer headers change; the tunnel problems stay the same."
  - text: "None: modern overlays have no MTU cost"
    why: "VXLAN adds 50 bytes of outer headers; the MTU problem is bigger, not gone."
  - text: "They need GRE underneath"
    why: "VXLAN uses UDP and SRv6 uses IPv6; neither needs GRE."
```

<details class="deeper"><summary>Going deeper: what Linux does with a recursive tunnel, and how routing protocols cause it</summary>

When `r1` encapsulates a packet for `gre1`, the GRE code looks up the outer destination, `10.0.2.1`. If that route's egress interface is `gre1` itself, the kernel spots the loop at once: it counts the packet in the tunnel's `collsns` (collisions) and `TX errors` counters and drops it. The counter name is borrowed, not meaningful: GRE has no collisions. A loop through two tunnels (A's endpoint routed into B, B's into A) isn't caught by that check; it is cut off by the kernel's per-CPU limit on nested transmissions, which drops packets after a handful of nesting levels.

On Cisco IOS the same situation logs `%TUN-5-RECURDOWN: Tunnel0 temporarily disabled due to recursive routing` and shuts the tunnel down for a while, then retries, so the tunnel flaps.

With a routing protocol over the tunnel, the loop builds itself. Suppose OSPF runs over `gre1` and the east office advertises its public `/31`. `r1` now hears `10.0.2.0/31` two ways: over the ISP (as part of a static `10.0.0.0/8`) and over `gre1` (a more-specific `/31`). Longest-prefix match picks the tunnel route, the tunnel breaks, OSPF's hellos stop, the route is withdrawn, the tunnel recovers, OSPF comes back, and the cycle can repeat. Cisco documents this pattern as a cause of neighbors flapping over a GRE tunnel.

The fixes are the ones in the rule above: never advertise the endpoint addresses into the overlay's routing protocol (filter them out), or pin each endpoint with a host route the overlay can't beat.

</details>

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
LAN across a routed network (`dc-evpn-vxlan-l2`). Segment Routing over IPv6 (SRv6) puts a list of waypoints in the outer IPv6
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
  interface. On FRR routers the kernel does it (`ip link add … type gre`), and FRR treats it as any
  other interface. Cisco and Juniper do both in one configuration.
- **The kernel's own tunnels.** Loading the GRE and IP-in-IP modules makes the kernel create
  fallback devices (`gre0`, `gretap0`, `erspan0`, `tunl0`). PYITE's virtual machine (VM) keeps them out of lab nodes
  with `net.core.fb_tunnels_only_for_init_net = 1`, so `ip -br link` on `r1` lists only `lo`,
  `gre1`, `ipip1` and the `eth` interfaces. On a Linux host with the default `0` you'd see them in
  every namespace, down; ignore them.
- **TTL.** `ttl 64` gives the outer packets a fixed TTL of their own instead of copying the inner
  packet's (`ip-link(8)`), so the ISP's hops never touch the inner TTL.
- **MTU is computed once.** Linux set 1476 and 1480 from the route to the remote endpoint when you
  created each tunnel. If the path later shrinks, set it by hand: `ip link set gre1 mtu 1400`.

## Summary

- A tunnel hides a private packet inside a new packet that the network in the middle can route. The ISP forwards on the outer header only and needs no route for the offices.
- GRE adds 24 bytes, a 20-byte outer IPv4 header and a 4-byte GRE header, which leaves a 1476-byte inner MTU on a 1500-byte link.
- GRE's Protocol Type field says what is inside, so one tunnel can carry several protocols. You proved it by sending IPv6 between the offices through an ISP that has only IPv4.
- IP-in-IP adds only 20 bytes and leaves 1480, but it can carry only IPv4. You sent the same 1480-byte ping through both tunnels: the GRE tunnel refused it, and the IP-in-IP tunnel carried it whole.
- With a fixed outer TTL, only the two endpoints lower the inner TTL, so a traceroute between the offices shows the whole ISP as one hop.
- GRE and IP-in-IP send nothing of their own, so a tunnel interface stays up even when the far end has failed.
- A tunnel's far end must be reached through the underlay. You routed it into its own tunnel, and Linux caught the loop, counted a collision and dropped every packet.
- GRE and IP-in-IP neither encrypt nor prove where a packet came from, and a GRE key is a label, not a password.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | the transit network that routes the outer packets between the two tunnel endpoints | Underlay and overlay: a network inside a network |
| Overlay | the virtual point-to-point link that carries the inner packets | Underlay and overlay: a network inside a network |
| Encapsulation | adding the outer header or headers in front of a packet | A tunneled packet, step by step |
| Decapsulation | stripping the outer header or headers at the exit endpoint | A tunneled packet, step by step |
| Tunnel endpoints | the pair of routers that wrap and unwrap the packets | Part 1 — A tunnel is just one more header |
| Generic Routing Encapsulation (GRE) | the tunnel format with a 4-byte header that says what is inside; IP protocol 47 | Two tunnel formats: GRE and IP-in-IP |
| Protocol Type | the 16-bit GRE field that names the inner protocol with an EtherType value | Two tunnel formats: GRE and IP-in-IP |
| IP-in-IP | the tunnel format that adds only an outer IPv4 header, IP protocol 4, and carries only IPv4 | Two tunnel formats: GRE and IP-in-IP |
| Fragmentation Needed | the ICMP message that reports a packet too big for the tunnel and the MTU that fits | Three things every tunnel must get right |
| Recursive routing | a route that sends the tunnel's own endpoint into the tunnel | Three things every tunnel must get right |
| Virtual Extensible LAN (VXLAN) | an overlay that wraps whole Ethernet frames, so a LAN can stretch across a routed network | From tunnels to overlays |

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

- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html): GRE: the header, Protocol Type, IP protocol 47 (Parts 1–2)
- [RFC 7676 §3](https://www.rfc-editor.org/rfc/rfc7676.html#section-3): IPv6 as GRE payload, Protocol Type `0x86DD` (Part 2)
- [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890.html): GRE key and sequence number extensions (Part 2)
- [RFC 2003](https://www.rfc-editor.org/rfc/rfc2003.html): IP encapsulation within IP, protocol 4 (Concepts, Part 3); [§3.1](https://www.rfc-editor.org/rfc/rfc2003.html#section-3.1): the outer TTL (Concepts, header-fields fold)
- [RFC 4459](https://www.rfc-editor.org/rfc/rfc4459.html): MTU and fragmentation issues with in-the-network tunneling (Concepts, Part 3); [§3](https://www.rfc-editor.org/rfc/rfc4459.html#section-3): the tunnel MTU approaches (header-fields fold)
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html): VXLAN (Part 4)
- [RFC 8986](https://www.rfc-editor.org/rfc/rfc8986.html): SRv6 network programming (Part 4)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type gre`, `type ipip`, `local`, `remote`, `ttl` (Tasks 1 and 3); with [ip-tunnel(8)](https://man7.org/linux/man-pages/man8/ip-tunnel.8.html): TTL default `inherit`, TOS default `00`, `pmtudisc` on by default (header-fields fold)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): `ip route` and `ipv6 route` over a tunnel interface (Tasks 1–3)
- [Cisco: tunnel mode, source, destination](https://www.cisco.com/en/US/docs/ios-xml/ios/interface/command/ir-t2.html): GRE tunnel interfaces (vendor tabs)
- [Juniper: GRE tunnel key support](https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-security-devices/topics/concept/gre-key-support.html): gr-0/0/0 tunnel source and destination (vendor tabs)
- [RFC 6040](https://www.rfc-editor.org/rfc/rfc6040.html): tunneling of ECN (header-fields fold)
- [Linux source, `net/ipv4/ip_gre.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/ip_gre.c): `gre_rcv` sends ICMP port unreachable when no tunnel takes a GRE packet (matching fold); [kernel docs, /proc/sys/net](https://docs.kernel.org/admin-guide/sysctl/net.html): `fb_tunnels_only_for_init_net` (0: fallback tunnels in every namespace, 1: only the initial one, 2: none) (matching fold, implementation notes)
- [Linux source, `net/ipv4/ip_tunnel.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/ip_tunnel.c): tunnel lookup order (exact, remote only, local only, key only, fallback device if up) and the recursion check that counts `collisions` and drops (matching and recursion folds); [`include/linux/netdevice.h`](https://github.com/torvalds/linux/blob/master/include/linux/netdevice.h): `XMIT_RECURSION_LIMIT`
- [Cisco: How GRE Keepalives Work](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/63760-gre-keepalives-63760.html): keepalive packet built back to the sender, 10 s and 3 retries by default (tunnel-state fold)
- [Cisco: %TUN-5-RECURDOWN and flapping neighbors over a GRE tunnel](https://www.cisco.com/c/en/us/support/docs/ip/enhanced-interior-gateway-routing-protocol-eigrp/22327-gre-flap.html): recursive routing shuts the tunnel down for a while (recursion fold)
- [Cisco: Resolve IP fragmentation, MTU, MSS and PMTUD issues with GRE and IPsec](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/25885-pmtud-ipfrag.html): GRE adds 24 bytes; recommended IP MTU 1400 for GRE + IPsec (overhead fold)
- [RFC 4303 §2](https://www.rfc-editor.org/rfc/rfc4303.html#section-2): ESP header, IV, padding and integrity check (overhead fold)
- S. Hanks, T. Li, D. Farinacci and P. Traina, [RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html), October 1994: the first GRE specification, its authors and companies (Introduction)
- C. Perkins, [RFC 2003 §2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2), October 1996: Mobile IP as the motivation for IP-in-IP, and why encapsulation is preferred to loose source routing (Introduction)
- [FRR: OSPF](https://docs.frrouting.org/en/latest/ospfd.html): default dead interval of 40 seconds (tunnel-state fold)
- [WireGuard protocol](https://www.wireguard.com/protocol/): the 16-byte transport data header, the 16-byte authentication tag and padding to a multiple of 16 bytes, which with UDP and IPv4 give the 60-byte overhead (overhead fold)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): each MPLS label stack entry is 4 octets (overhead fold)
- [RFC 2516 §7](https://www.rfc-editor.org/rfc/rfc2516.html#section-7): the PPP MTU over PPPoE must not exceed 1492 (overhead fold)
