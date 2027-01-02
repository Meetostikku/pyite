# IPv4 addressing, subnetting and ARP

## Introduction

**What this lesson is about.** Before a host can send a single IPv4 packet, it has to answer two questions:

1. *Is the destination on my own subnet, or behind a router?*
2. *What hardware address do I put on the Ethernet frame?*

This lesson covers the whole mechanism behind both answers:

- prefixes and subnetting by hand;
- how a host decides between "near" and "far";
- what a Media Access Control (MAC) address is made of;
- the Address Resolution Protocol (ARP), which finds a MAC address, and its cache.

**Where it came from.** Both answers have a history, and each story is told where its mechanism is.
How fixed address classes gave way to subnets and to Classless Inter-Domain Routing (CIDR) is in the
"Going deeper" fold of the first section. How David Plummer's RFC 826 settled the hardware-address
question in 1982 is in "Address Resolution Protocol (ARP)".

**Where this lesson fits.** The module's first lesson, `basics-primer`, introduced the near-or-far
test and ARP as two of the jobs a host does. This reading explains both in full. Its labs are
`basics-ipv4-addressing` and `basics-ethernet-arp`, and it follows
`basics-reading-headers-encapsulation`.

## Before you start

This lesson builds on the start-here lessons and on Network basics, the lesson that opens this module. It assumes:

- **Binary:** you can read an 8-bit binary number as a decimal from 0 to 255, and the other way round.
- **Layers:** an Internet Protocol (IP) packet travels inside an Ethernet frame.
- **Devices:** a switch joins the hosts of one local area network (LAN), and a router joins different networks.

## IPv4 addresses, prefixes and masks

An Internet Protocol version 4 (IPv4) address is a 32-bit number. It is written as four 8-bit
**octets** in decimal (`0` to `255`), separated by dots. Every address has two parts:

- a **network prefix** on the left, which identifies the subnet;
- a **host identifier** on the right, which identifies one interface on that subnet.

Where does one part end and the other begin? Under Classless Inter-Domain Routing (CIDR), the
boundary can sit at any bit from `/0` to `/32`. CIDR is defined in Request for Comments (RFC) 4632,
one of the numbered documents that define Internet protocols. The **prefix length** (such as `/26`)
counts how many leading bits belong to the network. Written as a **subnet mask**, those same bits
are `1`s, followed by `0`s for the host bits.

```play
zoom: next
say: >-
  An IPv4 address is a 32-bit number. It's written as four 8-bit pieces called octets, each a decimal number
  from 0 to 255, separated by dots. Here is one: 192.168.30.70/26. Every address has two parts. On the left is
  the network prefix, which identifies the subnet. On the right is the host identifier, which identifies one
  interface on that subnet. Where does one part end and the other begin? Under Classless Inter-Domain Routing,
  CIDR for short, the boundary can sit at any bit from slash 0 to slash 32. The number after the slash, the
  prefix length, counts how many leading bits belong to the network. Here it's 26, so 26 network bits and 6
  host bits.
mark: [(none), (none), 192.168.30.70/26, [Network prefix, Host], Network prefix, Host, (none), ~, Network prefix, [Network prefix, Host]]
```

```figure
type: address
title: 192.168.30.70/26, bit by bit
address: 192.168.30.70/26
binary: true
parts:
  - {name: Network prefix, bits: 26, about: "identifies the subnet"}
  - {name: Host, bits: 6, about: "identifies one interface on that subnet"}
```

To find the **network address** of any host, the operating system performs a **bitwise AND** of the
IP address and the subnet mask. It keeps every bit where the mask is `1` and zeroes every bit where
the mask is `0`:

```play
zoom: next
say: >-
  Written as a subnet mask, those same 26 bits are ones, followed by zeros for the 6 host bits: for slash 26,
  that's 255.255.255.192. To find the network address of any host, the operating system performs a bitwise
  AND of the address and the mask. It keeps every bit where the mask is one, and zeroes every bit where the mask is zero. Here the first
  26 bits of 192.168.30.70 survive and the last 6 become zero, which gives the network address,
  192.168.30.64. Set those 6 host bits to all ones instead, and you get 192.168.30.127, the broadcast address.
  In every ordinary subnet, these two addresses are reserved. The all-zeros host address names the network
  itself. The all-ones host address is the directed broadcast, meaning every host on this subnet. Everything in
  between is usable.
mark: ["Mask (/26):", ["IP address:", "Mask (/26):"], ~, ["Bitwise AND:", "(network)"], ["All-1s host:", "(broadcast)"], ["(network)", "(broadcast)"], "(network)", "(broadcast)", (none)]
```

```text
IP address:   192.168.30.70   = 11000000.10101000.00011110.01|000110
Mask (/26):   255.255.255.192 = 11111111.11111111.11111111.11|000000
---------------------------------------------------------------------
Bitwise AND:  192.168.30.64   = 11000000.10101000.00011110.01|000000  (network)
All-1s host:  192.168.30.127  = 11000000.10101000.00011110.01|111111  (broadcast)
```

In every ordinary subnet, two addresses are reserved:

- the all-zeros host address names the **network** itself;
- the all-ones host address is the **directed broadcast** address ("every host on this subnet").

Everything in between is usable. Take a prefix length $p$: the subnet has $h = 32 - p$ host bits.
It holds $2^h$ total addresses and $2^h - 2$ usable host addresses.

```play
zoom: next
say: >-
  How many addresses does a subnet hold? Take the prefix length, p. The subnet has 32 minus p host bits,
  called h. It holds 2 to the power h addresses in total, and 2 to the power h, minus 2, usable host
  addresses, because the network and broadcast addresses are reserved. A slash 24, the standard office LAN,
  has 8 host bits: 256 addresses, 254 of them usable. A slash 26 has 6 host bits: 64 addresses, 62 usable,
  enough for a small office or floor. A slash 30, the classic router-to-router link, has just 4 addresses,
  and 2 usable.
mark: [(none), Prefix, (none), ~, ["/24", "8", "256", "254", Standard office local area network (LAN)], ["/26", "6", "64", "62", Small office or floor], ["/30", "255.255.255.252", Classic router-to-router link]]
```

| Prefix | Dotted mask | Host bits ($h$) | Block size ($2^h$) | Usable hosts ($2^h - 2$) | Example use |
|---|---|---|---|---|---|
| `/24` | `255.255.255.0` | 8 | 256 | 254 | Standard office local area network (LAN) |
| `/25` | `255.255.255.128` | 7 | 128 | 126 | Medium LAN |
| `/26` | `255.255.255.192` | 6 | 64 | 62 | Small office or floor |
| `/27` | `255.255.255.224` | 5 | 32 | 30 | Server or management Virtual LAN (VLAN) |
| `/28` | `255.255.255.240` | 4 | 16 | 14 | Small Demilitarized Zone (DMZ) |
| `/30` | `255.255.255.252` | 2 | 4 | 2 | Classic router-to-router link |
| `/31` | `255.255.255.254` | 1 | 2 | 2 (RFC 3021) | Modern point-to-point router link |
| `/32` | `255.255.255.255` | 0 | 1 | 1 | Host route or router loopback |

```play
zoom: same
think: 4
wait: 1
say: >-
  Now look at the slash 31 row. It has 1 host bit, so just 2 addresses. Take away the network and broadcast
  addresses, and you'd expect none left to use. Yet the table says 2 usable. Why?
mark: ["/31", ~, ~, "2 (RFC 3021)", ~]
```

```play
zoom: same
say: >-
  A point-to-point link joins exactly two routers. There's no multi-access LAN, so there's no need for a
  subnet broadcast address. So RFC 3021 lets both addresses, for example 10.0.0.0 and 10.0.0.1, be assigned
  to the two ends. That cuts the addresses spent on router links in half. At the far end of the table, a
  slash 32 has a single address, used for a host route or a router loopback.
mark: [Modern point-to-point router link, ~, "2 (RFC 3021)", ["/30", "/31"], ["/32", Host route or router loopback]]
```

Why does a `/31` have 2 usable addresses instead of 0? A point-to-point link joins exactly two
routers. There is no multi-access LAN, so there is no need for a subnet broadcast address. RFC 3021
therefore lets both addresses (for example `10.0.0.0` and `10.0.0.1`) be assigned to the two ends.
That cuts the addresses spent on router links in half.

```quiz
question: "Why can both addresses of a /31 go to interfaces when a /30 loses two of its four?"
choices:
  - text: "A point-to-point link has only two ends and no LAN to broadcast to, so RFC 3021 drops the network and broadcast addresses"
    correct: true
    why: "With exactly two interfaces, a broadcast address has no job. Using both addresses halves the address space spent on router links."
  - text: "A /31 has 4 addresses, the same as a /30"
    why: "A /31 has 1 host bit, so only 2 addresses."
  - text: "Routers don't use network addresses at all"
    why: "Routers name every subnet by its network address in their routing tables; /31 is just a special case with none reserved."
```

<details class="deeper"><summary>Going deeper: where subnets and CIDR came from</summary>

The first Internet addresses had two levels: a network number, and a host on that network. Each
network was a black box to which hosts were attached. By the mid-1980s, organizations such as
campuses needed more than one LAN cable: they mixed technologies, hit
limits on cable length and host count, or split busy groups of hosts apart.

