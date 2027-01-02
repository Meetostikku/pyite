# Subnetting by hand

## Introduction

**What subnetting is.** When a network is built, it's given a block of addresses, for example `192.168.50.0/24`. It almost
never uses that block as one big network. Instead it cuts it into smaller pieces, called
**subnets**: one for each team, one for guests, and tiny ones for the links between routers.

Working out those pieces is called **subnetting**, and you'll do it in many labs. This lesson
teaches it slowly, one step at a time:

1. It starts with the simplest splits, the old classes A, B and C, written out in all 32 bits.
2. Then it moves the line inside a byte, which is real subnetting.
3. It shows a shortcut that gives the same answers in your head.
4. It ends with fitting subnets of different sizes into one block.

**Where it came from.** Subnets were written by engineers answering a specific pain. The Request
for Comments (RFC) that defined them, RFC 950 (August 1985), is by
J. Mogul and J. Postel. It explains why a campus ends up with several local area networks (LANs): different technologies,
limits on cable length and host count, congestion, and buildings too far apart for one cable.

It weighs three choices and rejects a separate network number for every cable, because that would
explode the size of Internet routing tables, at a time when some gateways had little room for
them. Explicit subnets cost a change to Internet Protocol (IP) software, but a small one, and they left hosts on
networks without subnets untouched ([RFC 950 §1](https://www.rfc-editor.org/rfc/rfc950.html#section-1)).

**Where this lesson fits.** This is the last lesson of the module "Before the first lab". It uses
the binary and the masks of `start-bits-binary-hex`, and the LANs and routers of
`start-what-a-network-is`. The section "Start simple: classes A, B and C" and its fold tell how the
Internet moved from fixed classes to subnets and then to classless routing.

## Before you start

This lesson assumes three things from the earlier lessons of this module:

- **Binary:** converting a byte between decimal and binary, and what a mask is. If binary is new to
  you, read `start-bits-binary-hex` first.
- **LANs and routers:** a broadcast reaches every host on its LAN and stops at the router, and a host
  hands traffic for other networks to its gateway.
- **Routing tables:** a router looks up each packet's destination and uses the most precise match.

## Why cut a network into subnets

Picture a company that puts all 200 of its devices in one local area network (LAN). Every time
one device sends a broadcast, all 199 others have to stop and read it. A misbehaving laptop can
disturb everyone. And guests on the Wi-Fi sit on the same network as the payroll computers, with
nothing between them.

Now cut the block into subnets, one per group, and join them with a router. Broadcasts stay inside
their own subnet. And traffic between groups has to pass through the router, so the router can
decide who may talk to whom: guests can reach the Internet but not payroll.

```play
zoom: next
say: >-
  When a network is built, it's given a block of addresses, for example 192.168.50.0/24. Picture a company
  that puts all 200 of its devices in one local area network, a LAN. Every time one device sends a
  broadcast, all 199 others have to stop and read it. A misbehaving laptop can disturb everyone. And guests
  on the Wi-Fi sit on the same network as the payroll computers, with nothing between them. So the block is
  cut into smaller pieces, called subnets: one for each team, one for guests, and tiny ones for the links
  between routers. Working out those pieces is called subnetting.
mark: [192.168.50.0/24, ~, ~, ~, ~, [sales, eng, guests, links], ~]
```

```mermaid
flowchart TD
  B["192.168.50.0/24"] --> S["sales"]
  B --> E["eng"]
  B --> G["guests"]
  B --> L["links"]
```

It's like turning one big open-plan hall into rooms with doors. The building's street address
doesn't change, but each room gets its own range of numbers, and the walls keep the noise in.

```play
show: next
say: >-
  Now cut the block into subnets, one per group, and join them with a router. Here there are three: sales,
  payroll and guests. A sales laptop sends a broadcast. Everyone in the sales subnet hears it, but the router
  doesn't copy broadcasts into the other subnets, so broadcasts stay inside their own subnet. A guest opens a
  web page. Traffic between subnets has to pass through the router, and its rule allows guests out to the
  Internet. Now the guest tries the payroll computer. The router reads the destination, matches the block
  rule, and drops it. On one flat LAN there would have been nothing in between. It's like turning one big
  open-plan hall into rooms with doors: each room gets its own range of numbers, and the walls keep the
  noise in.
card: [0, ~, 1, ~, 2, ~, 3, ~, ~, ~]
mark: [router, [sales .10, payroll .70, guest .200], sales .10, router, guest .200, [Internet, allow], payroll .70, [payroll subnet, block], (none), ~]
```

```show
title: Subnets keep broadcasts in and let the router choose
text: The company's /24 is cut into three subnets joined by one router.
simplifies: Each subnet is drawn as one host; real ones hold dozens. The router's rule is shown as one line.
stage:
  nodes:
    r1: {at: [250, 130], label: router}
    sales: {at: [40, 40], kind: host, label: sales .10}
    payroll: {at: [40, 220], kind: host, label: payroll .70}
    guest: {at: [460, 40], kind: host, label: guest .200}
    isp: {at: [460, 220], label: Internet}
  links:
    - {a: r1, b: sales, a_if: sales, label: .0/26}
    - {a: r1, b: payroll, a_if: payroll, label: .64/26}
    - {a: r1, b: guest, a_if: guests, label: .192/26}
    - r1-isp
tables:
  "r1: rule for guests":
    columns: [destination, action]
    rows: [[Internet, allow], [payroll subnet, block]]
simulate:
  - caption: A sales laptop sends a broadcast. Everyone in the sales subnet hears it, but the router doesn't copy broadcasts into the other subnets.
    send: [{from: sales, to: r1, label: broadcast, color: "#1c7ed6", drop: stays in sales}]
  - caption: A guest opens a web page. Traffic between subnets must pass through the router, and its rule allows guests out to the Internet.
    send: [{path: [guest, r1, isp], label: "dst: web site", color: "#e8590c"}]
  - caption: The guest tries the payroll computer. The router reads the destination, matches the block rule, and drops it. On one flat LAN there would have been nothing in between.
    send: [{path: [guest, r1, payroll], label: "dst: payroll .70", color: "#e8590c", drop: guests blocked}]
```

```quiz
question: "Why does cutting one big LAN into subnets let the company stop guests reaching payroll?"
choices:
  - text: "Traffic between subnets has to cross the router, which can check each packet's destination and refuse it"
    correct: true
    why: "Devices on one subnet reach each other directly through switches. Put them in different subnets and the router sits in the path, where a rule can block them."
  - text: "Subnets encrypt their traffic"
    why: "Subnetting doesn't encrypt anything. It only decides which addresses are on the same LAN."
  - text: "Guests can't see broadcasts any more, so they can't find payroll"
    why: "Keeping broadcasts in is a real benefit, but a guest who knows payroll's address could still send to it without a rule at the router."
```

## Network bits and host bits

An Internet Protocol version 4 (IPv4) address is 32 bits, written as four bytes. The **prefix
length**, the number after the slash, says how many of those bits, counting from the left, name the
**network**. The remaining bits are **host bits**: they number the individual devices on that
network.

In `192.168.50.70/24`, the first 24 bits (`192.168.50`) name the network and the last 8 bits (`70`)
name one device on it. Every device whose first 24 bits match is on the same network.

```play
zoom: next
say: >-
  An Internet Protocol version 4 address, IPv4 for short, is 32 bits, written as four bytes. Take
  192.168.50.70/24. The number after the slash is the prefix length. It says how many of the bits, counting
  from the left, name the network. Here the first 24 bits, the bytes 192, 168 and 50, name the network. The
  remaining bits are host bits: they number the individual devices on that network. Here the last 8 bits,
  70, name one device. Every device whose first 24 bits match is on the same network.
mark: [["192", "168", "50", "70"], ~, (none), "network: 24 bits", ["192", "168", "50", "network: 24 bits"], host, ["70", host], "network: 24 bits"]
```

```mermaid
block-beta
  columns 4
  a["192"] b["168"] c["50"] d["70"]
  n["network: 24 bits"]:3 h["host"]:1
```

```play
show: next
think: 4
wait: 1
say: >-
  Watch a host use that rule. Host 192.168.50.70/24 sends twice, and each time it compares the first 24 bits
  of the destination with its own. First, 192.168.50.9. Its first three bytes are 192, 168 and 50, the same
  as the host's own, so it's on this LAN and the packet goes straight there. Next, 192.168.51.9. Does that
  one go straight there too?
card: [0, ~, 1, ~, ~, ~]
mark: [192.168.50.70/24, ~, 192.168.50.9, "yes", 192.168.50.70/24, ~]
```

```show
title: Matching network bits means same network
text: Host 192.168.50.70/24 sends twice. It compares the first 24 bits of each destination with its own.
simplifies: The comparison is shown byte by byte because /24 ends exactly on a byte. The Address Resolution Protocol (ARP) lookups for MAC addresses, and the replies, are left out.
stage:
  nodes:
    h70: {at: [40, 130], kind: host, label: 192.168.50.70/24}
    sw: {at: [240, 130], kind: switch}
    h9: {at: [440, 30], kind: host, label: 192.168.50.9}
    gw: {at: [440, 230], label: gateway .1}
  links: [h70-sw, sw-h9, sw-gw]
tables:
  "h70: first 24 bits":
    columns: [address, network bits, same as mine]
    rows: [[192.168.50.70, 192.168.50, "-"]]
simulate:
  - caption: Destination 192.168.50.9. Its first 24 bits are 192.168.50, the same as the host's own, so it's on this LAN and goes straight there.
    tables: {"h70: first 24 bits": {set: [[192.168.50.9, 192.168.50, "yes"]]}}
    send: [{path: [h70, sw, h9], label: "dst .50.9", color: "#e8590c"}]
  - caption: Destination 192.168.51.9. Its network bits are 192.168.51, which differ, so the host hands the packet to its gateway.
    tables: {"h70: first 24 bits": {set: [[192.168.51.9, 192.168.51, "no"]]}}
    send: [{path: [h70, sw, gw], label: "dst .51.9", color: "#e8590c"}]
```

```play
show: Matching network bits means same network
say: >-
  No. Its third byte is 51, so its network bits differ from the host's, and the host hands the packet to its
  gateway instead.
card: [2, ~]
mark: [gateway .1, ["no", gateway .1]]
```

## Start simple: classes A, B and C

The easiest splits are the ones that fall exactly between two bytes. When IPv4 was designed, in
1981, those were the only splits allowed. Every network was one of three **classes**, and the
class decided where the line went:

```play
zoom: next
say: >-
  The easiest splits are the ones that fall exactly between two bytes. When IPv4 was designed, in 1981, those
  were the only splits allowed. Every network was one of three classes, and the class decided where the line
  went. Class A kept only the first byte as network, a slash 8, with over 16 million addresses in each
  network. Class B kept the first two bytes, a slash 16, with 65,536 addresses. Class C kept the first three
  bytes, a slash 24, with 256. You could tell the class from the first byte alone: 1 to 126 for class A, 128
  to 191 for class B, and 192 to 223 for class C. In class A, 0 and 127 were set aside: 127 is the host's
  own loopback address, such as 127.0.0.1.
mark: [(none), ~, [A, B, C], [A, first byte, /8, "16,777,216"], [B, first two bytes, /16, "65,536"], [C, first three bytes, /24, "256"], ["1 to 126", "128 to 191", "192 to 223"], "1 to 126"]
```

| Class | Network part | Prefix | Subnet mask | First byte | Addresses in each |
|---|---|---|---|---|---|
| A | first byte | /8 | `255.0.0.0` | 1 to 126 | 16,777,216 |
| B | first two bytes | /16 | `255.255.0.0` | 128 to 191 | 65,536 |
| C | first three bytes | /24 | `255.255.255.0` | 192 to 223 | 256 |

You could tell the class from the first byte alone, and the binary shows why. A class A address
always starts with the bit `0`, a class B with `10`, and a class C with `110`. Those leading bits
were how computers knew where the network part ended.

A few first bytes were special. In class A, `0` and `127` were set aside: `0.0.0.0/8` means "this
network", and `127.0.0.0/8` is the host's own **loopback** address, such as `127.0.0.1` (Request
for Comments (RFC) 1122 §3.2.1.3). First bytes `224`–`239` were class D, for multicast (one sender
to a group). First bytes `240`–`255` were class E, reserved.

```play
show: next
say: >-
  Here three packets arrive at an old classful router. The
  first is for 10.20.30.40. In binary, 10 starts with a zero, so it's class A, and only the first byte is
  network: 10.0.0.0. The second is for 172.16.30.40. 172 starts with one zero, so it's class B, and two
  bytes are network: 172.16.0.0. The third is for 192.168.50.70. 192 starts with one one zero, so it's class
  C, and three bytes are network: 192.168.50.0. So a class A address always starts with the bit zero, a
  class B with one zero, and a class C with one one zero. Those leading bits were how computers knew where
  the network part ended.
card: [0, 1, ~, 2, ~, 3, ~, {still: 3}, ~]
mark: [classful router, 10.20.30.40, ["0", A, 10.0.0.0], 172.16.30.40, ["10", B, 172.16.0.0], 192.168.50.70, ["110", C, 192.168.50.0], ["0", "10", "110"], [A, B, C]]
```

```show
title: A 1981 router reads the class from the first bits
text: Three packets arrive at an old classful router. It finds each network from the leading bits of the first byte.
simplifies: Classful routing is history; today's routers use the prefix length instead (CIDR, below). The router's other links are left out.
stage:
  nodes:
    src: {at: [60, 130], kind: host, label: sender}
    r: {at: [440, 130], label: classful router}
  links: [src-r]
tables:
  "r: class of each destination":
    columns: [destination, first byte, leading bits, class, network]
    rows: []
simulate:
  - caption: "Destination 10.20.30.40. 10 is 00001010: it starts with 0, so class A. Only the first byte is network."
    send: [{from: src, to: r, label: "dst 10.20.30.40", color: "#e8590c"}]
    tables: {"r: class of each destination": {set: [[10.20.30.40, "00001010", "0", A, 10.0.0.0]]}}
  - caption: "Destination 172.16.30.40. 172 is 10101100: it starts with 10, so class B. Two bytes are network."
    send: [{from: src, to: r, label: "dst 172.16.30.40", color: "#e8590c"}]
    tables: {"r: class of each destination": {set: [[172.16.30.40, "10101100", "10", B, 172.16.0.0]]}}
  - caption: "Destination 192.168.50.70. 192 is 11000000: it starts with 110, so class C. Three bytes are network."
    send: [{from: src, to: r, label: "dst 192.168.50.70", color: "#e8590c"}]
    tables: {"r: class of each destination": {set: [[192.168.50.70, "11000000", "110", C, 192.168.50.0]]}}
```

### The subnet mask

Every network also has a **subnet mask**: a second 32-bit number, written with dots just like an
address, that marks which part of the address is the network. Each class has its own:

```play
zoom: next
say: >-
  Every network also has a subnet mask: a second 32-bit number, written with dots just like an address,
  that marks which part of the address is the network. Each class has its own. Class A's is 255.0.0.0,
  class B's is 255.255.0.0, and class C's is 255.255.255.0. A mask has a one above every network bit and a zero above every host bit. 255.255.255.0 is 24
  ones, so it says the same as slash 24.
mark: [(none), [A, B, C], ["255.0.0.0", "255.255.0.0", "255.255.255.0"], ~, "255.255.255.0"]
```

| Class | Subnet mask |
|---|---|
| A | `255.0.0.0` |
| B | `255.255.0.0` |
| C | `255.255.255.0` |

Why 255 and 0? In binary, 255 is `11111111` and 0 is `00000000`. A mask has a `1` above every
network bit and a `0` above every host bit. So a `255` in the mask means "this whole byte is
network", and a `0` means "this whole byte is host". `255.255.255.0` is 24 ones, so it says the
same as `/24`.

The mask is how you find the two special addresses of any network, by reading it byte by byte:

```play
zoom: next
say: >-
  The mask is how you find the two special addresses of any network, the network address and the broadcast
  address, by reading it byte by byte. Where the mask byte is 255, a network byte, copy the address byte
  into both. Where it's 0, a host byte, write 0 for the network address and 255 for the broadcast.
mark: [[Network address, Broadcast address], ["255 (network byte)", copy the address byte], ["0 (host byte)", write 0, write 255]]
```

| Where the mask is | Network address | Broadcast address |
|---|---|---|
| `255` (network byte) | copy the address byte | copy the address byte |
| `0` (host byte) | write `0` | write `255` |

The **network address** names the network; the **broadcast address** reaches every device on it.

### One example from each class

Here's one address from each class, written out in all 32 bits, with its mask on the top row. In
each table, the line between the "Network bits" and "Host bits" columns is the split. Look at the mask row first: ones over the
network bits, zeros over the host bits. The network bits are the same in every row below it. Setting
all the host bits to `0` gives the network address; setting them all to `1` gives the broadcast
address.

**Class A: `10.20.30.40/8`.** Only the first byte is the network. The other three bytes, 24 bits,
are host bits.

```play
zoom: next
say: >-
  Here's one address from each class, written out in all 32 bits, with its mask on the top row. Class A
  first: 10.20.30.40/8. The mask has ones over the first byte, the network bits, and zeros over the other
  three bytes, the host bits. The network bits are the same in every row below it. Set all the host bits to
  zero and you get the network address, 10.0.0.0. Set them all to one and you get the broadcast address,
  10.255.255.255. Because the line sits exactly after the first byte, you don't even need the binary: keep
  the first byte, 10, and turn the other three into zeros, or into 255s.
mark: [Mask, 10.20.30.40, ["11111111", "00000000.00000000.00000000"], "00001010", 10.0.0.0, [10.255.255.255, "11111111.11111111.11111111"], [255.0.0.0, 10.0.0.0, 10.255.255.255]]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Mask | `11111111` | `00000000.00000000.00000000` | `255.0.0.0` |
| Address | `00001010` | `00010100.00011110.00101000` | `10.20.30.40` |
| Network (host bits → 0) | `00001010` | `00000000.00000000.00000000` | `10.0.0.0` |
| Broadcast (host bits → 1) | `00001010` | `11111111.11111111.11111111` | `10.255.255.255` |

Because the line sits exactly after the first byte, you don't even need the binary. The mask
`255.0.0.0` says: keep the first byte, `10`. For the network address, the three `0` bytes of the
mask become `0`, giving `10.0.0.0`. For the broadcast, they become `255`, giving `10.255.255.255`. One
class A network holds over 16 million addresses.

**Class B: `172.16.30.40/16`.** The first two bytes are the network, and the last two, 16 bits,
are host bits.

```play
zoom: next
say: >-
  Class B: 172.16.30.40/16. The mask 255.255.0.0 keeps the first two bytes, 172 and 16. The two zero bytes
  become 0 for the network address, 172.16.0.0, and 255 for the broadcast, 172.16.255.255.
mark: [172.16.30.40, [255.255.0.0, "10101100.00010000"], [172.16.0.0, 172.16.255.255]]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Mask | `11111111.11111111` | `00000000.00000000` | `255.255.0.0` |
| Address | `10101100.00010000` | `00011110.00101000` | `172.16.30.40` |
| Network (host bits → 0) | `10101100.00010000` | `00000000.00000000` | `172.16.0.0` |
| Broadcast (host bits → 1) | `10101100.00010000` | `11111111.11111111` | `172.16.255.255` |

The mask `255.255.0.0` keeps the first two bytes, `172.16`. The two `0` bytes become `0` for the
network address, `172.16.0.0`, and `255` for the broadcast, `172.16.255.255`. A class B network holds
65,536 addresses.

**Class C: `192.168.50.70/24`.** The first three bytes are the network, and only the last byte,
8 bits, is for hosts.

```play
zoom: next
say: >-
  Class C: 192.168.50.70/24. The mask 255.255.255.0 keeps the first three bytes, and only the last byte, 8
  bits, is for hosts. That byte becomes 0 for the network address, 192.168.50.0, and 255 for the broadcast,
  192.168.50.255. A class C network holds 256 addresses, of which 254 can go to devices.
mark: [192.168.50.70, [255.255.255.0, "11111111.11111111.11111111"], [192.168.50.0, 192.168.50.255], (none)]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Mask | `11111111.11111111.11111111` | `00000000` | `255.255.255.0` |
| Address | `11000000.10101000.00110010` | `01000110` | `192.168.50.70` |
| Network (host bits → 0) | `11000000.10101000.00110010` | `00000000` | `192.168.50.0` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010` | `11111111` | `192.168.50.255` |

The mask `255.255.255.0` keeps the first three bytes, `192.168.50`. The last byte becomes `0` for
the network address and `255` for the broadcast. A class C network holds 256 addresses, of which 254
can go to devices.

```play
zoom: next
say: >-
  Classes came in only three sizes, and the jumps between them were huge. A company with 1,000 computers was
  too big for a class C, so it got a class B and left over 64,000 addresses unused. As the Internet grew,
  addresses ran short and router tables ballooned. In September 1993, RFC 1519 proposed Classless
  Inter-Domain Routing, CIDR, as a short-term strategy. With CIDR the line can go after any bit, and the
  prefix length after the slash says where. That's what the rest of this lesson does, though people still
  say "a class C" when they mean a slash 24.
mark: [(none), ["1,000 computers", "class C: 256, too small", "class B: 65,536, over 64,000 unused"], (none), "CIDR, 1993: the line can go after any bit", ~, (none)]
```

**Why classes went away.** Classes came in only three sizes, and the jumps between them were huge.
A company with 1,000 computers was too big for a class C, so it got a class B and left over 64,000
addresses unused. RFC 1519 names two problems: class B space was running out, and routing tables
were growing beyond what software, hardware and people could manage
([RFC 1519 §1](https://www.rfc-editor.org/rfc/rfc1519.html#section-1)).

RFC 1519 (1993), later obsoleted by RFC 4632, proposed **Classless Inter-Domain Routing (CIDR)**
against these scaling problems. With CIDR the line can go after *any* bit, and the prefix length says
where. Writing it after a slash, like `/22` or `/26`, is called **CIDR notation**. That's what the
rest of this lesson does. The old names survive in conversation: people still say "a class C" when
they mean a `/24`.

```mermaid
flowchart LR
  N["1,000 computers"] --> C["class C: 256, too small"]
  N --> B["class B: 65,536, over 64,000 unused"]
  N --> X["CIDR, 1993: the line can go after any bit"]
```

<details class="deeper"><summary>Going deeper: from classes to subnets to CIDR, and why it mattered</summary>

Classes were themselves a fix for something narrower. The Internet Protocol specification before
RFC 791, RFC 760 from January 1980, split every address the same way: a one-octet network number
followed by a three-octet local address
([RFC 760 §2.3](https://www.rfc-editor.org/rfc/rfc760.html#section-2.3)). One octet allows at most 256
networks.

RFC 791 gives the reason for classes in one sentence: to allow for the large number of
small to intermediate sized networks, the address is coded to give a few networks with many hosts,
a moderate number with a moderate number of hosts, and many networks with few hosts
([RFC 791 §3.2](https://www.rfc-editor.org/rfc/rfc791.html#section-3.2)).

The move away from classes happened in two steps, and both are still visible in old documentation.

1. **Subnetting inside a class (1985, RFC 950).** Organizations with a class A or B network wanted
   to cut it up internally. So RFC 950 let them add a subnet mask that moved the line further right
   *inside their own network*. The outside world still saw one classful network.

   RFC 950 said the all-zeros and all-ones values of the subnet field should not be assigned to actual subnets, to preserve the meaning of "this" and "all"
   addresses ([RFC 950](https://www.rfc-editor.org/rfc/rfc950.html)). RFC 1878 (1995) calls that practice obsolete: modern software can use all subnets
   ([RFC 1878](https://www.rfc-editor.org/rfc/rfc1878.html)). This lesson uses them.
2. **Classless routing (1993, RFC 1519, now RFC 4632).** By the early 1990s two problems were
   urgent. Class B networks were running out, because a class C is too small and a class B too large for most organizations
   ([RFC 1519 §1](https://www.rfc-editor.org/rfc/rfc1519.html#section-1)). And routing tables were growing beyond the
   ability of software, hardware and people to manage; separate class C networks could not be aggregated until a protocol that handles arbitrary
   network and mask pairs was deployed.

   CIDR solved both at once: hand out blocks of exactly the right size (a /22, a /20), and let providers
   announce one short prefix covering all their customers.

RFC 1519 (September 1993), the CIDR plan, is by V. Fuller, T. Li, J. Yu and K. Varadhan. It
expected the class B shortage and routing-table growth to become critical within one to three
years. It called itself a short-term strategy, meant to stay viable for at least three years until
a long-term solution was deployed, and left the eventual exhaustion of the 32-bit address space to
that longer-term work ([RFC 1519 §1](https://www.rfc-editor.org/rfc/rfc1519.html#section-1)). The
short-term plan is the one this whole lesson uses.

CIDR bought time, but not forever. The central pool of unallocated IPv4 addresses ran out on
3 February 2011 ([American Registry for Internet Numbers](https://www.arin.net/vault/blog/2011/02/03/iana-ipv4-free-pool-depletion/)). The regional registries then ran out one after another; the RIPE NCC, the European registry,
ran out on 25 November 2019 and noted the emergence of an IPv4 transfer market
([RIPE NCC](https://www.ripe.net/publications/news/about-ripe-ncc-and-ripe/the-ripe-ncc-has-run-out-of-ipv4-addresses)).

The Internet routing table carries over a million IPv4 prefixes: the CIDR Report, which measures it daily, counted about
1.09 million in December 2026.

</details>

```quiz
question: "Under the old classes, what network is 172.16.30.40 on, and how do you know?"
choices:
  - text: "172.16.0.0, because the first byte starts with the bits 10, which makes it class B with a /16 mask"
    correct: true
    why: "The leading bits of the first byte set the class, and the class set the mask: class B keeps two bytes as network."
  - text: "172.0.0.0, because every address's network is its first byte"
    why: "That's only class A, whose first bit is 0. 172 starts with 10, so it's class B."
  - text: "172.16.30.0, because networks always end in .0"
    why: "A class B network ends in .0.0: two whole bytes are host bits. Ending in .0 doesn't make a /24."
```

```quiz
question: "A company with 1,000 computers asked for addresses in 1990. Why was that wasteful?"
choices:
  - text: "A class C was too small (254 hosts), so it got a class B of 65,536 addresses and left over 64,000 unused"
    correct: true
    why: "Classes came in three sizes only. CIDR fixed this by letting the line go after any bit, so the company could get a /22 of 1,024 addresses."
  - text: "It got four class A networks"
    why: "A single class A holds over 16 million addresses; nobody needed four for 1,000 computers."
  - text: "Classes couldn't hold more than 254 computers"
    why: "Class B held 65,534 usable hosts and class A over 16 million. The problem was the gaps between sizes."
```

## Private and special-use address blocks

Before cutting blocks into subnets, notice which addresses appear in every example and lab. RFC
1918 reserves three blocks for **private** networks. Anyone may use them inside an enterprise, and packets using them should not be forwarded across links between enterprises
([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)):

```play
zoom: next
say: >-
  Before cutting blocks into subnets, notice which addresses appear in every example and lab. RFC 1918
  reserves three blocks for private networks. Anyone may use them inside a home, office or data center, and
  Internet providers are expected to filter out routes to them. 10.0.0.0/8 runs from 10.0.0.0 to
  10.255.255.255, and large enterprises, data centers and point-to-point links use it. 172.16.0.0/12 runs
  from 172.16.0.0 to 172.31.255.255, for medium networks and container platforms. And 192.168.0.0/16, from
  192.168.0.0 to 192.168.255.255, is what home routers and small office LANs use.
mark: [(none), [10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16], ~, [10.0.0.0/8, "10.0.0.0 – 10.255.255.255"], [172.16.0.0/12, "172.16.0.0 – 172.31.255.255"], [192.168.0.0/16, "192.168.0.0 – 192.168.255.255"]]
```

| Block | Range | Size (RFC 1918 §3) |
|---|---|---|
| `10.0.0.0/8` | `10.0.0.0` – `10.255.255.255` | one class A, 16,777,216 addresses |
| `172.16.0.0/12` | `172.16.0.0` – `172.31.255.255` | 16 class Bs, 1,048,576 addresses |
| `192.168.0.0/16` | `192.168.0.0` – `192.168.255.255` | 256 class Cs, 65,536 addresses |

Three other special blocks:

```play
zoom: next
say: >-
  Three other special blocks show up regularly in captures and in router output. 127.0.0.0/8 is loopback:
  it always points back to the host itself. 169.254.0.0/16 is link-local: an address a host picks for itself
  when it cannot reach a server to hand one out. And 100.64.0.0/10 is shared address space for carrier-grade
  Network Address Translation, NAT, inside Internet providers. NAT lets many devices share one address.
mark: [[127.0.0.0/8, 169.254.0.0/16, 100.64.0.0/10], 127.0.0.0/8, 169.254.0.0/16, 100.64.0.0/10, ~]
```

| Block | What it is |
|---|---|
| `127.0.0.0/8` | **loopback**: it always points back to the host itself |
| `169.254.0.0/16` | **link-local** (RFC 3927): an address a host picks for itself when it cannot reach a server to hand one out |
| `100.64.0.0/10` | shared address space for carrier-grade Network Address Translation (NAT) inside Internet providers (RFC 6598) |

NAT, which `start-what-a-network-is` introduces, lets many devices share one address.

RFC 1918 states the trade-off openly. The obvious advantage is conserving globally unique addresses where
uniqueness isn't needed; an organization also gains room to lay out its network generously. The
drawbacks are about renumbering. A private network that later needs direct Internet connectivity
may have to renumber, and when two companies that both used private space merge, some of their
addresses may clash ([RFC 1918 §4](https://www.rfc-editor.org/rfc/rfc1918.html#section-4)).

The RFC also gives a safety reason. Enterprises not yet connected to the Internet had sometimes used
address space without getting it assigned, in some cases space already assigned to other
enterprises. That could cause very serious problems once they connected, and private space is a
safe choice for them.

<details class="deeper"><summary>Going deeper: the other special-use blocks you'll meet</summary>

RFC 1918 (February 1996) is by Y. Rekhter, B. Moskowitz, D. Karrenberg,
G. J. de Groot and E. Lear.

All the special blocks are listed in one registry (RFC 6890). Beyond the ones above, these turn up
often enough to recognize on sight:

| Block | What it is | Where you'll see it |
|---|---|---|
| `0.0.0.0/8` | "this network"; `0.0.0.0` alone means "no address yet" or "any address" | the source of a Dynamic Host Configuration Protocol (DHCP) request, as an initialization source address (RFC 1122 §3.2.1.3); a server listening on all interfaces |
| `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` | documentation only, never used on a real network (RFC 5737) | books, RFCs and the examples in `start-what-a-network-is` |
| `198.18.0.0/15` | network benchmarking (RFC 2544) | test equipment |
| `224.0.0.0/4` | multicast, one sender to a group (old class D) | routing protocols such as Open Shortest Path First (OSPF) use `224.0.0.5` |
| `240.0.0.0/4` | reserved for future use (old class E, RFC 1112) | not for ordinary use |
| `255.255.255.255/32` | the **limited broadcast**: every host on this link, never routed | a host that doesn't know its own subnet yet |

The documentation blocks exist so that an example never points at somebody's real network: RFC 5737
says designated ranges "reduce the likelihood of conflicts and confusion". RFC 5737 (2010) says RFC 1166 (1990) reserved
`192.0.2.0/24` and adds the other two. Use the documentation blocks in
your own diagrams and runbooks.

</details>

```play
show: next
say: >-
  Here are two of them in action. A home laptop sends a request with source 192.168.1.10, a private RFC 1918
  address. Internet providers are expected to filter out routes to private addresses. So the home router's
  NAT rewrites the private source to its one public address, and the provider will carry the packet. Now a
  printer asks for an address, but the service that hands them out is switched off, so no answer comes. So
  the printer picks a link-local address in 169.254.0.0/16 for itself. It can talk to devices on its own
  link, but nothing is routed for it: a link-local address is a sure sign a device never got a real address.
card: [0, 1, ~, 2, 3, 4, ~]
mark: [(none), 192.168.1.10, provider, [home router, NAT], printer, 169.254.7.9, ~]
```

```show
title: Private and link-local addresses in action
text: A home laptop with a private address, and a printer that never got an address handed to it.
simplifies: The provider's network is one router and NAT is one step; it's explained properly in services-nat.
stage:
  nodes:
    laptop: {at: [40, 60], kind: host, label: 192.168.1.10}
    printer: {at: [40, 220], kind: host, label: printer}
    home: {at: [250, 130], label: home router}
    isp: {at: [460, 130], label: provider}
  links: [laptop-home, printer-home, {a: home, b: isp, a_if: outside}]
simulate:
  - caption: The laptop sends a request with source 192.168.1.10, a private RFC 1918 address. Internet providers are expected to filter out routes to private addresses.
    send: [{from: laptop, to: home, label: "src 192.168.1.10", color: "#e8590c"}]
  - caption: The home router's NAT rewrites the private source to its one public address, so the provider will carry the packet.
    send: [{from: home, to: isp, label: "src public addr", color: "#e8590c"}]
    ports: {home:outside: {text: NAT, tone: info}}
  - caption: The printer asks for an address, but the address-handing service is switched off, so no answer comes.
    send: [{from: printer, to: home, label: "address please?", color: "#1c7ed6", drop: no answer}]
  - caption: The printer picks a link-local address in 169.254.0.0/16 for itself. It can talk to devices on its own link, but nothing is routed for it, a sure sign it never got a real address.
    ports: {printer:home: {text: 169.254.7.9, tone: warn}}
```

```quiz
question: "A laptop shows the address 169.254.33.7. What does that tell you?"
choices:
  - text: "It couldn't reach a server to hand it an address, so it picked a link-local one for itself"
    correct: true
    why: "169.254.0.0/16 is link-local (RFC 3927). It works on the local link only, so the laptop won't reach the Internet until it gets a real address."
  - text: "It has a public Internet address"
    why: "169.254.0.0/16 is special-use and never routed, so it's no public address."
  - text: "It's using the loopback address"
    why: "Loopback is 127.0.0.0/8, which always points back at the host itself."
```

## The network and broadcast addresses

Every subnet sets aside two of its addresses, and neither can be given to a device:

- **The network address** has every host bit set to `0`. It's the first address, and it names the
  subnet itself, the way a street name names the whole street rather than one house.
- **The broadcast address** has every host bit set to `1`. It's the last address, and a message
  sent to it goes to every device on the subnet, like shouting down the street.

Everything in between is **usable**: those addresses go to computers, printers, phones and the
router. That's why a `/26` has 62 usable hosts, not 64, as you'll see in the table next.

```play
zoom: next
say: >-
  Every subnet sets aside two of its addresses, and neither can be given to a device. The network address
  has every host bit set to zero. It's the first address, and it names the subnet itself, the way a street
  name names the whole street rather than one house. The broadcast address has every host bit set to one.
  It's the last address, and a message sent to it goes to every device on the subnet, like shouting down
  the street. Everything in between is usable: those addresses go to computers, printers, phones and the
  router.
mark: [(none), "host bitsall 0", ~, "host bitsall 1", ~, usable]
```

```mermaid
block-beta
  columns 3
  N["host bits<br/>all 0"] U["usable"] B["host bits<br/>all 1"]
```

```play
show: next
say: >-
  Take the subnet 192.168.50.64/26. ipcalc takes the address and prefix and prints the mask, the network
  and the broadcast. .64, with every host bit zero, names the subnet itself, so no device can use it. .127,
  with every host bit one, is the broadcast address: a packet sent there reaches every device on the
  subnet. That leaves .65 to .126 for devices: 64 minus 2, which is 62. That's why a slash 26 has 62 usable
  hosts, not 64.
card: [0, 1, 2, 3, 4, ~]
mark: [(none), [NETWORK=192.168.50.64, BROADCAST=192.168.50.127], ".64", ".127", ".65 to .126", "62 usable"]
```

```show
title: Network, broadcast and usable addresses on a /26
text: The subnet 192.168.50.64/26 runs from .64 to .127. ipcalc works out the two ends; the table says what each part is for.
simplifies: ipcalc's three lines only; the table gives the last byte, because the first three are copied unchanged.
scene:
  - {type: terminal, host: "user@host", from: "pyite/host, BusyBox ipcalc"}
  - type: table
    from: "python3 3.12 ipaddress on pyite/host: 192.168.50.64/26"
tables:
  "192.168.50.64/26":
    columns: [address, host bits, use]
    rows: []
simulate:
  - caption: ipcalc takes the address and prefix and prints the mask, the network and the broadcast.
    run:
      cmd: ipcalc -nbm 192.168.50.64/26
      out: |
        NETMASK=255.255.255.192
        BROADCAST=192.168.50.127
        NETWORK=192.168.50.64
      hl: {"NETWORK=192.168.50.64": info, "BROADCAST=192.168.50.127": info}
  - caption: .64, with every host bit 0, names the subnet itself, like a street name. No device can use it.
    tables: {"192.168.50.64/26": {set: [[".64", "000000", "network: not for a device"]]}}
    mark: {"192.168.50.64/26": {".64": warn}}
  - caption: .127, with every host bit 1, is the broadcast address. A packet sent there reaches every device on the subnet.
    tables: {"192.168.50.64/26": {set: [[".127", "111111", "broadcast: not for a device"]]}}
    mark: {"192.168.50.64/26": {".127": warn}}
  - caption: That leaves .65 to .126 for devices, 64 − 2 = 62 of them.
    tables: {"192.168.50.64/26": {set: [[".65 to .126", mixed, "62 usable"]]}}
    mark: {"192.168.50.64/26": {".65 to .126": ok}}
```

```play
zoom: next
say: >-
  Three special prefix lengths don't follow this subtract-two rule. A slash 31 has two addresses, both
  usable, with no network or broadcast address. On a cable with only two routers, neither is needed, so a
  slash 31 cuts router-link address use in half compared with a slash 30. A slash 32 is one single address,
  used to name one host, or a router's own loopback interface, in a routing table. And a slash 0 has no
  network bits at all, so 0.0.0.0/0 matches every IPv4 address. Routers use it for the default route: send
  anything I don't have a more specific route for this way.
mark: [[/31, /32, /0], [/31, "2, both usable"], a cable with only two routers, [/32, "a single host, or a router's own loopback"], [/0, every IPv4 address], the default route]
```

Three special prefix lengths don't follow the "subtract 2" rule:

- **`/31` (RFC 3021):** 2 addresses, both usable, with no network or broadcast address. On a cable
  with only two routers, neither is needed, so `/31` cuts router-link address use in half compared
  with a `/30`. You'll see `/31` links throughout the routing labs.
- **`/32`:** 1 address (0 host bits), used to name a single host or a router's own **loopback**
  interface in a routing table.
- **`/0`:** 0 network bits, matching *every* IPv4 address (`0.0.0.0/0`). Routers use it for the
  **default route** — "send anything I don't have a more specific route for this way".

| Prefix | Addresses | Used for |
|---|---|---|
| `/31` | 2, both usable | a cable with only two routers |
| `/32` | 1 | a single host, or a router's own loopback |
| `/0` | every IPv4 address | the default route |

<details class="deeper"><summary>Going deeper: two kinds of broadcast, and the attack that retired one</summary>

The broadcast address of a subnet (`192.168.50.127` for `.64/26`) is called a **directed
broadcast**. In principle, a host anywhere could address a packet to it, because routers had to forward directed broadcasts by default (RFC 2644). The routers would carry it
to that subnet as a normal packet, and the last router would then broadcast it onto the LAN. The
**limited broadcast** `255.255.255.255` only ever reaches the sender's own link.

Directed broadcasts were abused in the "Smurf" attack, described in Computer Emergency Response Team Advisory CA-98.01 in January 1998.
The attacker sent ping
requests to a big LAN's directed broadcast address with the victim's address forged as the source.
Every host on that LAN answered the victim at once, so one small packet became one reply per
host.

RFC 2644 (1999) changed the rule: routers must drop directed broadcasts by default. You'll
still find the setting on routers (on Cisco routers, `ip directed-broadcast`). Cisco has had it off
by default since its software release 12.0.

On a `/31`, RFC 3021 removes both special addresses. A link with exactly two ends has no use for a
broadcast: whatever one end sends can only be for the other. Both Linux and the routers in these
labs accept `/31` without complaint.

</details>

```quiz
question: "Why does a /30 between two routers have only 2 usable addresses?"
choices:
  - text: "It has 4 addresses; one is the network address and one the broadcast, leaving 2"
    correct: true
    why: "2 host bits make 4 addresses. All-zeros names the subnet and all-ones is the broadcast; neither can go to an interface."
  - text: "Routers can only use even addresses"
    why: "Any address that isn't the network or broadcast can go to a router, odd or even."
  - text: "Because /31 is the smallest subnet"
    why: "/31 (RFC 3021) is a special case with 2 usable addresses and no network or broadcast; /30 has 4 addresses of which 2 are usable."
```

## Subnetting: moving the line inside a byte

Classes only ever split between bytes. Classless addressing lets the line go anywhere, and that's
what subnetting uses. **Subnetting means making the prefix longer.** Start from a class C-sized
block, a `/24`. Take two bits away from the host part and give them to the network part, and `/24`
becomes `/26`. Those two bits can be set four ways: `00`, `01`, `10`
and `11`. Each pattern is a different subnet. So one `/24` turns into four `/26`s.

Here's the last byte of the first address in each of the four. The "Network bits" column holds
the two bits that moved to the network part. The six host bits are all `0`, because this is the
first address of each subnet:

```play
zoom: next
say: >-
  Classes only ever split between bytes. Classless addressing lets the line go anywhere, and that's what
  subnetting uses. Subnetting means making the prefix longer. Start from a slash 24. Take two bits away from
  the host part and give them to the network part, and the slash 24 becomes a slash 26. Those two bits can
  be set four ways: zero zero, zero one, one zero and one one. Each pattern is a different subnet, so one
  slash 24 turns into four slash 26s. Here's the last byte of the first address in each: the six host bits
  are all zero, because it's the first address. So the four subnets start at 192.168.50.0, 192.168.50.64,
  192.168.50.128 and 192.168.50.192.
mark: [(none), ~, ~, ~, Network bits, ["00", "01", "10", "11"], [Subnet 1, Subnet 2, Subnet 3, Subnet 4], "000000", [192.168.50.0, 192.168.50.64, 192.168.50.128, 192.168.50.192]]
```

| | Network bits | Host bits | Starts at |
|---|---|---|---|
| Subnet 1 | `00` | `000000` | `192.168.50.0` |
| Subnet 2 | `01` | `000000` | `192.168.50.64` |
| Subnet 3 | `10` | `000000` | `192.168.50.128` |
| Subnet 4 | `11` | `000000` | `192.168.50.192` |

Each subnet keeps only 6 host bits, so it's smaller: 6 bits count 2⁶ = 64 addresses. Every bit you
move halves the size of each subnet and doubles how many subnets you get:

```play
zoom: next
say: >-
  Each subnet keeps only six host bits, so it's smaller: six bits count two to the sixth, 64 addresses.
  Every bit you move halves the size of each subnet and doubles how many subnets you get. A slash 25 has
  128 addresses and fits twice into a slash 24, a slash 27 has 32 and fits eight times, and a slash 28 has
  16 and fits sixteen times. The usable count is two fewer, for the network and broadcast addresses, except
  for the special slash 31 and slash 32. At the far end, a slash 30 has four addresses, two of them usable,
  and one slash 24 holds 64 of them.
mark: [/26, [/25, /26, /27], [/25, /27, /28], [Usable hosts, "2 (RFC 3021)", "1 (host route)"], /30]
```

| Prefix | Host bits | Addresses | Usable hosts | Subnets in one /24 |
|---|---|---|---|---|
| /16 | 16 | 65,536 | 65,534 | — |
| /24 | 8 | 256 | 254 | 1 |
| /25 | 7 | 128 | 126 | 2 |
| /26 | 6 | 64 | 62 | 4 |
| /27 | 5 | 32 | 30 | 8 |
| /28 | 4 | 16 | 14 | 16 |
| /29 | 3 | 8 | 6 | 32 |
| /30 | 2 | 4 | 2 | 64 |
| /31 | 1 | 2 | 2 (RFC 3021) | 128 |
| /32 | 0 | 1 | 1 (host route) | 256 |

Watch one `/24` become four `/26` subnets, each on its own router interface:

```play
show: next
say: >-
  Watch one slash 24 become four slash 26 subnets, each on its own router interface. Pattern zero zero: the
  first subnet starts at zero, so it runs from .0 to .63. Pattern zero one is 64, and each subnet keeps six
  host bits, so it has 64 addresses, from .64 to .127. Patterns one zero and one one are 128 and 192. Four
  subnets of 64 fill the slash 24 exactly. Now a host in the .64 subnet sends to one in the .128 subnet.
  They're on different subnets, so the packet has to go through the router.
card: [0, 1, 2, 3, ~, 4, ~]
mark: [router, ".0 to .63", ".64 to .127", [".128 to .191", ".192 to .255"], ~, [.64/26, .128/26], router]
```

```show
title: Borrowing two bits makes four subnets
text: Two host bits move to the network part. Each of their four patterns becomes one subnet on its own router interface.
simplifies: One router with four LANs, each drawn as one host; the table shows only the last byte of each subnet's first address.
stage:
  nodes:
    r1: {at: [250, 130], label: router}
    a: {at: [40, 40], kind: host, label: .0/26}
    b: {at: [40, 220], kind: host, label: .64/26}
    c: {at: [460, 40], kind: host, label: .128/26}
    d: {at: [460, 220], kind: host, label: .192/26}
  links: [r1-a, r1-b, r1-c, r1-d]
tables:
  "192.168.50.0/24 cut into /26":
    columns: [network bits, host bits, subnet, range]
    rows: []
simulate:
  - caption: "Pattern 00: the first subnet starts at 00|000000 = 0, so it runs .0 to .63."
    ports: {r1:a: {text: .0/26, tone: ok}}
    tables: {"192.168.50.0/24 cut into /26": {set: [["00", "000000", .0/26, .0 to .63]]}}
  - caption: "Pattern 01: 01|000000 = 64. Each subnet keeps 6 host bits, so it has 64 addresses."
    ports: {r1:b: {text: .64/26, tone: ok}}
    tables: {"192.168.50.0/24 cut into /26": {set: [["01", "000000", .64/26, .64 to .127]]}}
  - caption: "Patterns 10 and 11: 128 and 192. Four subnets of 64 fill the /24 exactly."
    ports: {r1:c: {text: .128/26, tone: ok}, r1:d: {text: .192/26, tone: ok}}
    tables: {"192.168.50.0/24 cut into /26": {set: [["10", "000000", .128/26, .128 to .191], ["11", "000000", .192/26, .192 to .255]]}}
  - caption: A host in .64/26 sends to one in .128/26. They're now on different subnets, so the packet has to go through the router.
    send: [{path: [b, r1, c], label: "dst .130", color: "#e8590c"}]
```

```play
show: next
say: >-
  Python's ipaddress module cuts the same slash 24 into slash 26 subnets, and lists exactly these four.
  Each row's first two bits are the borrowed ones, and there is no fifth.
card: [{still: 3}, ~]
mark: [[192.168.50.0/26, 192.168.50.64/26, 192.168.50.128/26, 192.168.50.192/26], ["00|000000", "01|000000", "10|000000", "11|000000"]]
```

```show
title: The four /26 subnets, as Python lists them
text: Python's ipaddress module cuts 192.168.50.0/24 into /26 subnets. Each row's first two bits are the borrowed ones.
simplifies: The last byte only, in binary, with the two borrowed bits before the bar.
scene: {type: table, from: "python3 3.12 on pyite/host: ip_network('192.168.50.0/24').subnets(new_prefix=26)"}
tables:
  "192.168.50.0/24 cut into /26":
    columns: [subnet, last byte, first, last]
    rows: []
simulate:
  - caption: "Borrowed bits 00: the first subnet starts at 0 and ends at 63."
    tables: {"192.168.50.0/24 cut into /26": {set: [[192.168.50.0/26, "00|000000", ".0", ".63"]]}}
  - caption: "01 is 64. Each subnet keeps 6 host bits, so each holds 64 addresses."
    tables: {"192.168.50.0/24 cut into /26": {set: [[192.168.50.64/26, "01|000000", ".64", ".127"]]}}
  - caption: "10 is 128 and 11 is 192. Four subnets of 64 fill the /24 exactly; there is no fifth."
    tables: {"192.168.50.0/24 cut into /26": {set: [[192.168.50.128/26, "10|000000", ".128", ".191"], [192.168.50.192/26, "11|000000", ".192", ".255"]]}}
    mark: {"192.168.50.0/24 cut into /26": {192.168.50.192/26: {last: info}}}
```

```quiz
question: "You cut a /24 into /27 subnets. How many subnets do you get, and how big is each?"
choices:
  - text: "8 subnets of 32 addresses"
    correct: true
    why: "Moving 3 bits gives 2³ = 8 patterns; 5 host bits remain, so each subnet has 2⁵ = 32 addresses (30 usable)."
  - text: "27 subnets of 256 addresses"
    why: "27 is the prefix length, not a count, and the whole /24 only has 256 addresses to share out."
  - text: "4 subnets of 64 addresses"
    why: "That's /26, 2 borrowed bits. Each extra bit doubles the subnets and halves their size."
```

## Masks when the line is inside a byte

With classes, every byte of the mask was either `255` or `0`. Once the line moves inside a byte,
that byte of the mask is part ones and part zeros, so it's some other number.

For a `/26`, the mask is 26 ones followed by 6 zeros. The first three bytes are all ones
(`11111111`, which is 255 each), and the last byte has two more ones, then six zeros:

```play
zoom: next
say: >-
  With classes, every byte of the mask was either 255 or 0. Once the line moves inside a byte, that byte of
  the mask is part ones and part zeros, so it's some other number. For a slash 26, the mask is 26 ones
  followed by six zeros. The first three bytes are all ones, 255 each, and the last byte has two more ones,
  then six zeros. Those two ones are worth 128 plus 64, which is 192, so the mask is 255.255.255.192. So
  192.168.50.70/26 and address 192.168.50.70 with mask 255.255.255.192 say exactly the same thing. Linux and
  most routers show the slash 26 form, while Windows' network settings and many home routers show the
  mask.
mark: [(none), ~, ["11111111.11111111.11111111.11", "000000"], ~, 255.255.255.192, ~, (none)]
```

| | Network bits (all ones) | Host bits (all zeros) | Written as |
|---|---|---|---|
| Mask for /26 | `11111111.11111111.11111111.11` | `000000` | `255.255.255.192` |

So `192.168.50.70/26` and "address `192.168.50.70`, mask `255.255.255.192`" say exactly the same
thing. Some tools show the `/26` form and others show the mask. To turn one into the other, count the ones, or turn the ones into bytes.

Here are the masks you'll meet most often. Notice that each extra one in the last byte adds the
next place value from `start-bits-binary-hex`: 128, then 128 + 64 = 192, then 192 + 32 = 224.

| Prefix | Mask | Last byte in binary |
|---|---|---|
| /24 | `255.255.255.0` | `00000000` |
| /25 | `255.255.255.128` | `10000000` |
| /26 | `255.255.255.192` | `11000000` |
| /27 | `255.255.255.224` | `11100000` |
| /28 | `255.255.255.240` | `11110000` |
| /30 | `255.255.255.252` | `11111100` |

The byte-by-byte rule from the classes still works for every `255` and `0` byte. The one byte in
between, like the `192` in `255.255.255.192`, needs bits. Keep the address bits where the mask has
a `1`, and set the rest to `0` (for the network address) or `1` (for the broadcast). A computer does
exactly this, bit by bit, every time it decides whether an address is on its own network. The worked
examples below do it by hand, with the mask on the top row.

```play
show: next
say: >-
  Each extra one in the last byte adds the next place value. A slash 25 puts one 1 in the last byte, worth
  128, and a slash 26 adds 64, making 192. A slash 27 adds 32, giving 224, and a slash 28 adds 16, giving
  240. A slash 29 is 248, and a slash 30 is 252. A slash 30 leaves two host bits, the usual size for a link
  between two routers. A slash 31 is 254, and a slash 32 is 255: all 32 bits are network bits, so it names
  one single address. To turn one form into the other, count the ones, or turn the ones into bytes.
card: [0, 1, 2, 3, ~, 4, ~]
mark: [/24, [255.255.255.128, 255.255.255.192], [255.255.255.224, 255.255.255.240], [255.255.255.248, 255.255.255.252], /30, [255.255.255.254, 255.255.255.255], (none)]
```

```show
title: One more 1 in the last byte for each step of the prefix
text: From /24 to /32 the first three mask bytes stay 255. Each extra prefix bit adds the next place value to the last byte.
simplifies: The first three bytes are always 255 here, so only the last byte is drawn as bits.
scene: {type: table, from: "python3 3.12 on pyite/host: ip_network('0.0.0.0/N').netmask, N = 24 to 32"}
tables:
  "prefix to mask":
    columns: [prefix, mask, last byte]
    rows: [[/24, 255.255.255.0, "00000000"]]
simulate:
  - caption: "/25 puts one 1 in the last byte: 128. /26 adds 64, making 192."
    tables: {"prefix to mask": {set: [[/25, 255.255.255.128, "10000000"], [/26, 255.255.255.192, "11000000"]]}}
    mark: {"prefix to mask": {/26: {mask: info}}}
  - caption: "/27 adds 32 (224) and /28 adds 16 (240)."
    tables: {"prefix to mask": {set: [[/27, 255.255.255.224, "11100000"], [/28, 255.255.255.240, "11110000"]]}}
  - caption: "/29 is 248 and /30 is 252. A /30 leaves 2 host bits, the usual size for a link between two routers."
    tables: {"prefix to mask": {set: [[/29, 255.255.255.248, "11111000"], [/30, 255.255.255.252, "11111100"]]}}
    mark: {"prefix to mask": {/30: {mask: info}}}
  - caption: "/31 is 254, and /32 is 255: all 32 bits are network bits, so it names one single address."
    tables: {"prefix to mask": {set: [[/31, 255.255.255.254, "11111110"], [/32, 255.255.255.255, "11111111"]]}}
    mark: {"prefix to mask": {/32: {mask: ok}}}
```

```quiz
question: "A router shows 10.1.1.5/28. A Windows PC on the same LAN should get which mask?"
choices:
  - text: "255.255.255.240"
    correct: true
    why: "/28 is 28 ones: three bytes of 255, then 11110000 in the last byte, which is 128 + 64 + 32 + 16 = 240."
  - text: "255.255.255.28"
    why: "The prefix length is a count of ones, not a byte value. 28 ones put four ones in the last byte."
  - text: "255.255.255.224"
    why: "That's /27, three ones in the last byte. A different mask on the PC can break traffic in one direction."
```

## Worked examples in binary

Every subnetting question can be answered with the same three moves:

1. Write the address in binary, and draw a line after the number of bits the prefix gives.
2. To find the **network address**, keep everything left of the line and set every bit right of it
   to `0`.
3. To find the **broadcast address**, keep everything left of the line and set every bit right of
   it to `1`.

In the tables below, the line is the gap between the "Network bits" and "Host bits" columns.
Each row keeps the network bits exactly as they are and changes only the host bits. The dots
mark where one byte ends and the next begins, just as in the normal written address.

You only need to convert the one byte the line falls in. Bytes fully to the left of the line are
copied as they are. Bytes fully to the right become `0` in the network address and `255` in the
broadcast address.

**Example 1: `192.168.50.70/26`.** The first three bytes hold 24 bits, so a `/26` puts the line 2
bits into the last byte. Here's the whole address in binary, all 32 bits, so you can see where
the line falls. (192 is `11000000`, 168 is `10101000`, 50 is `00110010` and 70 is `01000110`.)

```play
zoom: next
say: >-
  Every subnetting question can be answered with the same three moves. One: write the address in binary,
  and draw a line after the number of bits the prefix gives. Two: for the network address, keep everything
  left of the line and set every bit right of it to zero. Three: for the broadcast address, keep everything
  left of the line and set every bit right of it to one. Here's example one, 192.168.50.70/26, in all 32
  bits. The first three bytes hold 24 bits, so a slash 26 puts the line two bits into the last byte. 70 is
  zero one, then zero zero zero one one zero. Set the six host bits to zero, and the network is
  192.168.50.64. Set them to one, and the broadcast is 192.168.50.127. So the usable addresses are
  192.168.50.65 to 192.168.50.126: the first is one above the network address, and the last is one below
  the broadcast. Notice that the network bits are identical in every row; only the last six bits change.
mark: [(none), [Network bits, Host bits], "Network (host bits → 0)", "Broadcast (host bits → 1)", 192.168.50.70, "11000000.10101000.00110010.01", "000110", 192.168.50.64, 192.168.50.127, [192.168.50.64, 192.168.50.127], "11000000.10101000.00110010.01"]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Mask | `11111111.11111111.11111111.11` | `000000` | `255.255.255.192` |
| Address | `11000000.10101000.00110010.01` | `000110` | `192.168.50.70` |
| Network (host bits → 0) | `11000000.10101000.00110010.01` | `000000` | `192.168.50.64` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010.01` | `111111` | `192.168.50.127` |

The network is `192.168.50.64` and the broadcast is `192.168.50.127`, so the usable addresses
are `192.168.50.65` to `192.168.50.126`.

Look at the "Network bits" column: it's identical in all three rows. Only the last six bits
change. The first usable address is always one above the network address, and the last is one
below the broadcast address.

**Example 2: `172.16.4.200/27`.** Now the line falls 3 bits into the last byte. Here it is in all
32 bits again (172 is `10101100`, 16 is `00010000`, 4 is `00000100` and 200 is `11001000`):

```play
zoom: next
say: >-
  Example two is 172.16.4.200/27. Now the line falls three bits into the last byte. 200 is one one zero,
  then zero one zero zero zero. Host bits to zero give 172.16.4.192, the network, and host bits to one give
  172.16.4.223, the broadcast. So the usable addresses are 172.16.4.193 to 172.16.4.222. Notice that 192 is
  a multiple of 32, the block size of a slash 27. That's no accident: setting the five host bits to zero
  always lands on a multiple of two to the fifth.
mark: [172.16.4.200, "11111111.11111111.11111111.111", ["10101100.00010000.00000100.110", "01000"], [172.16.4.192, 172.16.4.223], ~, 172.16.4.192, "00000"]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Mask | `11111111.11111111.11111111.111` | `00000` | `255.255.255.224` |
| Address | `10101100.00010000.00000100.110` | `01000` | `172.16.4.200` |
| Network (host bits → 0) | `10101100.00010000.00000100.110` | `00000` | `172.16.4.192` |
| Broadcast (host bits → 1) | `10101100.00010000.00000100.110` | `11111` | `172.16.4.223` |

The network is `172.16.4.192` and the broadcast is `172.16.4.223`, so the usable addresses are
`172.16.4.193` to `172.16.4.222`.

Notice the network address, 192, is a multiple of 32, the block size of a `/27`. That's no
accident: setting the 5 host bits to zero always lands on a multiple of 2⁵.

The first three bytes never change in these two examples, because the line is after them. So from now
on, when the line falls in the last byte, the tables show only that byte, the part that does
change.

**Example 3: `10.8.37.5/22`.** A `/22` is shorter than `/24`, so the line falls in the *third*
byte: 16 bits for the first two bytes, then 6 more. The last byte is entirely host bits. Convert
37: 32 + 4 + 1, which is `00100101`:

```play
zoom: next
say: >-
  Example three is 10.8.37.5/22. A slash 22 is shorter than a slash 24, so the line falls in the third byte:
  16 bits for the first two bytes, then six more. 37 is 32 plus 4 plus 1: zero zero one zero zero one, then
  zero one. The last byte is all host bits. The network is 10.8.36.0, and the broadcast is 10.8.39.255. That
  leaves 10.8.36.1 to 10.8.39.254 usable, 1,022 of them. This subnet spans four values of the third byte, 36
  to 39. Big subnets look odd in dotted notation, but the bits follow exactly the same rule.
mark: [10.8.37.5, "00001010.00001000.001001", ["00001010.00001000.001001", "01.00000101"], "01.00000101", [10.8.36.0, 10.8.39.255], ~, ~, (none)]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Address | `00001010.00001000.001001` | `01.00000101` | `10.8.37.5` |
| Network (host bits → 0) | `00001010.00001000.001001` | `00.00000000` | `10.8.36.0` |
| Broadcast (host bits → 1) | `00001010.00001000.001001` | `11.11111111` | `10.8.39.255` |

The network is `10.8.36.0` and the broadcast is `10.8.39.255`: the usable addresses are
`10.8.36.1` to `10.8.39.254`, 1,022 of them.

This subnet spans four values of the third byte, 36 to 39. Big subnets cross byte boundaries,
which is why they can look odd in dotted notation, but the bits follow exactly the same rule.

Here is Example 2 done the way a router does it, one step per move:

```play
show: next
say: >-
  Here is example two done the way a router does it, one step per move. Move one: a slash 27 puts the line
  three bits into the last byte, and 200 is one one zero, then zero one zero zero zero. Move two: keep the
  network bits and set the host bits to zero. That's 192, so the network is 172.16.4.192. Move three: set
  the host bits to one. That's 223, so the broadcast is 172.16.4.223. ipcalc gets the same two answers from
  the address and prefix.
card: [0, 1, 2, ~, 3, ~, 4]
mark: [(none), address, network, "192", broadcast, "223", [NETWORK=172.16.4.192, BROADCAST=172.16.4.223]]
```

```show
title: The three moves on 172.16.4.200/27
text: The router on this LAN needs the subnet's network and broadcast addresses. Work the last byte by hand, then let ipcalc check it.
simplifies: Only the last byte is worked, because the first three are copied unchanged.
scene:
  - type: table
    from: "python3 3.12 on pyite/host: 172.16.4.200/27, last byte in binary"
  - {type: terminal, host: "user@host", from: "pyite/host, BusyBox ipcalc"}
tables:
  "last byte of 172.16.4.200/27":
    columns: [move, network bits, host bits, value]
    rows: [[address, "110", "01000", "200"]]
simulate:
  - caption: "Move 1: /27 puts the line 3 bits into the last byte. 200 is 110|01000."
    mark: {"last byte of 172.16.4.200/27": {address: {network bits: info}}}
  - caption: "Move 2: keep the network bits, set the host bits to 0. 110|00000 = 192, so the network is 172.16.4.192."
    tables: {"last byte of 172.16.4.200/27": {set: [[network, "110", "00000", "192"]]}}
    mark: {"last byte of 172.16.4.200/27": {network: {value: ok}}}
  - caption: "Move 3: set the host bits to 1. 110|11111 = 223, so the broadcast is 172.16.4.223."
    tables: {"last byte of 172.16.4.200/27": {set: [[broadcast, "110", "11111", "223"]]}}
    mark: {"last byte of 172.16.4.200/27": {broadcast: {value: ok}}}
  - caption: ipcalc gets the same two answers from the address and prefix.
    run:
      cmd: ipcalc -nbm 172.16.4.200/27
      out: |
        NETMASK=255.255.255.224
        BROADCAST=172.16.4.223
        NETWORK=172.16.4.192
      hl: {"BROADCAST=172.16.4.223": ok, "NETWORK=172.16.4.192": ok}
```

```quiz
question: "What is the network address of 10.8.37.5/22?"
choices:
  - text: "10.8.36.0"
    correct: true
    why: "The line is 6 bits into the third byte. 37 is 001001|01; zeroing the last 2 bits gives 001001|00 = 36, and the last byte is all host bits, so 0."
  - text: "10.8.37.0"
    why: "That would be right for a /24. A /22 also clears the last 2 bits of the third byte, which turns 37 into 36."
  - text: "10.8.32.0"
    why: "That clears too many bits, as if it were a /19. A /22 keeps 6 bits of the third byte."
```

## More practice in binary

Here are three more, each a little different. Try each one on paper before reading the answer.

**A `/28`: `10.4.4.75/28`.** 24 bits fill the first three bytes, so the line falls 4 bits into the
last byte. 75 is 64 + 8 + 2 + 1, which is `01001011`. Four host bits means 16 addresses per subnet.

```play
zoom: next
say: >-
  Here are three more, each a little different. First, 10.4.4.75/28. 24 bits fill the first three bytes,
  so the line falls four bits into the last byte. 75 is 64 plus 8 plus 2 plus 1: zero one zero zero, then
  one zero one one. Four host bits means 16 addresses per subnet. Host bits to zero give 64, and host bits
  to one give 79. So the network is 10.4.4.64, the broadcast is 10.4.4.79, and the usable addresses are
  10.4.4.65 to 10.4.4.78, 14 of them.
mark: [(none), Address, [Network bits, Host bits], ["0100", "1011"], "1011", ["64", "79"], ["64", "79"]]
```

| | Network bits | Host bits | Value |
|---|---|---|---|
| Address | `0100` | `1011` | 75 |
| Network (host bits → 0) | `0100` | `0000` | 64 |
| Broadcast (host bits → 1) | `0100` | `1111` | 79 |

The network is `10.4.4.64` and the broadcast is `10.4.4.79`, so the usable addresses are
`10.4.4.65` to `10.4.4.78`, 14 of them.

**A `/30`: `192.168.9.14/30`.** RFC 3021 describes `/30` as the traditional size for a point-to-point link between routers. The
line falls 6 bits into the last byte, leaving just 2 host bits: 4 addresses, 2 usable. 14 is
8 + 4 + 2, which is `00001110`.

```play
zoom: next
say: >-
  Next, a slash 30: 192.168.9.14/30. This is a size used for a link between two routers. The line falls six
  bits into the last byte, leaving just two host bits: four addresses, two of them usable. 14 is 8 plus 4
  plus 2: zero zero zero zero one one, then one zero. Host bits to zero give 12, and host bits to one give
  15. So the network is 192.168.9.12, the broadcast is 192.168.9.15, and the only usable addresses are
  192.168.9.13 and 192.168.9.14.
mark: [Address, (none), [Network bits, Host bits], ["000011", "10"], ["12", "15"], ["12", "15"]]
```

| | Network bits | Host bits | Value |
|---|---|---|---|
| Address | `000011` | `10` | 14 |
| Network (host bits → 0) | `000011` | `00` | 12 |
| Broadcast (host bits → 1) | `000011` | `11` | 15 |

The network is `192.168.9.12` and the broadcast is `192.168.9.15`, so the only usable addresses
are `192.168.9.13` and `192.168.9.14`.

The two usable addresses go to the two routers, one at each end of the cable. Nothing else needs
an address on that link.

```play
show: next
say: >-
  The two usable addresses go to the two routers, one at each end of the cable. r1 takes .13 and r2 takes
  .14. Nothing else needs an address on a cable with two ends. When r1 sends to r2, both are in the same
  slash 30, so the packet is delivered directly, with no gateway.
card: [0, 1, ~, 2]
mark: [["r1's interface", "r2's interface"], [".13", ".14"], [network, broadcast], (none)]
```

```show
title: A /30 on a router-to-router link
text: Two routers share 192.168.9.12/30. Each end gets one of its two usable addresses.
simplifies: Just the link and its four addresses; the LANs behind each router are left out.
stage:
  nodes:
    r1: {at: [80, 130], label: r1}
    r2: {at: [420, 130], label: r2}
  links: [{r1-r2: .12/30}]
tables:
  "192.168.9.12/30":
    columns: [address, last 2 bits, job]
    rows:
      - [.12, "00", network]
      - [.13, "01", r1's interface]
      - [.14, "10", r2's interface]
      - [.15, "11", broadcast]
simulate:
  - caption: r1 takes .13 and r2 takes .14, the only two usable addresses. Nothing else needs an address on a cable with two ends.
    ports: {r1:r2: {text: .13, tone: ok}, r2:r1: {text: .14, tone: ok}}
  - caption: r1 sends to r2 across the link. Both are in .12/30, so it's delivered directly with no gateway.
    send: [{from: r1, to: r2, label: "dst 192.168.9.14", color: "#e8590c"}]
```

```quiz
question: "Which subnet is 10.4.4.75/28 on?"
choices:
  - text: "10.4.4.64/28, running .64 to .79"
    correct: true
    why: "75 is 0100|1011. Clearing the 4 host bits gives 0100|0000 = 64; setting them gives 79."
  - text: "10.4.4.75/28, because the address is the network"
    why: "The network address has every host bit 0. 75 has host bits 1011, so it's a host inside a subnet."
  - text: "10.4.4.72/28"
    why: "A /28 subnet starts on a multiple of 16. 72 isn't one; its host bits 1000 aren't all zero."
```

**A `/20`: `172.20.130.9/20`.** 20 = 16 + 4, so the line falls 4 bits into the *third* byte. Convert
130: 128 + 2, which is `10000010`. The last byte is all host bits, so it becomes `0` for the network
and `255` for the broadcast, whatever it was.

```play
zoom: next
say: >-
  The last one is a slash 20: 172.20.130.9/20. 20 is 16 plus 4, so the line falls four bits into the third
  byte. 130 is 128 plus 2: one zero zero zero, then zero zero one zero. The last byte is all host bits, so
  it becomes zero for the network and 255 for the broadcast, whatever it was. The network is 172.20.128.0
  and the broadcast is 172.20.143.255. That's 12 host bits: two to the twelfth, 4,096 addresses.
mark: [172.20.130.9, "10101100.00010100.1000", ["10101100.00010100.1000", "0010.00001001"], ["0000.00000000", "1111.11111111"], [172.20.128.0, 172.20.143.255], [Host bits, "0010.00001001"]]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Address | `10101100.00010100.1000` | `0010.00001001` | `172.20.130.9` |
| Network (host bits → 0) | `10101100.00010100.1000` | `0000.00000000` | `172.20.128.0` |
| Broadcast (host bits → 1) | `10101100.00010100.1000` | `1111.11111111` | `172.20.143.255` |

This subnet has 12 host bits: 2¹² = 4,096 addresses, from `172.20.128.0` to `172.20.143.255`. In
the block-size shortcut below, that's blocks of 16 in the third byte (128, 144, …), and 130 falls in
the one starting at 128.

## The shortcut: block sizes

Once the binary makes sense, you can usually skip it. The host bits give a **block size**, and every
subnet starts at a multiple of it. Here's `172.16.4.200/27` again, without binary:

1. **Block size.** 32 − 27 = 5 host bits, and 2⁵ = **32**. (Or read it from the table.)
2. **Where blocks start.** Multiples of 32: `.0`, `.32`, `.64`, `.96`, `.128`, `.160`, `.192`, `.224`.
3. **Which block.** 200 is between 192 and 224, so the network is **`.192`**.
4. **Broadcast.** One below the next block's start: 224 − 1 = **`.223`**.

```play
zoom: next
say: >-
  Once the binary makes sense, you can usually skip it. The host bits give a block size, and every subnet
  starts at a multiple of it. Here's 172.16.4.200/27 again, on the blocks of 32 near it. 200 sits between
  192 and 224, so it's in the block that starts at 192. It's like finding which page of a book a line is
  on, when every page holds 32 lines.
mark: [(none), [".128", ".160", ".192", ".224"], "200", ["200", ".192", ".224"], ~]
```

```mermaid
block-beta
  columns 4
  a[".128"] b[".160"] c[".192"] d[".224"]
  space:2 x["200"] space
```

It's like finding which page of a book a line is on when every page holds 32 lines. The answer
matches the binary method because a multiple of 32 is exactly a number whose last 5 bits are zero.

```play
show: next
say: >-
  Step by step: 32 minus 27 is five host bits, and two to the fifth is 32. So every slash 27 subnet starts
  at a multiple of 32: 0, 32, 64, 96, 128, 160, 192 and 224. 200 lies between 192 and 224, so the network
  is 172.16.4.192/27. The broadcast is one below the next block's start: 224 minus 1, which is 223. The
  answer matches the binary method, because a multiple of 32 is exactly a number whose last five bits are
  zero.
card: [1, 2, 3, 4, ~]
mark: [block size, block starts, network, broadcast, [network, broadcast]]
```

```show
title: Block sizes in your head
text: Which /27 subnet holds 172.16.4.200? Count in blocks of 32.
simplifies: The same answer as the binary method, without writing bits. The eight block starts are the eight /27 subnets of 172.16.4.0/24.
scene: {type: table, from: "python3 3.12 on pyite/host: the /27 subnets of 172.16.4.0/24"}
tables:
  "/27 blocks":
    columns: [step, answer]
    rows: []
simulate:
  - caption: 32 − 27 = 5 host bits, and 2⁵ = 32. Every /27 subnet starts at a multiple of 32.
    tables: {"/27 blocks": {set: [[block size, "32"]]}}
  - caption: "The starts are .0, .32, .64, .96, .128, .160, .192, .224."
    tables: {"/27 blocks": {set: [[block starts, "0 32 64 96 128 160 192 224"]]}}
  - caption: 200 lies between 192 and 224, so the network is 172.16.4.192/27.
    tables: {"/27 blocks": {set: [[network, 172.16.4.192/27]]}}
    mark: {"/27 blocks": {network: ok}}
  - caption: The broadcast is one below the next block, 223.
    tables: {"/27 blocks": {set: [[broadcast, 172.16.4.223]]}}
    mark: {"/27 blocks": {broadcast: ok}}
```

```play
zoom: next
say: >-
  For prefixes shorter than a slash 24, use the same steps on the third byte. A slash 22 has 10 host bits:
  8 fill the last byte, and 2 are in the third. So the third byte goes up in blocks of two to the second,
  which is 4. 37 falls in the block starting at 36, giving 10.8.36.0/22, the same as example three.
mark: [(none), (none), ["32", "36", "40"], ["37", "36"]]
```

For prefixes shorter than `/24`, use the same steps on the third byte. A `/22` has 10 host bits:
8 fill the last byte and 2 are in the third, so the third byte goes up in blocks of 2² = 4. 37
falls in the block starting at 36, giving `10.8.36.0/22`, the same as Example 3.

```mermaid
block-beta
  columns 3
  a["32"] b["36"] c["40"]
  space x["37"] space
```

```quiz
question: "Using block sizes, what is the broadcast address of 192.168.7.77/29?"
choices:
  - text: "192.168.7.79"
    correct: true
    why: "A /29 has 3 host bits, so blocks of 8: .72, .80, … 77 is in the block starting at .72, and the broadcast is one below .80."
  - text: "192.168.7.80"
    why: ".80 is the start of the next block, its network address. The broadcast is one below it."
  - text: "192.168.7.255"
    why: "That's the broadcast of the whole /24. A /29 is much smaller, only 8 addresses."
```

## VLSM: subnets of different sizes

So far every subnet cut from a block has been the same size. Real networks rarely want equal
pieces: a sales floor needs far more addresses than a cable between two routers. Using different
prefix lengths for different subnets inside one block is called **Variable Length Subnet Masking
(VLSM)**: "variable length" because each subnet's mask can be a different length.

Without it, every subnet would have to be as big as the biggest one, and a two-router link would
waste a whole block of 128 addresses. Say `192.168.50.0/24` has to hold sales (100 devices),
engineering (50), guests (20) and one link between two routers. For each group, pick the smallest
block whose usable count is big enough. Then lay the blocks out **biggest first**, each starting at
a multiple of its own size, so nothing overlaps.

```play
zoom: next
say: >-
  So far every subnet cut from a block has been the same size. Real networks rarely want equal pieces: a
  sales floor needs far more addresses than a cable between two routers. Using different prefix lengths for
  different subnets inside one block is called Variable Length Subnet Masking, VLSM. Without it, every
  subnet would have to be as big as the biggest one, and a two-router link would waste a whole block of 128
  addresses. Say 192.168.50.0/24 has to hold sales, with 100 devices, engineering with 50, guests with 20,
  and one link between two routers. For each group, pick the smallest block whose usable count is big
  enough. Then lay the blocks out biggest first, each starting at a multiple of its own size, so nothing
  overlaps.
mark: [(none), [sales, router link], Gets, router link, [sales, engineering, guests, router link], ["/25 (126 usable)", "/26 (62 usable)", "/27 (30 usable)", "/30 (2 usable)"], [192.168.50.0/25, 192.168.50.128/26, 192.168.50.192/27, 192.168.50.224/30]]
```

| Group | Needs | Gets | Subnet | Range |
|---|---|---|---|---|
| sales | 100 | /25 (126 usable) | `192.168.50.0/25` | `.0`–`.127` |
| engineering | 50 | /26 (62 usable) | `192.168.50.128/26` | `.128`–`.191` |
| guests | 20 | /27 (30 usable) | `192.168.50.192/27` | `.192`–`.223` |
| router link | 2 | /30 (2 usable) | `192.168.50.224/30` | `.224`–`.227` |
| spare | | | | `.228`–`.255` |

```play
zoom: next
say: >-
  Here's the plan laid out across the slash 24. Sales takes the first half, from .0. Engineering takes a
  quarter, from .128. Guests take an eighth, from .192. The router link and the spare space share the rest,
  from .224.
mark: [(none), [sales, ".0"], [eng, ".128"], [guest, ".192"], [rest, ".224"]]
```

```mermaid
block-beta
  columns 8
  S["sales"]:4 E["eng"]:2 G["guest"]:1 L["rest"]:1
  a[".0"]:4 b[".128"]:2 c[".192"]:1 d[".224"]:1
```

Here are the first two in all 32 bits, so you can see the line move. Sales is a `/25`: 25
network bits, and 7 host bits for 128 addresses.

```play
zoom: next
say: >-
  Here's sales in all 32 bits. A slash 25 has 25 network bits, and seven host bits for 128 addresses. Host
  bits all zero give 192.168.50.0, and all one give 192.168.50.127.
mark: [(none), ["11000000.10101000.00110010.0", "0000000"], [192.168.50.0, 192.168.50.127]]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Network (host bits → 0) | `11000000.10101000.00110010.0` | `0000000` | `192.168.50.0` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010.0` | `1111111` | `192.168.50.127` |

Engineering is a `/26`: one more network bit than sales, so the line moves one place right. Its
network bits end in `10`, where sales' ended in `0`, so the two subnets can never overlap. With 6
host bits, it holds 64 addresses.

```play
zoom: next
say: >-
  Engineering is a slash 26: one more network bit than sales, so the line moves one place right. Its
  network bits end in one zero, where sales' ended in zero, so the two subnets can never overlap. With six
  host bits, it holds 64 addresses, from 192.168.50.128 to 192.168.50.191.
mark: [[Network bits, Host bits], "11000000.10101000.00110010.10", [192.168.50.128, 192.168.50.191]]
```

| | Network bits | Host bits | Address |
|---|---|---|---|
| Network (host bits → 0) | `11000000.10101000.00110010.10` | `000000` | `192.168.50.128` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010.10` | `111111` | `192.168.50.191` |

Why biggest first? A big block must start on a big multiple. If you placed the small guest subnet
at `.0` first, the `/25` for sales could no longer fit anywhere: its only possible starts are `.0`
and `.128`. Placing big blocks first lets the small ones fill the gaps behind them.

You can check each start in binary: its host bits must all be zero. Engineering's `.128` is
`10|000000` and the guests' `.192` is `110|00000`, so both are valid.

```play
show: next
say: >-
  Why biggest first? A big block must start on a big multiple. Sales needs 100, so it gets a slash 25, with
  126 usable, and that must start at a multiple of 128, so at .0. Engineering needs 50, so a slash 26, with
  62 usable, at the next free multiple of 64, .128. Guests need 20, so a slash 27, with 30 usable, at the
  next free multiple of 32, .192. The router link needs two, so a slash 30, at .224. If you had placed the
  small guest subnet at .0 first, the slash 25 for sales could no longer fit anywhere: its only possible
  starts are .0 and .128. Placing big blocks first lets the small ones fill the gaps behind them, and .228 to
  .255 stay spare.
card: [0, ~, 1, 2, 3, 4, ~, ~]
mark: [(none), ~, [sales, .0/25], [engineering, .128/26], [guests, .192/27], [router link, .224/30], .0/25, [.0/25, .128/26, .192/27, .224/30]]
```

```show
title: Laying out VLSM subnets biggest first
text: Four groups share 192.168.50.0/24. Each gets the smallest block that fits, starting at a multiple of its own size.
simplifies: One router joins all four subnets, each drawn as one host or neighbor. Spare space at the end is left unused.
stage:
  nodes:
    r1: {at: [250, 130], label: r1}
    sales: {at: [40, 40], kind: host, label: sales}
    eng: {at: [40, 220], kind: host, label: eng}
    guests: {at: [460, 40], kind: host, label: guests}
    r2: {at: [460, 220], label: r2}
  links: [r1-sales, r1-eng, r1-guests, r1-r2]
tables:
  "r1: subnets":
    columns: [group, needs, gets, subnet]
    rows: []
simulate:
  - caption: Sales needs 100. A /25 (126 usable) is the smallest that fits, and it must start at a multiple of 128, so .0.
    ports: {r1:sales: {text: .0/25, tone: ok}}
    tables: {"r1: subnets": {set: [[sales, 100, /25, .0/25]]}}
  - caption: Engineering needs 50, so a /26 (62 usable). The next multiple of 64 that's free is .128.
    ports: {r1:eng: {text: .128/26, tone: ok}}
    tables: {"r1: subnets": {set: [[engineering, 50, /26, .128/26]]}}
  - caption: Guests need 20, so a /27 (30 usable), at the next free multiple of 32, .192.
    ports: {r1:guests: {text: .192/27, tone: ok}}
    tables: {"r1: subnets": {set: [[guests, 20, /27, .192/27]]}}
  - caption: The router link needs 2, so a /30 at .224. Placing big blocks first left room for every small one; .228 to .255 stay spare.
    ports: {r1:r2: {text: .224/30, tone: ok}}
    tables: {"r1: subnets": {set: [[router link, 2, /30, .224/30]]}}
```

```show
title: The same plan, worked out by Python
text: A short Python script takes the groups biggest first, picks the smallest prefix that fits each, and takes the first free block of that size.
simplifies: The script's output as a table. Usable is the block size minus the network and broadcast addresses.
scene: {type: table, from: "python3 3.12 ipaddress on pyite/host: 192.168.50.0/24, needs 100, 50, 20, 2"}
tables:
  "192.168.50.0/24, biggest first":
    columns: [group, needs, prefix, subnet, usable]
    rows: []
simulate:
  - caption: Sales needs 100. A /25 holds 126 usable, and the first free /25 is .0.
    tables: {"192.168.50.0/24, biggest first": {set: [[sales, "100", /25, 192.168.50.0/25, "126"]]}}
  - caption: Engineering needs 50, so a /26 (62 usable). The first free /26 is .128.
    tables: {"192.168.50.0/24, biggest first": {set: [[engineering, "50", /26, 192.168.50.128/26, "62"]]}}
  - caption: Guests need 20, so a /27 (30 usable), at .192.
    tables: {"192.168.50.0/24, biggest first": {set: [[guests, "20", /27, 192.168.50.192/27, "30"]]}}
  - caption: The router link needs 2, so a /30 at .224. What is left over is .228/30, .232/29 and .240/28.
    tables: {"192.168.50.0/24, biggest first": {set: [[router link, "2", /30, 192.168.50.224/30, "2"], [spare, "-", "-", ".228 to .255", "-"]]}}
    mark: {"192.168.50.0/24, biggest first": {spare: muted}}
```

<details class="deeper"><summary>Going deeper: planning an address block the way operators do</summary>

The layout above is correct, but a real plan also has to survive growth. Here are four habits worth adding
on top of "biggest first":

- **Size for growth, not today.** A team of 50 today is 80 in two years. Changing a subnet's size
  later means re-addressing every device on it, so it is worth rounding up one size (a /25 for 50).
- **Keep related subnets together and aligned.** If all of one site's subnets sit inside one
  aligned block (say `10.20.0.0/16`), the site can be announced to the rest of the network as a
  single summary route (next section). Scatter them and every router needs every route.
- **Reserve the ends.** One convention is to give the gateway the first usable address (`.1` or
  `.65`), and keep a few addresses at the top of each subnet for infrastructure, so anybody can
  guess the gateway from the subnet.
- **Carve links and loopbacks from their own block.** Router links (`/31` or `/30`) and router
  loopbacks (`/32`) come from a dedicated range, so they're easy to recognize in a routing table
  and easy to filter at the edge.

A worked check you can always do: list every subnet's start and end and confirm that each start
is a multiple of its block size and that no range overlaps another. Overlapping subnets are a planning mistake, and the routing labs show what a router does when two interfaces claim the same
addresses.

</details>

```quiz
question: "A team of 60 devices needs a subnet. Which prefix is the smallest that fits?"
choices:
  - text: "/26 (62 usable)"
    correct: true
    why: "A /26 has 64 addresses; minus network and broadcast leaves 62, just enough for 60."
  - text: "/27 (30 usable)"
    why: "Half the size of a /26: too small for 60 devices."
  - text: "/25 (126 usable)"
    why: "It fits, but it's twice as big as needed. VLSM picks the smallest block that fits so space isn't wasted."
```

```quiz
question: "Why lay out VLSM subnets biggest first?"
choices:
  - text: "A big block must start on a big multiple; placing small ones first can leave no aligned gap big enough"
    correct: true
    why: "A /25 can only start at .0 or .128. Put a small subnet at .0 first and the /25 may not fit anywhere."
  - text: "Routers read subnets in that order"
    why: "Routers choose by the longest matching prefix, not by the order subnets were planned."
  - text: "Big subnets need lower addresses"
    why: "Any aligned start works. The order only matters so every block can still find an aligned gap."
```

## Going the other way: route summarization

Subnetting cuts one big block into smaller prefixes. **Route summarization** (also called
**aggregation** or **supernetting**) does the exact reverse. It combines several neighboring
subnets back into one shorter prefix, so routers don't have to store every small LAN separately.

Suppose a branch office has four consecutive `/24` LANs: `192.168.0.0/24`, `192.168.1.0/24`,
`192.168.2.0/24` and `192.168.3.0/24`. Write the third byte of each in binary and find how many
bits from the left are identical across all four:

```play
zoom: next
say: >-
  Subnetting cuts one big block into smaller prefixes. Route summarization, also called aggregation or
  supernetting, does the exact reverse. It combines several neighboring subnets back into one shorter
  prefix, so routers don't have to store every small LAN separately. Suppose a branch office has four
  consecutive slash 24 LANs, from 192.168.0.0 to 192.168.3.0. Write the third byte of each in binary, and
  find how many bits from the left are identical across all four. The first two bytes, 16 bits, plus the
  first six bits of the third byte match in every row: 22 bits in total. So one summary route,
  192.168.0.0/22, covers all four LANs exactly.
mark: [(none), ~, ~, [192.168.0.0/24, 192.168.1.0/24, 192.168.2.0/24, 192.168.3.0/24], ["000000 00", "000000 01", "000000 10", "000000 11"], ~, [192.168.0.0/24, 192.168.1.0/24, 192.168.2.0/24, 192.168.3.0/24]]
```

| Subnet | Third byte in binary |
|---|---|
| `192.168.0.0/24` | `000000` `00` |
| `192.168.1.0/24` | `000000` `01` |
| `192.168.2.0/24` | `000000` `10` |
| `192.168.3.0/24` | `000000` `11` |

The first two bytes (16 bits) plus the first 6 bits of the third byte (`000000`) match in every
row — 22 bits in total. So one summary route, **`192.168.0.0/22`**, covers all four LANs exactly.

Alignment matters just as much here as in VLSM. You *cannot* summarize `192.168.1.0/24` and
`192.168.2.0/24` into a single `/23`. In the third byte, `1` (`00000001`) and `2` (`00000010`)
already differ at bit 23. The smallest single prefix that contains both is `192.168.0.0/22`. That
also sweeps in `.0` and `.3`. If those belong to another site, announcing that summary will pull
their traffic the wrong way.

```play
zoom: prev
say: >-
  Alignment matters just as much here as in VLSM. You cannot summarize 192.168.1.0/24 and 192.168.2.0/24
  into a single slash 23. In the third byte, 1 and 2 already differ at bit 23. The smallest single prefix
  that contains both is 192.168.0.0/22, and that also sweeps in .0 and .3. If those belong to another site,
  announcing that summary will pull their traffic the wrong way.
mark: [(none), [192.168.1.0/24, 192.168.2.0/24], ["000000 01", "000000 10"], [192.168.0.0/24, 192.168.3.0/24], ~]
```
```play
show: next
say: >-
  Here a branch router has four slash 24 LANs, and the head office router lists each one. The third bytes 0,
  1, 2 and 3 match in their first 22 bits. So the branch announces one summary, 192.168.0.0/22, instead of
  four routes. The head office now stores one line where it had four, and any packet for 192.168.0.0 to
  192.168.3.255 still goes to the branch.
card: [0, 1, 2, 3]
mark: [[192.168.0.0/24, 192.168.1.0/24, 192.168.2.0/24, 192.168.3.0/24], (none), branch, 192.168.0.0/22]
```

```show
title: One summary route for four LANs
text: A branch router has four /24 LANs and tells the head-office router about them as one route.
simplifies: The route announcement is drawn as one message; how routers announce routes comes in the routing labs.
stage:
  nodes:
    branch: {at: [80, 130], label: branch}
    hq: {at: [420, 130], label: head office}
  links: [branch-hq]
tables:
  "hq: routes for the branch":
    columns: [prefix, next hop]
    rows:
      - [192.168.0.0/24, branch]
      - [192.168.1.0/24, branch]
      - [192.168.2.0/24, branch]
      - [192.168.3.0/24, branch]
simulate:
  - caption: "The third bytes 0, 1, 2 and 3 are 000000|00 to 000000|11: the first 22 bits match in all four."
    ports: {branch:hq: {text: 22 bits match, tone: info}}
  - caption: The branch announces one summary, 192.168.0.0/22, instead of four routes.
    send: [{from: branch, to: hq, label: "192.168.0.0/22", color: "#2b8a3e"}]
  - caption: The head office now stores one line where it had four, and any packet for 192.168.0.0 to 192.168.3.255 still goes to the branch.
    tables: {"hq: routes for the branch": {del: [192.168.0.0/24, 192.168.1.0/24, 192.168.2.0/24, 192.168.3.0/24], set: [[192.168.0.0/22, branch]]}}
```

```quiz
question: "Can 192.168.1.0/24 and 192.168.2.0/24 be summarized as one /23?"
choices:
  - text: "No: 1 is 00000001 and 2 is 00000010, so they already differ at bit 23"
    correct: true
    why: "A /23 needs the first 23 bits to match. The only /23s here are .0–.1 and .2–.3, so 1 and 2 fall in different ones."
  - text: "Yes: they are next to each other"
    why: "Being neighbors isn't enough. A summary must start on a boundary of its own size."
  - text: "Yes, as 192.168.1.0/23"
    why: "192.168.1.0 isn't a valid /23 start: its 23rd bit is 1, so it isn't a network address for that length."
```

## What goes wrong with a wrong mask

A host uses its own IP address and subnet mask to decide whether a destination is on its own LAN,
or needs the **default gateway** (the router that is its way off the LAN). If two hosts on the same
LAN are configured with different masks, communication breaks in a subtle, one-sided way.

Suppose host A is `192.168.50.10/24` and host B is `192.168.50.140/25`, plugged into the same
switch. Host A's `/24` mask tells it that every `.0`–`.255` address is local. So A asks for B's MAC
address with an Address Resolution Protocol (ARP) request, and delivers its packet straight to B.

Host B, however, uses a `/25` mask: to B, its local subnet is only `.128`–`.255`. When B builds a
reply to `.10`, it decides `.10` is on a *different* network. So it hands the reply to its default
gateway, instead of sending it straight back to A.

The request arrives, but the reply takes the wrong path (or gets dropped). A's ping (a small test message the other host should answer) simply
times out. You'll watch and fix this exact failure in
`basics-ipv4-addressing`.

<details class="deeper"><summary>Going deeper: what really happens to the misdirected reply</summary>

Which way the reply goes next depends on the gateway, and each outcome looks different when you
troubleshoot:

- **The gateway has a route back to `.10`** (for example, it is also the router for the whole
  /24). It forwards the reply to A, so the ping *works*, just with an extra hop. The router may
  notice it is sending a packet back out of the interface it arrived on. Then it may also send B
  an Internet Control Message Protocol (ICMP) **redirect**: "next time, send it straight to .10".
  That hides the fault even better. The mask stays wrong until something else breaks.
- **The gateway has no route back.** The reply is dropped, as in the card. One direction works and
  the other doesn't, and a capture on A's side shows requests leaving and nothing returning.
- **The mask is too short instead of too long.** A host with a `/23` on a `/24` LAN thinks
  addresses of the neighboring `/24` are local. It sends ARP questions for them that nobody
  answers, so those destinations fail while everything else works.
  If the router answers ARP on behalf of the other subnet ("proxy ARP"), even that works by
  accident.

The lesson for troubleshooting: a wrong mask can leave most things working. It breaks *some*
destinations, sometimes in one direction only, and the first thing to compare is the mask on both
ends.

</details>

```play
show: next
think: 4
wait: 1
say: >-
  A host uses its own address and subnet mask to decide whether a destination is on its own LAN, or needs
  the default gateway, the router that is its way off the LAN. If two hosts on the same LAN have different
  masks, communication breaks in a subtle, one-sided way. Here host A is 192.168.50.10/24, and host B is
  192.168.50.140/25, plugged into the same switch. A's slash 24 says .0 to .255 are all local, so A sends its
  ping straight onto the LAN, addressed to B. B's slash 25 says only .128 to .255 are local. So where does B
  send its reply to .10?
card: [0, ~, ~, 1, ~, ~]
mark: [gateway .129, (none), [.10/24, .140/25], .10/24, .140/25, ~]
```

```show
title: A wrong mask breaks one direction only
text: Host A is 192.168.50.10/24 and host B is 192.168.50.140/25, plugged into the same switch.
simplifies: ARP is left out, and the gateway is shown dropping the reply; on some networks it would instead route it back after a detour.
stage:
  nodes:
    A: {at: [40, 130], kind: host, label: .10/24}
    sw: {at: [250, 130], kind: switch}
    B: {at: [460, 40], kind: host, label: .140/25}
    gw: {at: [460, 220], label: gateway .129}
  links: [A-sw, sw-B, sw-gw]
simulate:
  - caption: A's /24 says .0 to .255 are all local, so A sends the ping straight onto the LAN, addressed to B.
    send: [{path: [A, sw, B], label: "ping dst .140", color: "#e8590c"}]
  - caption: B's /25 says only .128 to .255 are local. To B, .10 is on another network, so B hands its reply to the gateway instead of sending it straight back.
    send: [{path: [B, sw, gw], label: "reply dst .10", color: "#c2255c", drop: no route back}]
    ports: {B:sw: {text: wrong mask, tone: bad}}
  - caption: A never sees the reply, so its ping times out, even though the request arrived. The fault is on B's side.
    ports: {A:sw: {text: ping timeout, tone: warn}}
```

```play
show: A wrong mask breaks one direction only
say: >-
  To B, .10 is on another network, so B hands its reply to the gateway instead of sending it straight back.
  Here the gateway has no route back, so the reply is dropped. A never sees the reply, so its ping times
  out, even though the request arrived. The fault is on B's side. A wrong mask rarely breaks everything: it
  breaks some destinations, sometimes in one direction only, so the first thing to compare is the mask on
  both ends.
card: [2, ~, 3, ~, ~]
mark: [[.140/25, gateway .129], gateway .129, .10/24, .140/25, (none)]
```

```quiz
question: "Host A (.10/24) pings host B (.140/25) on the same switch and gets no reply. Which host has the problem?"
choices:
  - text: "B: its /25 makes it think .10 is on another network, so its reply goes to the gateway"
    correct: true
    why: "A's request is delivered directly. B's wrong mask sends the reply the wrong way, so the failure is one-sided."
  - text: "A: its /24 is too big"
    why: "A's /24 is the LAN's real mask, and A correctly delivers the request directly."
  - text: "The switch: it's dropping replies"
    why: "A switch forwards by MAC and doesn't know about masks. The reply never reaches the switch addressed to A at all."
```

## Summary

- Subnets keep broadcasts inside each group and force traffic between groups through a router, which can decide who may talk to whom.
- The prefix length says how many bits, counted from the left, name the network. The remaining host bits number the devices.
- Setting every host bit to 0 gives the network address, and setting every host bit to 1 gives the broadcast address. Everything between them is usable, except on the special /31 and /32.
- Each bit moved from the host part to the network part doubles the number of subnets and halves the size of each one.
- The shortcut gives the same answers without binary: the block size is two to the power of the host bits, and every subnet starts at a multiple of its block size.
- To fit subnets of different sizes into one block, give each group the smallest block that fits and place the biggest first, so that every start is aligned and nothing overlaps.
- Neighboring subnets can be summarized into one shorter prefix only when they share those leading bits. A summary that is too wide pulls in addresses that belong elsewhere.
- Two hosts on one LAN with different masks can disagree about what is local, so a request can arrive while its reply goes the wrong way.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Subnet | one of the smaller pieces an address block is cut into | Why cut a network into subnets |
| Host bits | the bits after the prefix, which number the devices on a network | Network bits and host bits |
| Subnet mask | a 32-bit number with a 1 above every network bit and a 0 above every host bit | The subnet mask |
| Classless Inter-Domain Routing (CIDR) | addressing in which the line between network and host can go after any bit | Start simple: classes A, B and C |
| Private address | an address from the three blocks RFC 1918 reserves for use inside an enterprise | Private and special-use address blocks |
| Link-local address | an address a host picks for itself when it cannot reach a server to hand one out | Private and special-use address blocks |
| Network address | the first address of a subnet, with every host bit 0, which names the subnet | The network and broadcast addresses |
| Broadcast address | the last address of a subnet, with every host bit 1, which reaches every device on it | The network and broadcast addresses |
| Default route | the /0 route, used for anything without a more specific route | The network and broadcast addresses |
| Block size | how many addresses a subnet holds, and the multiple its start must fall on | The shortcut: block sizes |
| Variable Length Subnet Masking (VLSM) | using different prefix lengths for different subnets inside one block | VLSM: subnets of different sizes |
| Route summarization | combining neighboring subnets into one shorter prefix | Going the other way: route summarization |

## Check your understanding

1. How many usable host addresses does a `/28` have?

   <details class="deeper"><summary>Answer</summary>

   32 − 28 = 4 host bits, which count 2⁴ = 16 addresses. Take away the network and broadcast
   addresses: **14** usable.

   </details>

2. Find the network and broadcast addresses of `10.1.2.77/26`, in binary.

   <details class="deeper"><summary>Answer</summary>

   The line falls 2 bits into the last byte. 77 is 64 + 8 + 4 + 1:

   | | Network bits | Host bits | Value |
   |---|---|---|---|
   | Address | `01` | `001101` | 77 |
   | Network (host bits → 0) | `01` | `000000` | 64 |
   | Broadcast (host bits → 1) | `01` | `111111` | 127 |

   Network **`10.1.2.64`**, broadcast **`10.1.2.127`**, usable `.65` to `.126`.

   </details>

3. Are `192.168.7.100/25` and `192.168.7.130/25` on the same subnet?

   <details class="deeper"><summary>Answer</summary>

   A `/25` puts the line 1 bit into the last byte, so only that first bit names the subnet.
   100 is `0|1100100` and 130 is `1|0000010`. The first bit differs, so **no**: they're on
   different subnets and need a router between them.

   </details>

4. A new LAN needs 500 devices. What's the longest prefix that fits?

   <details class="deeper"><summary>Answer</summary>

   8 host bits give 254 usable addresses, too few. 9 host bits give 512 addresses, 510 usable,
   which is enough. 32 − 9 = 23, so a **`/23`**.

   </details>

5. Sales only uses addresses up to `.100`. Why can't engineering start at `.101`?

   <details class="deeper"><summary>Answer</summary>

   Sales owns the whole `/25`, `.0` to `.127`, whether it uses every address or not. And a `/26`
   can only start where its 6 host bits are all zero: `.0`, `.64`, `.128` or `.192`. `.101` is
   `01|100101`, which isn't a valid start.

   </details>

## Where you'll see this

- `basics-ipv4-addressing`: subnetting on a real network, and what a wrong mask breaks.
- `basics-dhcp`: a server handing out the usable addresses of one subnet.
- `basics-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `routing-static`: routes to subnets of different sizes, `/31` links and summary routes.

## Reference

- [CIDR Report](https://www.cidr-report.org/as2.0/): daily measurement of the size of the global IPv4 routing table

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): original classful IPv4 addressing (Classes A, B and C).

- [RFC 1122 §3.2.1.3](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.1.3): reserved `0.0.0.0/8` and `127.0.0.0/8` loopback ranges.

- [RFC 1519](https://www.rfc-editor.org/rfc/rfc1519.html) & [RFC 4632](https://www.rfc-editor.org/rfc/rfc4632.html): Classless Inter-Domain Routing (CIDR) and route aggregation.

- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private IPv4 address blocks (`10/8`, `172.16/12`, `192.168/16`).

- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): `/31` prefixes on IPv4 point-to-point links.

- [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927.html): `169.254.0.0/16` IPv4 link-local addresses.

- [RFC 6598](https://www.rfc-editor.org/rfc/rfc6598.html): `100.64.0.0/10` shared address space for carrier-grade NAT.

- [RFC 950](https://www.rfc-editor.org/rfc/rfc950.html): subnetting inside a classful network; all-zeros and all-ones subnet values (history fold).

- [RFC 1878](https://www.rfc-editor.org/rfc/rfc1878.html): all-zeros and all-ones subnets are usable.

- [RFC 1112](https://www.rfc-editor.org/rfc/rfc1112.html): class E reserved.

- [RFC 1027](https://www.rfc-editor.org/rfc/rfc1027.html): proxy ARP.

- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html) and [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): the special-purpose address registry and the documentation blocks.

- [RFC 2644](https://www.rfc-editor.org/rfc/rfc2644.html): routers drop directed broadcasts by default (broadcast fold).

- [Computer Emergency Response Team Advisory CA-1998-01, Smurf IP Denial-of-Service Attacks](https://www.sei.cmu.edu/documents/505/1998_019_001_496180.pdf) (1998 advisory collection): the attack and the advice to turn off directed broadcasts (broadcast fold).

- [Cisco, Configuring IPv4 Broadcast Packet Handling](https://www.cisco.com/en/US/docs/ios-xml/ios/ipapp/configuration/15-0s/iap-bph.html): `ip directed-broadcast` disabled by default from Cisco IOS 12.0 (broadcast fold).

- [RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2): ICMP redirects sent by routers (wrong-mask fold).

- [RFC 2544, Appendix C](https://www.rfc-editor.org/rfc/rfc2544.html): `198.18.0.0/15` for benchmarking; [RFC 1166](https://www.rfc-editor.org/rfc/rfc1166.html): the original `192.0.2.0/24` test network (special blocks fold).

- [American Registry for Internet Numbers, IANA free pool depleted](https://www.arin.net/vault/blog/2011/02/03/iana-ipv4-free-pool-depletion/) and [Number Resource Organization, Free pool of IPv4 address space depleted (3 February 2011)](https://www.nro.net/ipv4-free-pool-depleted) and [RIPE NCC, The RIPE NCC has run out of IPv4 addresses (25 November 2019)](https://www.ripe.net/publications/news/about-ripe-ncc-and-ripe/the-ripe-ncc-has-run-out-of-ipv4-addresses): IPv4 run-out and the transfer market (history fold).

- [RFC 2328, Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A.1): OSPF's `224.0.0.5` (AllSPFRouters) (special blocks fold).

- [RFC 760 §2.3](https://www.rfc-editor.org/rfc/rfc760.html#section-2.3): Department of Defense Standard Internet Protocol, January 1980: a one-octet network number and a three-octet local address; [RFC 791 §3.2](https://www.rfc-editor.org/rfc/rfc791.html#section-3.2): the reason given for address classes (history fold).

- [RFC 950 §1](https://www.rfc-editor.org/rfc/rfc950.html#section-1): J. Mogul and J. Postel, August 1985, Motivation: why organizations use several LANs, the three addressing choices and their costs (Introduction).

- [RFC 1519 §1](https://www.rfc-editor.org/rfc/rfc1519.html#section-1): V. Fuller, T. Li, J. Yu and K. Varadhan, September 1993, Problem, Goal, and Motivation: the three scaling problems and CIDR as a short-term strategy (classes-to-CIDR fold).

- [RFC 1918 §4](https://www.rfc-editor.org/rfc/rfc1918.html#section-4): Y. Rekhter, B. Moskowitz, D. Karrenberg, G. J. de Groot and E. Lear, February 1996, Advantages and Disadvantages of Using Private Address Space (private addresses; special-use fold).