RFC 950, by J. Mogul
(Stanford) and J. Postel (Information Sciences Institute), August 1985, lists their three choices ([RFC 950
§1](https://www.rfc-editor.org/rfc/rfc950.html)):

1. **A separate network number for every cable.** No new protocol needed, but Internet routing
   tables would grow a lot, carrying local detail nobody outside could use.
2. **One network number, with bridges hiding the cables.** Bridges would answer ARP (the address lookup explained later in this lesson) for hosts on
   other LANs. That fails for LAN technologies without ARP or broadcast, and the bridges' broadcast load and
   caches grow with the number of LANs and hosts.
3. **One network number, split into subnets.** This changes IP, but the changes are small, and
   hosts on networks without subnets are unaffected. RFC 950 standardized this, with an address
   mask, today's subnet mask, to show where the split falls.

Classes survived between organizations until CIDR. The Internet Engineering Task Force (IETF)'s
Routing and Addressing group, formed in November 1991, found class B space running out (class
C too small for a mid-sized organization, class B too large), and routing tables outgrowing routers
([RFC 4632 §2](https://www.rfc-editor.org/rfc/rfc4632.html#section-2)).

CIDR, published as RFC 1519 in
September 1993, replaced the classes with prefixes of any length, assigned along provider lines so
they could be aggregated. It was meant to last three to five years, and it has far outlasted that
([RFC 4632 §3](https://www.rfc-editor.org/rfc/rfc4632.html#section-3)).

</details>

### Subnetting by hand: the four-step method

Suppose you are given `172.16.4.140/26` and asked for its subnet, broadcast and usable range:

1. **Find the block size:** $32 - 26 = 6$ host bits, so $2^6 = 64$ addresses per block.
2. **List block boundaries** in the interesting octet (the fourth octet for `/24`–`/32`): `.0`, `.64`,
   `.128`, `.192`.
3. **Locate the address:** `140` falls between `128` and `192`, so the network address is
   `172.16.4.128/26`.
4. **Find broadcast and usable range:** The broadcast is one less than the next block (`192 − 1 =
   191`), so `172.16.4.191`. Usable hosts run from `172.16.4.129` through `172.16.4.190`.

```play
show: next
say: >-
  Now subnet by hand. Suppose you're given 172.16.4.140/26, and asked for its subnet, broadcast and usable
  range. Step one, find the block size: 32 minus 26 is 6 host bits, so 2 to the
  sixth, 64 addresses per block. Step two, list the block boundaries in the interesting octet, here the
  fourth: 0, 64, 128 and 192. Step three, locate the address: 140 falls between 128 and 192, so the network
  address is 172.16.4.128/26. Step four, the broadcast is one less than the next block, 192 minus 1, which is
  191: so 172.16.4.191. Usable hosts run from 172.16.4.129 through 172.16.4.190.
card: [0, ~, 1, 2, 3, 4, ~]
mark: [(none), 172.16.4.140/26, ~, ~, ~, ~, ~]
```

```show
title: The four-step method on 172.16.4.140/26
text: A router has an interface in 172.16.4.128/26. Work out the subnet that a host at .140 belongs to, then check it with ipcalc.
simplifies: Fourth octet only, because a /26 leaves the first three whole.
scene:
  - type: table
    from: "python3 3.12 ipaddress on pyite/host: 172.16.4.140/26"
  - {type: terminal, host: "user@host", from: "pyite/host, BusyBox ipcalc"}
tables:
  "172.16.4.140/26":
    columns: [step, result]
    rows: []
simulate:
  - caption: "Step 1: 32 − 26 = 6 host bits, so blocks of 2⁶ = 64."
    tables: {"172.16.4.140/26": {set: [[block size, "64"]]}}
  - caption: "Step 2: the blocks in the fourth octet start at .0, .64, .128 and .192."
    tables: {"172.16.4.140/26": {set: [[boundaries, ".0 .64 .128 .192"]]}}
  - caption: "Step 3: 140 lies between 128 and 192, so the network is 172.16.4.128/26."
    tables: {"172.16.4.140/26": {set: [[network, 172.16.4.128/26]]}}
    mark: {"172.16.4.140/26": {network: ok}}
  - caption: "Step 4: the broadcast is one below the next block, .191. Usable addresses run .129 to .190."
    tables: {"172.16.4.140/26": {set: [[broadcast, 172.16.4.191], [usable, .129 to .190]]}}
    mark: {"172.16.4.140/26": {broadcast: ok, usable: ok}}
  - caption: ipcalc gives the same network and broadcast.
    run:
      cmd: ipcalc -nbm 172.16.4.140/26
      out: |
        NETMASK=255.255.255.192
        BROADCAST=172.16.4.191
        NETWORK=172.16.4.128
      hl: {"BROADCAST=172.16.4.191": ok, "NETWORK=172.16.4.128": ok}
```

```quiz
question: "What is the broadcast address of 172.16.4.140/26?"
choices:
  - text: "172.16.4.191"
    correct: true
    why: "140 is in the block .128–.191; the broadcast is the block's last address, every host bit 1."
  - text: "172.16.4.255"
    why: "That's the broadcast of the /24. A /26 is a quarter of it."
  - text: "172.16.4.192"
    why: ".192 starts the next block; it's that subnet's network address."
```

Sometimes you carve several subnets of different sizes from one block. This is **Variable-Length
Subnet Masking (VLSM)**. Allocate the **largest** subnet first. Every subnet must start on a
multiple of its own block size. Placing large blocks first guarantees they align cleanly, without
leaving fragmented gaps.

```play
zoom: next
say: >-
  Sometimes you carve several subnets of different sizes from one block. That's called Variable-Length Subnet
  Masking, or VLSM. The rule is to allocate the largest subnet first. Every subnet must start on a multiple of
  its own block size. Placing the large blocks first guarantees they align cleanly, without leaving fragmented
  gaps.
mark: [(none), (none), Allocate the largest subnet first, Every subnet starts on a multiple of its own block size, "Large blocks align cleanly, without fragmented gaps"]
```

```mermaid
flowchart LR
  A["Allocate the largest subnet first"] --> B["Every subnet starts on a multiple of its own block size"] --> C["Large blocks align cleanly, without fragmented gaps"]
```

#### Worked example: five subnets from one /24

Take the block 172.16.4.0/24. It holds 256 addresses, and it contains the address from the four-step
method. Suppose you have to fit five networks into it, with these needs:

- a medium LAN with 100 hosts;
- a small office floor with 50 hosts;
- a server VLAN with 25 hosts;
- a small DMZ with 10 hosts;
- a router-to-router link with 2 addresses.

**First, choose the prefixes.** For each network, take the smallest block whose usable count,
$2^h - 2$, covers the need:

| Network | Hosts needed | One size too small | Prefix chosen | Block size |
|---|---|---|---|---|
| Medium LAN | 100 | /26: 64 − 2 = 62 | /25: 128 − 2 = 126 | 128 |
| Office floor | 50 | /27: 32 − 2 = 30 | /26: 64 − 2 = 62 | 64 |
| Server VLAN | 25 | /28: 16 − 2 = 14 | /27: 32 − 2 = 30 | 32 |
| DMZ | 10 | /29: 8 − 2 = 6 | /28: 16 − 2 = 14 | 16 |
| Router link | 2 | none: 2 is the smallest need | /30: 4 − 2 = 2 | 4 |

The router link could also be a /31, as explained above. This example uses the classic /30.

**Then place the blocks, largest first.** Each one starts where the previous one ended. The third
column checks that the start is a multiple of the block's own size:

| Network | Starts at | Multiple of its size? | Subnet | Usable hosts | Broadcast |
|---|---|---|---|---|---|
| Medium LAN | 0 | 0 × 128 = 0 | 172.16.4.0/25 | .1 to .126 | .127 |
| Office floor | 0 + 128 = 128 | 2 × 64 = 128 | 172.16.4.128/26 | .129 to .190 | .191 |
| Server VLAN | 128 + 64 = 192 | 6 × 32 = 192 | 172.16.4.192/27 | .193 to .222 | .223 |
| DMZ | 192 + 32 = 224 | 14 × 16 = 224 | 172.16.4.224/28 | .225 to .238 | .239 |
| Router link | 224 + 16 = 240 | 60 × 4 = 240 | 172.16.4.240/30 | .241 and .242 | .243 |

The office floor got the subnet you worked out with the four-step method: 172.16.4.140 is one of its
hosts.

**Check the total.** The five blocks use 128 + 64 + 32 + 16 + 4 = 244 addresses. That leaves
256 − 244 = 12, from .244 to .255. They are enough for one more /30 at .244 (61 × 4 = 244) and one
/29 at .248 (31 × 8 = 248).

**Why largest first?** Suppose you placed the DMZ first, at .0 to .15. The /25 couldn't follow it at
.16, because 16 isn't a multiple of 128. It would have to start at .128. The 112 addresses from .16
to .127 would be left as a gap that no /25 fits, and that only smaller blocks can fill.

Sources: CIDR allows a prefix for any block whose size is a power of two ([RFC 4632
§3.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-3.1)). [RFC
1878](https://www.rfc-editor.org/rfc/rfc1878.html), Table 1-2, lists the host range and broadcast
address of the subnets of a /24, so you can check the first four rows there. For /30 it prints only
the first few and last few subnets.

### Private vs public addresses

Some address blocks are set aside for special jobs:

```play
zoom: next
say: >-
  Some address blocks are set aside for special jobs. Three private blocks, 10.0.0.0/8, 172.16.0.0/12 and
  192.168.0.0/16, are defined in RFC 1918. Anyone can reuse them inside an office or home without
  coordinating with a registry, and Internet routers refuse to carry them. Three more blocks, defined in RFC
  5737, are kept for documentation examples. And 169.254.0.0/16 is link-local, defined in RFC 3927: it's used
  when automatic addressing fails.
mark: [(none), ["10.0.0.0/8, 172.16.0.0/12 (172.16.0.0–172.31.255.255), 192.168.0.0/16", "RFC 1918"], "Private internal networks. Anyone can reuse them inside an office or home without coordinating with a registry, and Internet routers refuse to carry them.", ["192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24", "RFC 5737", Documentation examples], ["169.254.0.0/16", "RFC 3927", "Link-local: used when automatic addressing fails"]]
```

| Block | Defined in | Use |
|---|---|---|
| `10.0.0.0/8`, `172.16.0.0/12` (`172.16.0.0`–`172.31.255.255`), `192.168.0.0/16` | RFC 1918 | Private internal networks. Anyone can reuse them inside an office or home without coordinating with a registry, and Internet routers refuse to carry them. |
| `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` | RFC 5737 | Documentation examples |
| `169.254.0.0/16` | RFC 3927 | Link-local: used when automatic addressing fails |

Private space has a cost, which RFC 1918 names in its introduction: an organization that moves hosts
and networks between private and public addresses has to renumber them, which can be expensive ([RFC
1918 §1](https://www.rfc-editor.org/rfc/rfc1918.html#section-1)).

## Near or far: how a host routes a packet

Every host keeps a small routing table (RFC 1122 §3.3.1): a list of destination networks and where
to send packets for each. Two settings fill it:

- Configuring an IP address and prefix on an interface automatically installs a **connected**
  (on-link) route for that subnet.
- Configuring a **default gateway** installs a `0.0.0.0/0` catch-all route. It points at a router
  on that same subnet.

When the host sends a packet, it looks up the destination IP using **longest-prefix match**: of all
the routes that match, the one with the longest prefix wins. The route gives the **next hop**: the
destination itself if it's near, or the gateway if it's far.

Either way, the host then needs the next hop's MAC address, and it gets it with ARP. It broadcasts a
question on its own LAN, "who has this IP address?", and the owner answers with its MAC. A broadcast
never crosses a router, so ARP only works for addresses on the host's own LAN. That is all you need
for this Part. The section "Address Resolution Protocol (ARP)" below explains the exchange in full.

```play
zoom: next
say: >-
  Every host keeps a small routing table: a list of destination networks, and where to send packets for each.
  Two settings fill it. Configuring an IP address and prefix on an interface automatically installs a
  connected route for that subnet, also called on-link. Configuring a default gateway installs a catch-all
  route, 0.0.0.0/0, pointing at a router on that same subnet. When the host sends a packet, it looks up the
  destination IP using longest-prefix match: of all the routes that match, the one with the longest prefix
  wins. If the destination matches the connected subnet prefix, it's near. The next hop is the destination
  itself, and the host resolves the destination's MAC address with ARP. If not, it's far. If a default
  gateway is configured, the next hop is the gateway, and the host resolves the gateway's MAC with ARP
  instead. With no gateway, the packet is dropped: the network is unreachable.
mark: [(none), ~, "Matches connected subnet prefix?", "Default gateway configured?", Destination IP, ["Matches connected subnet prefix?", "yes (near)"], "Next hop = Destination IP; resolve destination's MAC via ARP", "no (far)", ["Default gateway configured?", "Next hop = Gateway IP; resolve gateway's MAC via ARP"], "Drop: Network is unreachable"]
```

```mermaid
flowchart LR
  P["Destination IP"] --> M{"`Matches connected subnet prefix?`"}
  M -- "yes (near)" --> N["`Next hop = Destination IP; resolve destination's MAC via ARP`"]
  M -- "no (far)" --> D{"`Default gateway configured?`"}
  D -- "yes" --> G["`Next hop = Gateway IP; resolve gateway's MAC via ARP`"]
  D -- "no" --> E["Drop: Network is unreachable"]
```

Notice two crucial consequences:

- **The default gateway must be on the host's own subnet.** If it were not, the host would have no
  way to ARP for it.
- **The host's own prefix length drives the decision.** Say `192.168.10.12` is accidentally
  configured with `/16` instead of `/24`. It believes `192.168.20.10` is on its own LAN. So it
  broadcasts ARP for `192.168.20.10` instead of handing the packet to its gateway. The router
  ignores an ARP request for another interface's subnet (unless proxy ARP is enabled; the fold below explains it), so traffic
  dies silently.

<details class="deeper"><summary>Going deeper: proxy ARP, the feature that hides a wrong mask</summary>

**Proxy ARP** (RFC 1027) lets a router answer an ARP request for an address that isn't its own. It
does so as long as it has a route to that address through a *different* interface. The router
replies with its own MAC. The host believes it reached the destination directly and sends the
frames to the router, which forwards them. RFC 1027 (October 1987) describes it as a way to put subnets behind
hosts that don't support them.

That's why a too-short mask is sometimes invisible. Say the `/16` host above sits on a LAN whose
router has proxy ARP on. It gets an answer for `192.168.20.10` (the router's MAC), and everything
works. The wrong mask may stay hidden until the router is replaced by one with proxy
ARP off. The tell-tale sign is in the host's ARP cache: many different remote IP addresses all
mapped to the *same* MAC, the router's.

Linux has proxy ARP off by default (the `proxy_arp` setting per interface). Cisco routers running
IOS (Internetwork Operating System) have it on by default on ARP-capable interfaces, and Cisco
advises disabling it where it isn't needed: it increases ARP traffic, requires larger host ARP
tables, and can be abused for spoofing. It also hides configuration mistakes.

</details>

```play
show: next
say: >-
  Two crucial consequences follow. First, the default gateway must be on the host's own subnet, because
  otherwise the host would have no way to ARP for it. Second, the host's own prefix length drives the
  decision. Here host A is 192.168.10.12, with gateway 192.168.10.1, sending to a server at 192.168.20.10.
  With the right mask, slash 24, the connected route is 192.168.10.0/24. The server doesn't match it, so the
  default route wins, the next hop is the gateway, and A ARPs for 192.168.10.1. Now say the address is
  mistyped with slash 16. The connected route becomes 192.168.0.0/16, which does match 192.168.20.10. So A
  believes the server is on its own LAN, and broadcasts ARP for 192.168.20.10 instead of handing the packet
  to its gateway. The router owns 192.168.10.1, not 192.168.20.10, and ignores an ARP request for another
  interface's subnet. Nobody answers, so the traffic dies silently.
card: [0, ~, ~, ~, 1, ~, ~, 2, ~, 3, ~]
mark: [(none), r1 .10.1, (none), [192.168.10.12, r1 .10.1, 192.168.20.10], 192.168.10.12, r1 .10.1, 192.168.10.12, 192.168.20.10, [192.168.10.12, 192.168.20.10], r1 .10.1, 192.168.10.12]
```

```show
title: The host's own prefix length decides near or far
text: Host A is 192.168.10.12 with gateway 192.168.10.1. It sends to the server 192.168.20.10, first with the right /24, then with a mistyped /16.
simplifies: The server's own LAN is drawn behind r1 as one link; ARP replies and the server's answer aren't shown.
stage:
  nodes:
    A: {at: [40, 60], kind: host, label: 192.168.10.12}
    sw1: {at: [280, 60], kind: switch}
    r1: {at: [280, 240], label: r1 .10.1}
    srv: {at: [520, 240], kind: host, label: 192.168.20.10}
  links: [A-sw1, sw1-r1, r1-srv]
tables:
  "A: routing table lookup for 192.168.20.10":
    columns: [mask, connected route, match, next hop]
    rows: []
simulate:
  - caption: "With /24, the connected route is 192.168.10.0/24. 192.168.20.10 doesn't match it, so the default route wins and the next hop is the gateway. A ARPs for 192.168.10.1."
    tables: {"A: routing table lookup for 192.168.20.10": {set: [[/24, 192.168.10.0/24, "no: default", 192.168.10.1]]}}
    send:
      - {path: [A, sw1, r1], label: "ARP who has .10.1?", color: "#1c7ed6"}
      - {path: [A, sw1, r1, srv], label: "dst 192.168.20.10", color: "#e8590c", at: 1.6}
  - caption: "With /16, the connected route is 192.168.0.0/16, which does match 192.168.20.10. A thinks the server is on its own LAN and ARPs for 192.168.20.10 directly."
    tables: {"A: routing table lookup for 192.168.20.10": {set: [[/16, 192.168.0.0/16, "yes: near", 192.168.20.10]]}}
    send: [{path: [A, sw1, r1], label: "ARP who has .20.10?", color: "#1c7ed6"}]
  - caption: r1 owns 192.168.10.1, not 192.168.20.10, and doesn't answer for another subnet's address. Nobody answers, so A's packet never leaves.
    send: [{path: [A, sw1, r1], label: "ARP who has .20.10?", color: "#1c7ed6", drop: not my IP}]
    ports: {A:sw1: {text: INCOMPLETE, tone: bad}}
```

```quiz
question: "Why must a host's default gateway be on the host's own subnet?"
choices:
  - text: "The host reaches its gateway by ARP, which only works on the local LAN"
    correct: true
    why: "To send a frame to the gateway the host needs its MAC, and ARP is a broadcast that never crosses a router."
  - text: "Gateways only accept packets from their own subnet"
    why: "A router forwards packets from anywhere; the limit is how the host finds the gateway's MAC in the first place."
  - text: "Because the default route is 0.0.0.0/0"
    why: "The default route says where to send far packets, but the next hop it names must still be reachable by ARP."
```

## MAC addresses and the Ethernet LAN

Once the host knows the next hop's IP address (either the destination itself or the gateway), it
needs that interface's 48-bit **MAC address**. That goes in the Ethernet Destination MAC field.

A MAC address is written as six hexadecimal bytes (`aa:c1:ab:d7:f6:9b`):

- The first three bytes are the **Organizationally Unique Identifier (OUI)**. The Institute of
  Electrical and Electronics Engineers (IEEE) assigns it to the hardware vendor.
- The last three are a serial number the vendor assigns.

```play
zoom: next
say: >-
  Once the host knows the next hop's IP address, either the destination itself or the gateway, it needs that
  interface's MAC address, a 48-bit hardware address, to put in the Ethernet destination MAC field. A MAC
  address is written as six bytes in hexadecimal. The first three bytes are the Organizationally Unique
  Identifier, or OUI. The I triple E, the Institute of Electrical and Electronics Engineers, assigns it to the
  hardware vendor. The last three bytes are a serial number that the vendor assigns.
mark: [(none), (none), [First three, Organizationally Unique Identifier (OUI)], "The IEEE, to the hardware vendor", [Last three, Serial number, The vendor]]
```

| Bytes | Name | Assigned by |
|---|---|---|
| First three | Organizationally Unique Identifier (OUI) | The IEEE, to the hardware vendor |
| Last three | Serial number | The vendor |

Two bits in the very first byte have special meaning (RFC 9542 §2):

- **Bit 0 (least significant bit) — Individual/Group (I/G):** `0` means **unicast** (one interface);
  `1` means **multicast** (a group of interfaces). All-ones `ff:ff:ff:ff:ff:ff` is the **broadcast**
  address, accepted by every interface on the LAN.
- **Bit 1 — Universal/Local (U/L):** `0` means globally unique (from a vendor's OUI).
  `1` means **locally administered**: chosen by software, such as virtual machines, containers or
  Wi-Fi privacy randomization.

```play
zoom: next
say: >-
  Two bits in the very first byte have special meaning. Bit 0, the least significant bit, is the Individual
  or Group bit. Zero means unicast: one interface. One means multicast: a group of interfaces. The all-ones
  address, F F six times over, is the broadcast, accepted by every interface on the LAN. Bit 1 is the
  Universal or Local bit. Zero means globally unique, from a vendor's OUI. One means locally
  administered: chosen by software, such as virtual machines, containers, or Wi-Fi privacy randomization.
mark: [["Bit 0 (least significant)", Bit 1], ["Bit 0 (least significant)", Individual/Group (I/G)], "Unicast: one interface", "Multicast: a group of interfaces (all ones is the broadcast)", ~, [Bit 1, Universal/Local (U/L)], "Globally unique, from a vendor's OUI", "Locally administered, chosen by software"]
```

| Bit of the first byte | Name | `0` means | `1` means |
|---|---|---|---|
| Bit 0 (least significant) | Individual/Group (I/G) | Unicast: one interface | Multicast: a group of interfaces (all ones is the broadcast) |
| Bit 1 | Universal/Local (U/L) | Globally unique, from a vendor's OUI | Locally administered, chosen by software |

For example, in `aa:c1:ab:d7:f6:9b`, the first byte `0xaa` is `10101010` in binary: bit 0 is `0`
(unicast) and bit 1 is `1` (locally administered).

<details class="deeper"><summary>Going deeper: multicast MACs, and why IPv6 has no ARP</summary>

IP multicast addresses map onto group MAC addresses by a fixed rule. For IPv4, the low 23 bits of
the IP multicast address are copied into the block `01:00:5e:00:00:00` (RFC 1112 §6.4). For example, Open Shortest Path First (OSPF) hellos to `224.0.0.5` go to
`01:00:5e:00:00:05`. For IPv6 the last 32 bits go after `33:33` (RFC 2464 §7).

IPv6 doesn't use ARP. Its counterpart is **Neighbor Discovery** (RFC 4861 §3.1). It differs from
ARP in two ways:

- It carries the same question and answer inside ICMPv6 messages, not under a separate EtherType.
- It sends the question to a multicast group derived from the target address (the
  "solicited-node" group), not to broadcast. Addresses that differ only in their high bits share a group, which limits how many
  groups a node must join (RFC 4861 §2.3).

The neighbor state machine below is the same for both. Linux keeps an IPv4 table and an IPv6
table and runs both through the same neighbor code and states; `ip neigh` lists both.

</details>

```play
show: next
say: >-
  Here's how a switch uses that bit. sw1 gets three frames, and looks at bit 0 of each destination MAC's first
  byte. The first goes to pc2's MAC, which starts eigh eigh, C one. Its first byte, eigh eigh in hex, is one
  zero one zero one zero one zero in binary. Bit 0 is zero, so it's unicast, and sw1 sends it out pc2's port
  only. Bit 1 is one, so the address was set by software. The second frame goes to a multicast address that
  starts zero one, zero zero, five E. Its first byte is seven zeros and then a one, so bit 0 is one: a group.
  Without snooping, sw1 floods it. The third frame goes to F F, all ones: the broadcast, which every interface
  accepts.
card: [0, ~, 1, ~, ~, ~, 2, ~, ~, 3]
mark: [sw1, ~, "pc2 aa:c1:ab:d7:f6:9b", ~, ~, ~, (none), ~, ["pc2 aa:c1:ab:d7:f6:9b", pc3], ~]
```

```show
title: The I/G bit decides how a switch treats a frame
text: sw1 gets three frames. It looks at bit 0 of the destination MAC's first byte.
simplifies: sw1 already knows which port pc2 is on; MAC learning is left out. Multicast is flooded here as a plain switch does without snooping.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: pc1}
    sw1: {at: [250, 130], kind: switch}
    pc2: {at: [460, 40], kind: host, label: "pc2 aa:c1:ab:d7:f6:9b"}
    pc3: {at: [460, 220], kind: host, label: pc3}
  links: [pc1-sw1, sw1-pc2, sw1-pc3]
tables:
  "sw1: first byte of destination MAC":
    columns: [destination, first byte, I/G bit, treatment]
    rows: []
simulate:
  - caption: "aa:c1:ab:d7:f6:9b. 0xaa = 10101010, bit 0 is 0: unicast. sw1 sends it out pc2's port only. (Bit 1 is 1, so the address was set by software.)"
    send: [{path: [pc1, sw1, pc2], label: "dst aa:c1:…", color: "#e8590c"}]
    tables: {"sw1: first byte of destination MAC": {set: [["aa:c1:ab:d7:f6:9b", "0xaa", 0, one port]]}}
  - caption: "01:00:5e:00:00:fb. 0x01 = 00000001, bit 0 is 1: a multicast group. Without snooping, sw1 floods it."
    send:
      - {path: [pc1, sw1, pc2], label: "dst 01:00:5e:…", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "dst 01:00:5e:…", color: "#1c7ed6"}
    tables: {"sw1: first byte of destination MAC": {set: [["01:00:5e:00:00:fb", "0x01", 1, flood]]}}
  - caption: "ff:ff:ff:ff:ff:ff, all ones: the broadcast. Every interface accepts it."
    send:
      - {path: [pc1, sw1, pc2], label: "dst ff:ff:…", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "dst ff:ff:…", color: "#1c7ed6"}
    tables: {"sw1: first byte of destination MAC": {set: [["ff:ff:ff:ff:ff:ff", "0xff", 1, flood]]}}
```

```quiz
question: "A container's MAC is 02:42:ac:11:00:02. What do the first byte's two low bits say?"
choices:
  - text: "Unicast (bit 0 = 0) and locally administered (bit 1 = 1)"
    correct: true
    why: "0x02 is 00000010. Bit 0 is 0 so it's one interface; bit 1 is 1 so software chose it, as container runtimes do."
  - text: "Multicast and globally unique"
    why: "That would need bit 0 = 1 and bit 1 = 0, as in 0x01."
  - text: "Broadcast"
    why: "Only ff:ff:ff:ff:ff:ff is the broadcast address."
```

## Address Resolution Protocol (ARP)

Why can't a host just work out the MAC address from the IP address? Because the two were designed
separately, and aren't even the same length. RFC 826, which defines ARP, sets out
the problem. The 10 megabits per second (Mbit/s) Ethernet needs 48-bit addresses on the cable, but other
protocols' addresses are shorter: Internet addresses are 32 bits, Chaosnet's 16 and Xerox PUP's 8. No
formula turns one into the other.

The decision was one standard, general enough for other protocols and other kinds of network
(the fold below tells how it came about): **don't compute the mapping, ask for it. Broadcast a question
to every station on the cable, let the owner answer, and keep the answer in a table.**

That is why the
ARP message below carries a hardware type and a protocol type, with a length for each, and why the
table becomes the ARP cache of the next Part.

```play
zoom: next
say: >-
  Why can't a host just work out the MAC address from the IP address? Because the two were designed
  separately, and aren't even the same length. In November 1982, David Plummer, of Symbolics, set out the
  problem in RFC 826. The 10 megabits per second Ethernet needs 48-bit addresses on the cable, but most
  protocol addresses are shorter: Internet addresses are 32 bits. No formula turns one into the other.
  Ethernet was spreading as more manufacturers sold interfaces, and each implementer could have invented a
  different fix. Plummer proposed one standard, general enough for other protocols and other kinds of
  network.
mark: ["(none)", ["IP address: 32 bits", "Ethernet address: 48 bits"], ~, ~, "no formula turns one into the other",
  ~, "one standard: ask, answer, keep in a table"]
```

```mermaid
flowchart LR
  I["IP address: 32 bits"] --> N["no formula turns one into the other"]
  E["Ethernet address: 48 bits"] --> N
  N --> S["one standard: ask, answer, keep in a table"]
```

<details class="deeper"><summary>Going deeper: how ARP came about</summary>

David Plummer set out the address problem in RFC 826, in November 1982. Ethernet was spreading as more
manufacturers sold interfaces, and each implementer could have invented a different fix. Plummer
proposed one standard instead. RFC 826 was designed for the Digital Equipment Corporation (DEC),
Intel and Xerox 10 Mbit/s Ethernet, but generalized so that other hardware, such as some packet
radio networks, and other protocols could use it ([RFC
826](https://www.rfc-editor.org/rfc/rfc826.html)).

</details>

```play
show: next
say: >-
  Here are pc1, pc2 and pc3 on one Ethernet. pc1 knows pc2's 32-bit IP address, but the frame needs a
  48-bit Ethernet address, and no formula turns one into the other. In 1982, other protocols' addresses
  were 16 bits, or 8. So pc1 broadcasts a question to every station on the cable: who has this IP address?
  Only the owner, pc2, answers, and pc1 keeps the pair in a table. Its next packets go straight to pc2. RFC
  826 made this the standard in November 1982, and IPv4 on Ethernet still works this way.
card: [{still: 0}, 1, ~, 2, 3, 4, ~]
mark: [[pc1, pc2, pc3], pc1, ["16 bits", "8 bits"], [pc2, pc3], pc2, pc2, "(none)"]
```

```show
title: Asking for an address that can't be computed
text: Step through the problem RFC 826 set out in 1982, and its answer.
simplifies: One switch stands for the shared Ethernet cable of 1982; the message fields and the cache timers come later in this lesson.
stage:
  nodes:
    pc1: {at: [40, 60], kind: host, label: pc1}
    sw1: {at: [300, 160], kind: switch, label: one Ethernet}
    pc2: {at: [560, 60], kind: host, label: pc2}
    pc3: {at: [560, 260], kind: host, label: pc3}
  links: [pc1-sw1, sw1-pc2, sw1-pc3]
tables:
  "address sizes, RFC 826":
    columns: [protocol, address]
    rows:
      - [10 Mbit/s Ethernet, 48 bits]
      - [Internet (IP), 32 bits]
      - [Chaosnet, 16 bits]
      - [Xerox PUP, 8 bits]
  "pc1: address table":
    columns: [IP address, Ethernet address]
    rows: []
simulate:
  - caption: pc1 knows pc2's 32-bit IP address, but the frame needs a 48-bit Ethernet address. No formula turns one into the other.
    ports: {pc1:sw1: {text: "pc2's MAC?", tone: warn}}
  - caption: pc1 broadcasts a question to every station on the cable.
    send:
      - {path: [pc1, sw1, pc2], label: "who has pc2's IP?", color: "#e8590c"}
      - {path: [pc1, sw1, pc3], label: "who has pc2's IP?", color: "#e8590c"}
  - caption: Only the owner, pc2, answers. pc1 keeps the pair in its table.
    send: [{path: [pc2, sw1, pc1], label: "I do: my MAC", color: "#2b8a3e"}]
    ports: {pc1:sw1: null}
    tables: {"pc1: address table": {set: [["pc2's IP", "pc2's MAC"]]}}
  - caption: pc1's next packets go straight to pc2, with no question. RFC 826 (November 1982) made this the standard, and IPv4 on Ethernet still works this way.
    send: [{path: [pc1, sw1, pc2], label: IP packet, color: "#1c7ed6"}]
```

The plain idea: the host knows the IP address it wants, but not the MAC address that goes with it.
So it shouts a question to the whole LAN ("who has this IP?"), and the owner answers.

```play
zoom: next
say: >-
  Here's the plain idea. The host knows the IP address it wants, but not the MAC address that goes with it. So
  it shouts a question to the whole LAN, who has this IP, and the owner answers. The Address Resolution
  Protocol, ARP, does exactly that. It maps a known IPv4 address to an unknown MAC address on the same LAN.
mark: [(none), Host, "Who has this IP? (to the whole LAN)", ["Who has this IP? (to the whole LAN)", "I do: here is my MAC"], (none)]
```

```mermaid
sequenceDiagram
  participant H as Host
  participant L as Whole LAN
  participant O as Owner of the IP
  H->>L: Who has this IP? (to the whole LAN)
  O-->>H: I do: here is my MAC
```

**ARP** (RFC 826) does exactly that. It maps a known IPv4 address to an unknown MAC address on the
same LAN. An ARP message rides directly inside an Ethernet frame with EtherType `0x0806`, with no IP
header. For IPv4 over Ethernet it is exactly **28 bytes** long:

```play
zoom: next
say: >-
  An ARP message rides directly inside an Ethernet frame, with EtherType zero eight zero six in hex, and no IP
  header. For IPv4 over Ethernet, it's exactly 28 bytes long. The first four fields describe the addresses:
  hardware type 1 is Ethernet, protocol type zero eight zero zero is IPv4, and the two lengths, 6 and 4, are
  the sizes in bytes of a MAC address and an IPv4 address. The Operation field says whether this is a
  question or an answer: 1 is a Request, 2 is a Reply. Next come the sender's MAC and IP addresses: who sent
  this message. Last come the target's MAC and IP. The target IP is the address being resolved. In a Request,
  the target MAC is all zeros, and the responder fills it in, in the Reply.
mark: [(none), 28 bytes, [Hardware Type, Protocol Type, HLEN, PLEN], Operation, [Sender Hardware Address, Sender Protocol Address], [Target Hardware Address, Target Protocol Address], Target Protocol Address, Target Hardware Address]
```

```figure
type: header
title: ARP message for IPv4 over Ethernet
note: "Layout from RFC 826."
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Kind of link: 1 is Ethernet"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "Protocol being resolved: 0x0800 is IPv4"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6, about: "MAC address size in bytes"}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4, about: "IPv4 address size in bytes"}
  - {name: Operation, short: OPER, bits: 16, highlight: true, about: "1 is a Request, 2 is a Reply"}
  - {name: Sender Hardware Address, short: SHA, bits: 48, about: "MAC address of the sender"}
  - {name: Sender Protocol Address, short: SPA, bits: 32, about: "IPv4 address of the sender"}
  - {name: Target Hardware Address, short: THA, bits: 48, about: "MAC address being asked for: all zeros in a Request"}
  - {name: Target Protocol Address, short: TPA, bits: 32, highlight: true, about: "IPv4 address being resolved"}
```

| Field | Size | Value for IPv4/Ethernet | Meaning |
|---|---|---|---|
| `HTYPE` (Hardware Type) | 2 bytes | `1` | Ethernet |
| `PTYPE` (Protocol Type) | 2 bytes | `0x0800` | IPv4 |
| `HLEN` / `PLEN` | 1 + 1 bytes | `6` / `4` | Byte lengths of MAC (6) and IPv4 (4) addresses |
| `OPER` (Operation) | 2 bytes | `1` = Request, `2` = Reply | Question or answer |
| `SHA` (Sender Hardware Address) | 6 bytes | Asker's MAC | Who sent this ARP message |
| `SPA` (Sender Protocol Address) | 4 bytes | Asker's IP | Sender's IPv4 address |
| `THA` (Target Hardware Address) | 6 bytes | `00:00:00:00:00:00` in Request | Filled in by the responder in the Reply |
| `TPA` (Target Protocol Address) | 4 bytes | Desired IP | The IPv4 address being resolved |

Why carry types and lengths at all, when IPv4 over Ethernet always means 1, 0x0800, 6 and 4? The
format was generalized so that other hardware and other protocols could use it too. The two length
fields are, in theory, redundant, since the types already imply the lengths. They were kept for
optional consistency checking, and for network monitoring and debugging ([RFC
826](https://www.rfc-editor.org/rfc/rfc826.html)).

The exchange takes two frames:

1. **ARP Request (broadcast):** Sent to Ethernet destination `ff:ff:ff:ff:ff:ff`. The switch floods
   it out every port, so every host on the LAN receives it. Any host whose own IP does not match
   `TPA` discards it. The owner of `TPA` also learns the asker's `(SPA, SHA)` mapping from the
   request itself, so it does not have to ask back.
2. **ARP Reply (unicast):** The owner fills in its own MAC as `SHA` and sends `OPER = 2` directly to
   the asker's MAC. The switch already learned the asker's port from the request, so only the asker
   receives the reply.

<details class="deeper"><summary>Going deeper: what each host learns from an ARP request it hears</summary>

RFC 826 gives a short algorithm that every receiver runs on every ARP packet, request or reply. It
explains a few behaviors that look odd in a capture:

1. Check the hardware and protocol types (`1` and `0x0800`); ignore anything else.
2. **Update, don't add:** if the receiver *already has* an entry for the sender's IP (`SPA`),
   overwrite its MAC with `SHA`. This is what lets a gratuitous ARP (below) fix everyone's cache.
3. Am I the target (`TPA` is my address)? If not, stop here. A host that wasn't asked adds nothing
   new to its cache, even though it heard the broadcast.
4. If I am the target, **add** the sender's mapping if I didn't have it, so I can answer without
   asking back.
5. If it was a request, swap the fields, put my own MAC in, set `OPER = 2` and send the reply to the
   asker's MAC.

On the wire, an ARP request is 14 bytes of Ethernet header plus 28 bytes of ARP: 42 bytes, below
Ethernet's 64-byte minimum. On real Ethernet the interface pads it to 60 bytes, then adds the 4-byte
Frame Check Sequence (FCS), the frame's checksum. A capture on the sending host usually shows 42
bytes, because the padding is added after the capture point. A capture elsewhere on the wire shows
60. The virtual links in these labs often carry the 42-byte frame unpadded. None of these is a
fault.

</details>

```play
show: next
say: >-
  The exchange takes two frames. Here pc1, at 192.168.1.10, wants to send its first packet to pc2, at
  192.168.1.20, and has no ARP entry for that address. First, pc1 broadcasts an ARP Request to the all-ones
  destination MAC, asking who has 192.168.1.20. sw1 learns pc1's MAC on port e1, and floods the broadcast out
  every other port, so every host on the LAN receives it. pc3's address doesn't match the target IP, so it
  discards the request. pc2 owns 192.168.1.20, so it learns pc1's mapping straight from the request, and
  doesn't have to ask back. pc2 then sends an ARP Reply, operation 2, as a unicast frame straight to pc1's
  MAC. sw1 already learned pc1's port from the request, so only pc1 receives the reply. Now pc1 has the MAC
  it needed, and sends the IP packet straight to pc2.
card: [0, ~, 1, ~, ~, ~, 2, ~, 3]
mark: [(none), ["192.168.1.10, mac …:01", "192.168.1.20, mac …:02"], "192.168.1.10, mac …:01", sw1, "192.168.1.30, mac …:03", "192.168.1.20, mac …:02", ~, [sw1, "192.168.1.10, mac …:01"], ["192.168.1.10, mac …:01", "192.168.1.20, mac …:02"]]
```

```show
title: One ARP exchange on a switched LAN
text: pc1 (192.168.1.10) wants to send its first packet with destination IP 192.168.1.20 (pc2) and has no ARP entry for that address.
simplifies: One switch with empty tables, and the frames slowed down. The ARP cache timers and the switch's MAC aging are not shown.
stage:
  nodes:
    pc1: {at: [40, 60], kind: host, label: "192.168.1.10, mac …:01"}
    sw1: {at: [260, 60], kind: switch}
    pc2: {at: [480, 60], kind: host, label: "192.168.1.20, mac …:02"}
    pc3: {at: [260, 200], kind: host, label: "192.168.1.30, mac …:03"}
  links:
    - {a: pc1, b: sw1, a_if: eth0, b_if: e1}
    - {a: sw1, b: pc2, a_if: e2, b_if: eth0}
    - {a: sw1, b: pc3, a_if: e3, b_if: eth0}
tables:
  "sw1 MAC address table":
    columns: [MAC address, port]
    rows: []
  "ARP caches":
    columns: [host, entry]
    rows:
      - [pc1, (empty)]
      - [pc2, (empty)]
      - [pc3, (empty)]
simulate:
  - caption: pc1 broadcasts an ARP Request asking who has 192.168.1.20, with destination MAC ff:ff:ff:ff:ff:ff. sw1 learns pc1's source MAC on port e1 and floods the broadcast out every other port.
    send:
      - {path: [pc1, sw1, pc2], label: "ARP who has .20?", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "ARP who has .20?", color: "#1c7ed6", drop: not my IP}
    tables:
      "sw1 MAC address table": {set: [["02:00:00:00:00:01", e1]]}
      "ARP caches": {set: [[pc2, "192.168.1.10 is 02:…:01"]]}
  - caption: pc3 discards the request because the target address isn't its own. pc2 owns 192.168.1.20, so it records pc1's mapping carried in the request. It sends an ARP Reply as a unicast frame with destination MAC 02:00:00:00:00:01. sw1 learns pc2 on e2 and forwards the reply out e1 only.
    send: [{path: [pc2, sw1, pc1], label: ARP .20 is 02:…:02, color: "#2b8a3e"}]
    tables:
      "sw1 MAC address table": {set: [["02:00:00:00:00:02", e2]]}
      "ARP caches": {set: [[pc1, "192.168.1.20 is 02:…:02"]]}
  - caption: pc1 now has the MAC address it needed. It sends the IP packet in a frame with destination MAC 02:00:00:00:00:02, and sw1 forwards it out e2 only, because it already knows where that MAC lives.
    send: [{path: [pc1, sw1, pc2], label: ICMP echo request, color: "#e8590c"}]
```

```quiz
question: "In the card above, why does only pc1 receive pc2's ARP Reply, while every host received the Request?"
choices:
  - text: "The Request went to the broadcast MAC; the Reply is unicast to pc1's MAC, which sw1 learned from the Request"
    correct: true
    why: "The asker doesn't know the answer, so it must ask everyone. The owner knows exactly who asked, from the request's sender fields and source MAC."
  - text: "pc3 switched off ARP after discarding the Request"
    why: "pc3 never sees the Reply because it isn't addressed to it; nothing was switched off."
  - text: "sw1 drops ARP Replies on all other ports"
    why: "sw1 treats the Reply like any unicast frame and sends it out the one port where pc1's MAC lives."
```

```quiz
question: "pc2 answers pc1's ARP Request. Why doesn't pc2 later have to ARP for pc1 when it replies to pc1's ping?"
choices:
  - text: "It learned pc1's IP-to-MAC mapping from the sender fields (SPA, SHA) in pc1's Request"
    correct: true
    why: "RFC 826 has the target record the asker's mapping, since a reply is almost certainly coming."
  - text: "pc2 sends its ping reply as a broadcast"
    why: "Ping replies are unicast IP packets, which need pc1's MAC."
  - text: "sw1 tells pc2 the mapping"
    why: "A switch learns MAC-to-port only; it knows nothing about IP addresses."
```


## The ARP cache and neighbor state machine

Broadcasting before every packet would flood the LAN. So every host caches resolved mappings in its
**ARP cache** (on Linux, the neighbor table). Entries cannot live forever, because hardware gets
replaced and addresses move. Linux drives each dynamic entry through a **Neighbor Unreachability
Detection (NUD)** state machine: a set of states, and rules for moving between them.

```play
zoom: next
say: >-
  Broadcasting before every packet would flood the LAN. So every host caches the mappings it has resolved, in
  its ARP cache; on Linux it's called the neighbor table. Entries can't live forever, because hardware gets
  replaced and addresses move. So Linux drives each dynamic entry through a state machine called Neighbor
  Unreachability Detection, or NUD. When an ARP Request is sent, the entry is INCOMPLETE. When the reply
  arrives, it becomes REACHABLE: confirmed recently. How long it stays reachable is random, between half and
  one and a half times a base time. With the 30 second default, that's 15 to 45 seconds; the randomness keeps
  hosts from all re-probing in sync. Then it goes STALE. A stale entry is still usable immediately, but the
  next packet sent with it moves it to DELAY. After 5 seconds with no confirmation, it moves to PROBE, and
  Linux sends up to 3 unicast ARP requests straight to the cached MAC, which is polite to the rest of the LAN.
  A unicast reply makes it REACHABLE again. If the retries run out, or the probes get no answer, it's FAILED:
  unusable, and the next packet starts a fresh broadcast ARP.
mark: [(none), ~, ~, [INCOMPLETE, REACHABLE, STALE, DELAY, PROBE, FAILED], [INCOMPLETE, ARP Request sent], [REACHABLE, ARP Reply received], REACHABLE, "15–45 s without confirmation", STALE, [STALE, DELAY, packet sent using entry], [DELAY, PROBE, "5 s, no upper-layer confirmation"], [unicast ARP Reply, REACHABLE], [FAILED, retries exhausted, no answer after probes]]
```

```mermaid
stateDiagram-v2
  direction LR
  [*] --> INCOMPLETE: ARP Request sent
  INCOMPLETE --> REACHABLE: ARP Reply received
  INCOMPLETE --> FAILED: retries exhausted
  REACHABLE --> STALE: 15–45 s without confirmation
  STALE --> DELAY: packet sent using entry
  DELAY --> PROBE: 5 s, no upper-layer confirmation
  PROBE --> REACHABLE: unicast ARP Reply
  PROBE --> FAILED: no answer after probes
```

- **`REACHABLE`:** Confirmed recently. How long it stays reachable is random: between 0.5× and 1.5×
  `base_reachable_time_ms`. With the 30 s default, that is **15–45 seconds**. The randomness keeps
  hosts from all re-probing in sync.
- **`STALE`:** Timer expired. Still usable immediately, but the next packet sent moves it to `DELAY`.
- **`DELAY` / `PROBE`:** After 5 seconds (`delay_first_probe_time`) without confirmation, Linux
  sends up to 3 **unicast** ARP requests directly to the cached MAC, with no broadcast.
- **`FAILED`:** No answer. The entry is unusable; the next packet starts a fresh broadcast ARP.
- **`PERMANENT`:** Configured statically by an administrator. It never ages, never probes, and
  survives cache flushes. That stops ARP spoofing (a forged answer, covered below) for that entry.
  But it breaks connectivity if the target's hardware MAC changes.

Some routers age dynamic ARP entries far more slowly than Linux hosts. SR Linux defaults to **14,400
seconds**, four hours.

```play
zoom: next
say: >-
  Not every entry ages like that. A PERMANENT entry is configured statically by an administrator. It never
  ages, never probes, and survives cache flushes. That stops ARP spoofing, a forged answer, for that entry,
  but it breaks connectivity if the target's hardware MAC changes. Routers typically age dynamic ARP entries
  far more slowly than hosts. SR Linux defaults to 14,400 seconds, four hours. A router serves hundreds of
  hosts, and re-ARPing every 30 seconds would waste control-plane work: the router's own processing, as
  opposed to forwarding packets.
mark: ["Dynamic, on a Linux host", [PERMANENT, Configured statically by an administrator], "Never ages, never probes, survives cache flushes", ~, ["Dynamic, on a Linux host", "Dynamic, on an SR Linux router"], "14,400 seconds (four hours) by default", "Dynamic, on an SR Linux router"]
```

| Entry | Who sets it | How long it lasts |
|---|---|---|
| Dynamic, on a Linux host | Learned by ARP | `REACHABLE` for 15–45 seconds (30 s default), then `STALE` |
| Dynamic, on an SR Linux router | Learned by ARP | 14,400 seconds (four hours) by default |
| `PERMANENT` | Configured statically by an administrator | Never ages, never probes, survives cache flushes |

```play
show: next
say: >-
  Here's one real entry aging, from a run of the basics-ethernet-arp lab: pc1's entry for its gateway r1, at
  192.168.10.1, checked every 3 seconds. pc1 pings r1, r1's ARP reply arrives, and the entry is REACHABLE:
  confirmed just now. Nothing confirms it again. At 24 seconds it's still REACHABLE, but by the 27-second
  look, it's STALE. It still works; pc1 just isn't sure anymore. About 80 seconds after the first ping, pc1
  pings again. The packet goes at once on the stale entry, and the entry moves to DELAY. 5 seconds pass in
  DELAY, and a ping is no confirmation from a higher layer. So pc1 sends one unicast ARP request straight to
  r1's cached MAC, waking nobody else on the LAN. r1 answers, so at 86 seconds the entry is REACHABLE again,
  after a single probe. Had nobody answered 3 probes, it would be FAILED.
card: [0, 1, ~, 2, ~, 3, ~, 4, ~, 5, ~]
```

```show
title: One ARP cache entry ages and is re-checked
text: "pc1's entry for its gateway r1 (192.168.10.1), from one real run of the basics-ethernet-arp lab: one ping, then a look every 3 seconds."
simplifies: "From a run of the course's basics-ethernet-arp lab (ip -s neigh on pc1); only the moments the state changed are shown."
scene: {type: table, from: "basics-ethernet-arp: ip -s neigh on pc1 every 3 s, Linux kernel defaults"}
tables:
  "pc1: neighbor entry for 192.168.10.1":
    columns: [time, state, why]
    rows: []
simulate:
  - caption: "pc1 pings r1. r1's ARP reply arrives, and the entry is REACHABLE: confirmed just now."
    tables: {"pc1: neighbor entry for 192.168.10.1": {set: [["0 s", REACHABLE, ARP reply just received]]}}
  - caption: "Nothing confirms it again. At 24 seconds it's still REACHABLE; by the 27-second look it's STALE. It still works; pc1 just isn't sure any more. (The limit is random, 15 to 45 seconds.)"
    tables: {"pc1: neighbor entry for 192.168.10.1": {set: [["27 s", STALE, "no confirmation for ~25 s"]]}}
    mark: {"pc1: neighbor entry for 192.168.10.1": {"27 s": {state: warn}}}
  - caption: "About 80 seconds after the first ping, pc1 pings again. The packet goes at once on the stale entry, and the entry moves to DELAY to wait for a sign of life."
    tables: {"pc1: neighbor entry for 192.168.10.1": {set: [["80 s", DELAY, packet sent on stale entry]]}}
    mark: {"pc1: neighbor entry for 192.168.10.1": {"80 s": {state: warn}}}
  - caption: "5 seconds pass in DELAY. A ping is no confirmation from a higher layer, so pc1 sends one unicast ARP request straight to r1's cached MAC, waking nobody else on the LAN."
    tables: {"pc1: neighbor entry for 192.168.10.1": {set: [["85 s", "DELAY, then PROBE", "5 s with no confirmation"]]}}
  - caption: "r1 answers, so at the next look, 86 seconds, the entry is REACHABLE again after a single probe. Had nobody answered 3 probes, it would be FAILED."
    tables: {"pc1: neighbor entry for 192.168.10.1": {set: [["86 s", REACHABLE, probe answered]]}}
    mark: {"pc1: neighbor entry for 192.168.10.1": {"86 s": {state: ok}}}
```

```quiz
question: "An entry is STALE and pc1 has a packet for that neighbor. What happens first?"
choices:
  - text: "pc1 sends the packet straight away using the stale MAC, and moves the entry to DELAY"
    correct: true
    why: "STALE entries are still usable. Linux sends first and checks afterwards, so traffic isn't held up."
  - text: "pc1 broadcasts a new ARP Request and holds the packet"
    why: "That's what happens for an INCOMPLETE or FAILED entry, not a STALE one."
  - text: "The packet is dropped until the entry is REACHABLE"
    why: "Dropping would make every aged entry cause loss. STALE exists precisely so the cache stays usable."
```

## Duplicate IPs, Gratuitous ARP and Address Conflict Detection

ARP has no authentication: it trusts whoever answers. Say two hosts are accidentally assigned the
same IPv4 address. **Both** reply to every ARP request for that IP. Other hosts overwrite their
cache with whichever reply arrived last, causing intermittent, mystifying drops.

```play
zoom: next
say: >-
  ARP has no authentication: it trusts whoever answers. Say two hosts are accidentally given the same IPv4
  address. Both of them reply to every ARP request for that address. Other hosts overwrite their cache with
  whichever reply arrived last. The result is intermittent, mystifying drops.
mark: [(none), ["Host 1 (same IP)", "Host 2 (same IP)"], ["Reply with Host 1's MAC", "Reply with Host 2's MAC"], Cache keeps whichever reply arrived last, ~]
```

```mermaid
sequenceDiagram
  participant H as Other host
  participant X as Host 1 (same IP)
  participant Y as Host 2 (same IP)
  H->>X: ARP Request for that IP (broadcast)
  H->>Y: ARP Request for that IP (broadcast)
  X-->>H: Reply with Host 1's MAC
  Y-->>H: Reply with Host 2's MAC
  Note over H: Cache keeps whichever reply arrived last
```

RFC 5227 defines two special ARP messages that detect conflicts and clean them up:

- **ARP Probe (Address Conflict Detection):** Before using a new IP, a host broadcasts an ARP
  Request with `SPA = 0.0.0.0` and `TPA = <candidate IP>`. Using `0.0.0.0` as the sender IP ensures
  it does not pollute other hosts' ARP caches. If anyone replies, the address is already taken.
- **ARP Announcement (Gratuitous ARP):** A host claims an IP, or takes over one after a failover.
  It then broadcasts an ARP Request with `SPA = TPA = <its own IP>` and `THA = 00:00:00:00:00:00`.
  Every host that already has an entry for that IP updates its cache immediately to the new MAC.

```play
zoom: next
say: >-
  RFC 5227 defines two special ARP messages that detect conflicts and clean them up. The first is the ARP
  Probe, for Address Conflict Detection. Before using a new IP, a host broadcasts an ARP Request whose sender
  IP is 0.0.0.0, and whose target IP is the candidate address. Using 0.0.0.0 as the sender ensures it doesn't
  pollute other hosts' ARP caches. If anyone replies, the address is already taken. The second is the ARP
  Announcement, also called gratuitous ARP. A host that claims an IP, or takes one over after a failover,
  broadcasts an ARP Request with its own IP as both sender and target, and an all-zeros target MAC. Every
  host that already has an entry for that IP updates its cache to the new MAC immediately.
mark: [["ARP Probe (Address Conflict Detection)", "ARP Announcement (gratuitous ARP)"], "ARP Probe (Address Conflict Detection)", ["0.0.0.0", The candidate IP], "0.0.0.0", "Before using a new IP: if anyone replies, the address is already taken", "ARP Announcement (gratuitous ARP)", Its own IP, "Claims an IP; every host with an entry for it updates to the new MAC"]
```

| Message | Sender IP (`SPA`) | Target IP (`TPA`) | What it does |
|---|---|---|---|
| ARP Probe (Address Conflict Detection) | `0.0.0.0` | The candidate IP | Before using a new IP: if anyone replies, the address is already taken |
| ARP Announcement (gratuitous ARP) | Its own IP | Its own IP | Claims an IP; every host with an entry for it updates to the new MAC |

<details class="deeper"><summary>Going deeper: where gratuitous ARP and ARP spoofing show up in production</summary>

Gratuitous ARP is used to move an IP address between machines quickly:

- **Gateway redundancy.** With the Virtual Router Redundancy Protocol (VRRP), two routers share one
  gateway address and a virtual MAC. When the backup takes over, it sends a gratuitous ARP so every
  switch on the LAN learns the virtual MAC's new port at once.
- **Server failover and virtual machines.** A cluster may move a service address to another node,
  or a virtual machine may migrate to another host. Either one can announce itself the same way, so
  clients' caches can update at once instead of after their entries go stale.

The same message, sent by an attacker, is **ARP spoofing**. A stream of gratuitous ARPs claims
"`192.168.1.1` is at *my* MAC". That redirects every host's gateway traffic through the attacker.
The attacker forwards it on, so nothing appears broken, while reading or changing it. ARP has no
authentication, so the defenses live in the network:

- switches that check ARP messages against a table of known address bindings (Dynamic ARP
  Inspection, in the switching module);
- static entries for critical neighbors;
- encryption, so that intercepted traffic is useless.

</details>

```play
show: next
say: >-
  Watch both on one LAN. pc3 wants to use 192.168.1.20, which pc2 already has. It sends an ARP Probe asking
  who has 192.168.1.20, with sender IP 0.0.0.0, so nobody's cache is changed by it. pc2 owns the address and
  answers. Now pc3 knows 192.168.1.20 is taken and must not use it, so the conflict never happens. Later, pc3
  takes over 192.168.1.30 from a failed server. It broadcasts a gratuitous ARP with its own address,
  192.168.1.30, as both sender and target. pc1 still has the old server's MAC cached for that address, and
  updates its cache at once.
card: [0, ~, 1, 2, ~, ~, 3, ~]
mark: [(none), [pc3 (new), 192.168.1.20], pc3 (new), 192.168.1.20, pc3 (new), ~, ~, 192.168.1.10]
```

```show
title: Probe before use, announce after takeover
text: pc3 wants to use 192.168.1.20, which pc2 already has. Later, a standby server takes over 192.168.1.30.
simplifies: One probe instead of RFC 5227's three, and the waiting times are left out.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    sw1: {at: [250, 130], kind: switch}
    pc2: {at: [460, 40], kind: host, label: 192.168.1.20}
    pc3: {at: [460, 220], kind: host, label: pc3 (new)}
  links: [pc1-sw1, sw1-pc2, sw1-pc3]
tables:
  "pc1: ARP cache":
    columns: [IP address, MAC address]
    rows: [[192.168.1.20, "…:02 (pc2)"], [192.168.1.30, "…:aa (old server)"]]
simulate:
  - caption: "pc3 sends an ARP Probe: who has 192.168.1.20, with sender IP 0.0.0.0 so nobody's cache is changed by it."
    send:
      - {path: [pc3, sw1, pc2], label: "Probe SPA 0.0.0.0", color: "#1c7ed6"}
      - {path: [pc3, sw1, pc1], label: "Probe SPA 0.0.0.0", color: "#1c7ed6"}
  - caption: pc2 owns the address and answers. pc3 now knows 192.168.1.20 is taken and must not use it, so the conflict never happens.
    send: [{path: [pc2, sw1, pc3], label: ".20 is …:02", color: "#2b8a3e"}]
    ports: {pc3:sw1: {text: conflict found, tone: warn}}
  - caption: Later pc3 takes over 192.168.1.30 from a failed server. It broadcasts a gratuitous ARP with SPA = TPA = 192.168.1.30, and pc1 updates its cache at once.
    send:
      - {path: [pc3, sw1, pc1], label: "GARP .30 is …:03", color: "#2b8a3e"}
      - {path: [pc3, sw1, pc2], label: "GARP .30 is …:03", color: "#2b8a3e"}
    tables: {"pc1: ARP cache": {set: [[192.168.1.30, "…:03 (pc3)"]]}}
```

```quiz
question: "Why does a gratuitous ARP matter after a failover?"
choices:
  - text: "Hosts still have the old MAC cached for that IP; the announcement makes them update at once instead of sending to a dead machine"
    correct: true
    why: "Without it, neighbors would keep using the stale mapping until their entries aged out and were re-probed."
  - text: "It gives the new server its IP address"
    why: "The server already has the address; the announcement only tells others which MAC now owns it."
  - text: "It tells the switch to forget the old server's port"
    why: "The switch learns the new port from the frame's source MAC anyway; the point is the hosts' ARP caches."
```

## What goes wrong

```play
zoom: next
say: >-
  Four faults show up again and again. With a wrong default gateway, local LAN neighbors still work, because
  they're reached directly, but every remote subnet fails. A capture shows repeated broadcast ARP requests for
  a gateway IP that doesn't exist, and the neighbor entry stays INCOMPLETE or FAILED. With a mask that's too
  short, the host treats remote subnets inside the wider block as local, and broadcasts ARP requests for the
  remote server's IP instead of its gateway's. Nobody on the LAN answers. With a duplicate IP address, two
  different MACs answer ARP requests for the same IP, and traffic flaps between the two machines. And because
  ARP is unauthenticated, a malicious host can send forged gratuitous ARPs claiming the gateway's IP, to
  intercept LAN traffic. Dynamic ARP Inspection on switches counters this, in the switching module.
mark: [[Wrong default gateway, "Mask too short (for example /16 instead of /24)", Duplicate IP address, ARP spoofing], Wrong default gateway, ~, "Mask too short (for example /16 instead of /24)", ~, Duplicate IP address, ARP spoofing, ~]
```

| Fault | What happens |
|---|---|
| Wrong default gateway | Local LAN neighbors work (direct delivery), but every remote subnet fails. A capture shows repeated broadcast ARP requests for the nonexistent gateway IP, and the neighbor entry stays `INCOMPLETE` or `FAILED`. |
| Mask too short (for example `/16` instead of `/24`) | The host treats remote subnets inside the wider block as local. It broadcasts ARP requests for the remote server's IP instead of its gateway. Nobody on the LAN answers. |
| Duplicate IP address | Two different MACs answer ARP requests for the same IP; traffic flaps between the two machines. |
| ARP spoofing | ARP is unauthenticated, so a malicious host can send forged gratuitous ARPs claiming the gateway's IP and intercept LAN traffic. Dynamic ARP Inspection on switches counters this (switching module). |

```play
zoom: same
think: 4
wait: 1
say: >-
  Try one. Host A pings its neighbor on the LAN fine, but nothing on other subnets. A capture shows repeated
  ARP requests for 192.168.10.254, which no device owns. What's wrong?
mark: [(none), ~, ~, ~]
```

```play
zoom: same
say: >-
  It's the default gateway, set to the wrong address. Far packets go to the gateway, and A keeps asking for
  one that doesn't exist. Near traffic doesn't need the gateway, so it still works. A too-short mask would
  make A ask for the far server itself, and a duplicate would make two hosts answer; here nobody answers at
  all.
mark: [Wrong default gateway, ~, ~, ["Mask too short (for example /16 instead of /24)", Duplicate IP address]]
```

```quiz
question: "Host A pings its neighbor on the LAN fine, but nothing on other subnets. A capture shows repeated ARP requests for 192.168.10.254, which no device owns. What's wrong?"
choices:
  - text: "The default gateway is set to the wrong address"
    correct: true
    why: "Far packets go to the gateway, and A keeps asking for a gateway that doesn't exist. Near traffic doesn't need it, so it still works."
  - text: "The mask is too short"
    why: "A too-short mask makes A ARP for the far server itself, not for a gateway address."
  - text: "A duplicate IP address"
    why: "A duplicate makes two hosts answer; here nobody answers at all."
```

The mask-too-short case is the subtle one. The host does exactly what its settings tell it, and the
symptom looks like a dead server:

```play
show: next
say: >-
  The mask-too-short case is the subtle one: the host does exactly what its settings tell it, and the symptom
  looks like a dead server. pc1 should be 192.168.1.10/24, with gateway r1 at 192.168.1.1, but it's set to
  slash 16. It sends to a server at 192.168.20.10, behind r1. With a slash 16 mask, pc1 compares only the
  first 16 bits, the first two octets, 192 and 168, and they match its own. So pc1 decides the server is near.
  It broadcasts who has 192.168.20.10 on its LAN. r1 hears it but doesn't own that address, so it stays
  silent, and the server is on another LAN and never hears it. pc1's neighbor entry for 192.168.20.10 stays
  INCOMPLETE, then FAILED. The ping reports the host unreachable, though the server and r1 are fine. The fix
  is the mask, not anything on the path.
card: [0, ~, ~, 1, ~, 2, ~, 3, ~, ~]
mark: [(none), ["pc1 /16", "r1 .1.1 | .20.1"], server 192.168.20.10, "pc1 /16", ~, "pc1 /16", ["r1 .1.1 | .20.1", server 192.168.20.10], "pc1 /16", ["server 192.168.20.10", "r1 .1.1 | .20.1"], "pc1 /16"]
```

```show
title: A /16 mask makes a far server look near
text: pc1 should be 192.168.1.10/24 with gateway r1 (192.168.1.1), but is set to /16. It sends to a server at 192.168.20.10, behind r1.
simplifies: One LAN, one router; the ARP retries are drawn as one request, and the gateway is never asked because pc1 never decides to use it.
stage:
  nodes:
    pc1: {at: [40, 60], kind: host, label: "pc1 /16"}
    sw1: {at: [280, 60], kind: switch}
    r1: {at: [280, 240], label: "r1 .1.1 | .20.1"}
    srv: {at: [540, 240], kind: host, label: "server 192.168.20.10"}
  links: [pc1-sw1, sw1-r1, r1-srv]
tables:
  "pc1: near or far":
    columns: [destination, "pc1's network", "destination's network", verdict]
    rows: []
simulate:
  - caption: "With a /16 mask pc1 compares only the first 16 bits: 192.168 against 192.168. They match, so pc1 decides the server is near."
    tables: {"pc1: near or far": {set: [[192.168.20.10, 192.168.0.0, 192.168.0.0, near (wrong)]]}}
  - caption: pc1 broadcasts "who has 192.168.20.10?" on its LAN. r1 hears it but doesn't own that address, so it stays silent; the server is on another LAN and never hears it.
    send: [{path: [pc1, sw1, r1], label: "ARP: who has .20.10?", color: "#1c7ed6", drop: no owner here}]
  - caption: pc1's neighbor entry for 192.168.20.10 stays INCOMPLETE, then FAILED. The ping reports the host unreachable, though the server and r1 are fine. The fix is the mask, not anything on the path.
    ports: {pc1:sw1: {text: ARP FAILED, tone: bad}}
```

## Seen in a running lab

In `basics-ethernet-arp`, pc1, pc2 and pc3 share one LAN with r1. Ping a neighbor once, then read
the neighbor table: the entry is `REACHABLE`. Read it again after a minute of silence: the same
entry is `STALE`. These are the states from the state machine above.

The output below was captured after the lab's tasks were done, so the table also holds the static
entry for r1 that one task adds. tcpdump was running on pc1 during the ping:

```play
zoom: next
say: >-
  You can watch all of this in the basics-ethernet-arp lab, where pc1, pc2 and pc3 share one LAN with r1.
  tcpdump was running on pc1 while it pinged pc2 once. The request goes to the broadcast address, all ones,
  asking who has 192.168.10.12, tell 192.168.10.11, because pc1 doesn't know pc2's MAC yet. The reply comes
  straight back to pc1's own MAC, a unicast: 192.168.10.12 is at pc2's MAC. The dash e flag is what prints
  those MAC addresses.
mark: [(none), "pc1# tcpdump -nni eth1 -e arp", ["ff:ff:ff:ff:ff:ff", "Request who-has 192.168.10.12 tell 192.168.10.11"], "Reply 192.168.10.12 is-at aa:c1:ab:67:83:ad", "-e arp"]
```

```text
pc1# tcpdump -nni eth1 -e arp
04:19:56.982281 aa:c1:ab:64:9f:bf > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.12 tell 192.168.10.11, length 28
04:19:56.982341 aa:c1:ab:67:83:ad > aa:c1:ab:64:9f:bf, ethertype ARP (0x0806), length 42: Reply 192.168.10.12 is-at aa:c1:ab:67:83:ad, length 28
pc1# ping -c1 192.168.10.12
64 bytes from 192.168.10.12: icmp_seq=1 ttl=64 time=0.136 ms
```

```play
zoom: next
say: >-
  Right after the ping, the neighbor table shows pc2's entry as REACHABLE. About 60 seconds later, with no
  traffic, the same entry is STALE: Linux keeps the MAC, but will check it again before trusting it. These are
  the states from the state machine above. The other entry, for r1, is PERMANENT. A lab task typed it in by
  hand, and it never ages.
mark: ["aa:c1:ab:67:83:ad REACHABLE", "aa:c1:ab:67:83:ad STALE", [REACHABLE, STALE], PERMANENT, ~]
```

```text
pc1# ip neigh show dev eth1
192.168.10.12 lladdr aa:c1:ab:67:83:ad REACHABLE
192.168.10.1 lladdr 1a:1d:03:ff:00:01 PERMANENT
(about 60 seconds later)
pc1# ip neigh show dev eth1
192.168.10.12 lladdr aa:c1:ab:67:83:ad STALE
192.168.10.1 lladdr 1a:1d:03:ff:00:01 PERMANENT
```

The request goes to `ff:ff:ff:ff:ff:ff`, the broadcast address, because pc1 doesn't know pc2's MAC
yet. The reply comes straight back to pc1's own MAC (`aa:c1:ab:64:9f:bf`), a unicast. The `-e` flag
prints those MAC addresses. In the table, pc2's entry moves from `REACHABLE` to `STALE` after a
minute with no traffic. Linux keeps the MAC but will check it again before trusting it. The
`PERMANENT` entry for r1 was typed in by hand and never ages.

## Summary

- An IPv4 address is a network prefix followed by a host identifier. The prefix length, or the
  subnet mask, says where one ends and the other begins.
- A bitwise AND of address and mask gives the network address. Setting every host bit to 1 gives
  the broadcast address. With h host bits, an ordinary subnet has 2^h − 2 usable addresses.
- To subnet by hand, find the block size, list the block boundaries, locate the address between
  two of them, then read off the broadcast and the usable range.
- With VLSM, subnets of different sizes share one block. Allocate the largest first, so that every
  subnet starts on a multiple of its own size.
- A host sends near traffic straight to the destination, and far traffic to its default gateway.
  Its own prefix length decides which is which, so a wrong mask makes a far server look near.
- ARP finds the MAC address for an IPv4 address on the same LAN: the request is a broadcast, and
  the reply is a unicast to the asker.
- Hosts cache ARP answers. On Linux a confirmed entry goes stale after 15 to 45 seconds. It is
  still used, and then checked with a unicast request.
- ARP trusts whoever answers. An ARP Probe checks that an address is free before it is used, and
  an ARP Announcement updates the caches of the other hosts.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Prefix length | How many leading bits of an address belong to the network, written after a slash | IPv4 addresses, prefixes and masks |
| Subnet mask | The same split as a 32-bit number: ones for the network bits, then zeros for the host bits | IPv4 addresses, prefixes and masks |
| Directed broadcast | The address with every host bit set to 1; it means every host on that subnet | IPv4 addresses, prefixes and masks |
| VLSM (Variable-Length Subnet Masking) | Carving subnets of different sizes from one block | Subnetting by hand: the four-step method |
| Connected route | The on-link route a host gets for its own subnet when an address and prefix are configured | Near or far: how a host routes a packet |
| Default gateway | The router on the host's own subnet that takes traffic for every other network | Near or far: how a host routes a packet |
| Longest-prefix match | Of all the routes that match a destination, the one with the longest prefix wins | Near or far: how a host routes a packet |
| OUI (Organizationally Unique Identifier) | The first three bytes of a MAC address, assigned by the IEEE to a hardware vendor | MAC addresses and the Ethernet LAN |
| ARP (Address Resolution Protocol) | Maps a known IPv4 address to an unknown MAC address on the same LAN | Address Resolution Protocol (ARP) |
| ARP cache | A host's table of resolved IPv4-to-MAC mappings; Linux calls it the neighbor table | The ARP cache and neighbor state machine |
| ARP Probe | A request with sender IP 0.0.0.0 that asks whether anyone already uses an address | Duplicate IPs, Gratuitous ARP and Address Conflict Detection |
| ARP Announcement (gratuitous ARP) | A request with sender and target both set to the host's own IP; caches that hold that IP update | Duplicate IPs, Gratuitous ARP and Address Conflict Detection |

## Check your understanding

1. A host is configured with `10.40.12.75/26`. What are its network address, broadcast address and
   usable host range?

   <details class="deeper"><summary>Answer</summary>

   A `/26` has 6 host bits, so the block size is 64 (`.0`, `.64`, `.128`, `.192`). `75` lies in the
   second block: network `10.40.12.64/26`, broadcast `10.40.12.127`, usable hosts `10.40.12.65` to
   `10.40.12.126`.

   </details>

2. Host A (`192.168.10.11/24`) can ping Host B (`192.168.10.12/24`) but cannot ping Server
   (`192.168.20.10/24`). A capture on Host A's link shows ARP requests asking "who has
   `192.168.20.10`?". Which setting on Host A is wrong?

   <details class="deeper"><summary>Answer</summary>

   Host A's subnet mask is too short (for example `/16` instead of `/24`). Because it thinks
   `192.168.20.10` is on its own subnet, it ARPs for the server directly instead of sending the
   packet to its default gateway.

   </details>

3. Why does an ARP Probe (RFC 5227) put `0.0.0.0` in the Sender Protocol Address (`SPA`) field?

   <details class="deeper"><summary>Answer</summary>

   Because the host has not yet confirmed the candidate IP is free. Suppose a conflict exists and
   the probe put the candidate IP in `SPA`. Other hosts on the LAN would overwrite their ARP cache
   entry for the legitimate owner.

   </details>

4. Why does a Linux host send a *unicast* ARP request when an entry moves from `DELAY` to `PROBE`
   instead of broadcasting?

   <details class="deeper"><summary>Answer</summary>

   It already knows the neighbor's last MAC address. Asking that single MAC by unicast confirms the
   neighbor is still alive. A broadcast would interrupt every other host on the LAN.

   </details>

## Where you'll see this

- `basics-ipv4-addressing`: configure host addresses, diagnose a wrong gateway and a wrong mask
  from ARP captures, and calculate a `/26` subnet by hand.
- `basics-ethernet-arp`: decode Ethernet headers and MAC bits, compare broadcast vs unicast ARP,
  watch Linux neighbor states age, pin a `PERMANENT` entry, and fix a duplicate IP conflict.
- `basics-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 4632](https://www.rfc-editor.org/rfc/rfc4632.html): CIDR prefixes and aggregation; §3.1, a prefix for any power-of-two block (VLSM worked example).
- T. Pummill and B. Manning, ["Variable Length Subnet Table For IPv4"](https://www.rfc-editor.org/rfc/rfc1878.html), RFC 1878, December 1995, Table 1-2: network, host range and broadcast address of the subnets of a /24 (VLSM worked example).
- [RFC 1122 §3.3.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1): how a host routes: on-link or via a gateway.
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html), [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html), [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927.html), [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): private, documentation, link-local and `/31` addresses.
- [RFC 9542 §2](https://www.rfc-editor.org/rfc/rfc9542.html#section-2): MAC address format, the I/G and U/L bits, multicast MAC mappings.
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP message format and the packet reception algorithm.
- David C. Plummer, ["An Ethernet Address Resolution Protocol"](https://www.rfc-editor.org/rfc/rfc826.html), RFC 826, November 1982: the author and date, 48-bit Ethernet addresses vs 32-bit Internet, 16-bit Chaos and 8-bit PUP addresses, growing Ethernet use, one standard generalized for other networks, broadcast requests and the translation table ("The Problem", "Motivation", "Notes"; Address Resolution Protocol and its fold).
- [RFC 1027](https://www.rfc-editor.org/rfc/rfc1027.html): proxy ARP, October 1987, for hosts that don't support subnets.
- [RFC 4861 §2.3 and §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1): Neighbor Discovery corresponds to ARP; solicited-node groups (multicast fold).
- [RFC 5227](https://www.rfc-editor.org/rfc/rfc5227.html): ARP probes, announcements and address conflict detection.
- [RFC 4861 §7.3](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.3): the neighbor reachability states Linux also uses for ARP.
- [Linux ip-sysctl: neighbor settings](https://docs.kernel.org/networking/ip-sysctl.html): `base_reachable_time_ms`, `delay_first_probe_time`, `ucast_solicit`, `proxy_arp`.
- [Nokia SR Linux Interfaces Guide, IPv4 ARP and IPv6 ND](https://documentation.nokia.com/srlinux/26-7/books/interfaces/ipv4-arp-ipv6-nd.html): dynamic ARP entries expire after 4 hours (14,400 seconds) by default, set per subinterface.
- [Cisco, Proxy ARP (Document ID 13718)](https://www.cisco.com/c/en/us/support/docs/ip/dynamic-address-allocation-resolution/13718-5.html): proxy ARP is enabled by default on Cisco IOS interfaces (proxy ARP fold).
- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.4): IPv4 multicast to `01:00:5e` MAC mapping, low 23 bits; [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464.html#section-7): IPv6 multicast to `33:33` plus the last 32 bits (multicast fold).
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): short packets are padded to Ethernet's minimum frame size (ARP reception fold).
- [RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html): VRRP and gratuitous ARP on failover.
- J. Mogul and J. Postel, ["Internet Standard Subnetting Procedure"](https://www.rfc-editor.org/rfc/rfc950.html), RFC 950, August 1985, §1 Motivation: the two-level model, why organizations needed several cables, and the three choices with their disadvantages (subnets and CIDR fold)
- [RFC 4632 §2 and §3](https://www.rfc-editor.org/rfc/rfc4632.html#section-2): the Routing and Addressing group (November 1991) and its problems; classless prefixes, RFC 1519, meant to last three to five years (subnets and CIDR fold)
- [RFC 1918 §1](https://www.rfc-editor.org/rfc/rfc1918.html#section-1): the cost of renumbering between private and public addresses (private addresses)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html), Notes and Packet format: designed for the DEC/Intel/Xerox 10 Mbit/s Ethernet and generalized for other hardware; the length fields redundant in theory (ARP message, ARP fold)
