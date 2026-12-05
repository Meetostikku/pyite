# Subnetting by hand

When a network is built, it's given a block of addresses, for example `192.168.50.0/24`. It almost
never uses that block as one big network. Instead it cuts it into smaller pieces, called
**subnets**: one for each team, one for guests, and tiny ones for the links between routers.

Working out those pieces is called **subnetting**, and you'll do it in many labs. This lesson
teaches it slowly, one step at a time. It starts with the simplest splits, the old classes A, B and
C, written out in all 32 bits. Then it moves the line inside a byte, which is real subnetting, and
shows a shortcut that gives the same answers in your head. It ends with Variable Length Subnet Masking
(VLSM): fitting subnets of different sizes into one block. If binary is new to you,
read `start-bits-binary-hex` first.

## Why cut a network into subnets

Picture a company that puts all 200 of its devices in one local area network (LAN). Every time
one device sends a broadcast, all 199 others have to stop and read it. A misbehaving laptop can
disturb everyone. And guests on the Wi-Fi sit on the same network as the payroll computers, with
nothing between them.

Now cut the block into subnets, one per group, and join them with a router. Broadcasts stay inside
their own subnet. And because traffic between groups has to pass through the router, the router
can decide who may talk to whom: guests can reach the Internet but not payroll.

```mermaid
flowchart TD
  B["192.168.50.0/24"] --> S["sales"]
  B --> E["eng"]
  B --> G["guests"]
  B --> L["links"]
```

It's like turning one big open-plan hall into rooms with doors. The building's street address
doesn't change, but each room gets its own range of numbers, and the walls keep the noise in.

## Network bits and host bits

An Internet Protocol version 4 (IPv4) address is 32 bits, written as four bytes. The **prefix
length**, the number after the slash, says how many of those bits, counting from the left, name the
**network**. The remaining bits are **host bits**: they number the individual devices on that
network.

In `192.168.50.70/24`, the first 24 bits (`192.168.50`) name the network and the last 8 bits (`70`)
name one device on it. Every device whose first 24 bits match is on the same network.

```mermaid
block-beta
  columns 4
  a["192"] b["168"] c["50"] d["70"]
  n["network: 24 bits"]:3 h["host"]:1
```

## Start simple: classes A, B and C

The easiest splits are the ones that fall exactly between two bytes. When IPv4 was designed, in
1981, those were the only splits allowed. Every network was one of three **classes**, and the
class decided where the line went:

| Class | Network part | Prefix | Subnet mask | First byte | Addresses in each |
|---|---|---|---|---|---|
| A | first byte | /8 | `255.0.0.0` | 1 to 126 | 16,777,216 |
| B | first two bytes | /16 | `255.255.0.0` | 128 to 191 | 65,536 |
| C | first three bytes | /24 | `255.255.255.0` | 192 to 223 | 256 |

You could tell the class from the first byte alone, and the binary shows why. A class A address
always starts with the bit `0`, a class B with `10`, and a class C with `110`. Those leading bits
were how computers knew where the network part ended. (In class A, first bytes `0` and `127` were
set aside as special: `0.0.0.0/8` means "this network" and `127.0.0.0/8` is the host's own loopback
address, such as `127.0.0.1`, per Request for Comments (RFC) 1122 §3.2.1.3. First bytes `224`–`239`
were class D for multicast, and `240`–`255` were class E, reserved.)

### The subnet mask

Every network also has a **subnet mask**: a second 32-bit number, written with dots just like an
address, that marks which part of the address is the network. Each class has its own:

- Class A: `255.0.0.0`
- Class B: `255.255.0.0`
- Class C: `255.255.255.0`

Why 255 and 0? In binary, 255 is `11111111` and 0 is `00000000`. A mask has a `1` above every
network bit and a `0` above every host bit. So a `255` in the mask means "this whole byte is
network", and a `0` means "this whole byte is host". `255.255.255.0` is 24 ones, so it says the
same as `/24`.

The mask is how you find the two special addresses of any network, by reading it byte by byte:

| Where the mask is | Network address | Broadcast address |
|---|---|---|
| `255` (network byte) | copy the address byte | copy the address byte |
| `0` (host byte) | write `0` | write `255` |

The **network address** names the network; the **broadcast address** reaches every device on it.

### One example from each class

Here's one address from each class, written out in all 32 bits, with its mask on the top row. In each table, the line between
the "Network bits" and "Host bits" columns is the split. Look at the mask row first: ones over the
network bits, zeros over the host bits. The network bits are the same in every row below it. Setting
all the host bits to `0` gives the network address; setting them all to `1` gives the broadcast
address.

**Class A: `10.20.30.40/8`.** Only the first byte is the network. The other three bytes, 24 bits,
are host bits.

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

| | Network bits | Host bits | Address |
|---|---|---|---|
| Mask | `11111111.11111111.11111111` | `00000000` | `255.255.255.0` |
| Address | `11000000.10101000.00110010` | `01000110` | `192.168.50.70` |
| Network (host bits → 0) | `11000000.10101000.00110010` | `00000000` | `192.168.50.0` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010` | `11111111` | `192.168.50.255` |

The mask `255.255.255.0` keeps the first three bytes, `192.168.50`. The last byte becomes `0` for
the network address and `255` for the broadcast. A class C network holds 256 addresses, of which 254
can go to devices.

**Why classes went away.** Classes came in only three sizes, and the jumps between them were huge.
A company with 1,000 computers was too big for a class C, so it got a class B and left over 64,000
addresses unused. As the Internet grew, addresses ran short and router tables ballooned. In 1993
the Internet switched to **Classless Inter-Domain Routing (CIDR)** (RFC 1519, updated by RFC 4632):
the line can go after *any* bit, and the prefix length — called **CIDR notation**, like `/22` or
`/26` — says where. That's what the rest of this lesson does. The old names survive in conversation:
people still say "a class C" when they mean a `/24`.

## Private and special-use address blocks

Before cutting blocks into subnets, notice which addresses appear in every example and lab. Under
RFC 1918, three blocks are reserved for **private** networks — anyone may use them inside a home,
office or data centre, and routers on the public Internet never forward them:

| Block | Range | Common use |
|---|---|---|
| `10.0.0.0/8` | `10.0.0.0` – `10.255.255.255` | large enterprises, data centres, point-to-point links |
| `172.16.0.0/12` | `172.16.0.0` – `172.31.255.255` | medium networks, container platforms |
| `192.168.0.0/16` | `192.168.0.0` – `192.168.255.255` | home routers, small office LANs |

Three other special blocks show up regularly in captures and `show` output: `127.0.0.0/8` is
**loopback** (always points back to the host itself); `169.254.0.0/16` is **link-local** (RFC 3927,
an address a host picks for itself when it cannot reach a server to hand one out); and
`100.64.0.0/10` is shared address space for carrier-grade Network Address Translation (NAT) inside
Internet providers (RFC 6598).

## The network and broadcast addresses

Every subnet sets aside two of its addresses, and neither can be given to a device:

- **The network address** has every host bit set to `0`. It's the first address, and it names the
  subnet itself, the way a street name names the whole street rather than one house.
- **The broadcast address** has every host bit set to `1`. It's the last address, and a message
  sent to it goes to every device on the subnet, like shouting down the street.

Everything in between is **usable**: those addresses go to computers, printers, phones and the
router. That's why a `/26` has 62 usable hosts, not 64, as you'll see in the table next.

```mermaid
block-beta
  columns 3
  N["host bits<br/>all 0"] U["usable"] B["host bits<br/>all 1"]
```

Three special prefix lengths don't follow the "subtract 2" rule:

- **`/31` (RFC 3021):** 2 addresses, both usable, with no network or broadcast address. On a cable
  with only two routers, neither is needed, so `/31` cuts router-link address use in half compared
  with a `/30`. You'll see `/31` links throughout the routing labs.
- **`/32`:** 1 address (0 host bits), used to name a single host or a router's own **loopback**
  interface in a routing table.
- **`/0`:** 0 network bits, matching *every* IPv4 address (`0.0.0.0/0`). Routers use it for the
  **default route** — "send anything I don't have a more specific route for this way".

## Subnetting: moving the line inside a byte

Classes only ever split between bytes. Classless addressing lets the line go anywhere, and that's
what subnetting uses. **Subnetting means making the prefix longer.** Start from a class C sized
block, a `/24`. Take two bits away from the host part and give them to the network part, and `/24`
becomes `/26`. Those two bits can be set four ways: `00`, `01`, `10`
and `11`. Each pattern is a different subnet. So one `/24` turns into four `/26`s.

Here's the last byte of the first address in each of the four. The "Network bits" column holds
the two bits that moved to the network part. The six host bits are all `0`, because this is the
first address of each subnet:

| | Network bits | Host bits | Starts at |
|---|---|---|---|
| Subnet 1 | `00` | `000000` | `192.168.50.0` |
| Subnet 2 | `01` | `000000` | `192.168.50.64` |
| Subnet 3 | `10` | `000000` | `192.168.50.128` |
| Subnet 4 | `11` | `000000` | `192.168.50.192` |

Each subnet keeps only 6 host bits, so it's smaller: 6 bits count 2⁶ = 64 addresses. Every bit you
move halves the size of each subnet and doubles how many subnets you get:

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

## Masks when the line is inside a byte

With classes, every byte of the mask was either `255` or `0`. Once the line moves inside a byte,
that byte of the mask is part ones and part zeros, so it's some other number.

For a `/26`, the mask is 26 ones followed by 6 zeros. The first three bytes are all ones
(`11111111`, which is 255 each), and the last byte has two more ones, then six zeros:

| | Network bits (all ones) | Host bits (all zeros) | Written as |
|---|---|---|---|
| Mask for /26 | `11111111.11111111.11111111.11` | `000000` | `255.255.255.192` |

So `192.168.50.70/26` and "address `192.168.50.70`, mask `255.255.255.192`" say exactly the same
thing. Linux and most routers show the `/26` form; Windows' network settings and many home routers
show the mask. To turn one into the other, count the ones, or turn the ones into bytes.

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

The byte-by-byte rule from the classes still works for every `255` and `0` byte. For the one byte
that's in between, like the `192` in `255.255.255.192`, you go down to bits: keep the address bits
where the mask has a `1`, and set the rest to `0` (network) or `1` (broadcast). A computer does
exactly this, bit by bit, every time it decides whether an address is on its own network. The worked
examples below do it by hand, with the mask on the top row.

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

| | Network bits | Host bits | Address |
|---|---|---|---|
| Address | `00001010.00001000.001001` | `01.00000101` | `10.8.37.5` |
| Network (host bits → 0) | `00001010.00001000.001001` | `00.00000000` | `10.8.36.0` |
| Broadcast (host bits → 1) | `00001010.00001000.001001` | `11.11111111` | `10.8.39.255` |

The network is `10.8.36.0` and the broadcast is `10.8.39.255`: the usable addresses are
`10.8.36.1` to `10.8.39.254`, 1,022 of them.

This subnet spans four values of the third byte, 36 to 39. Big subnets cross byte boundaries,
which is why they can look odd in dotted notation, but the bits follow exactly the same rule.

## More practice in binary

Here are three more, each a little different. Try each one on paper before reading the answer.

**A `/28`: `10.4.4.75/28`.** 24 bits fill the first three bytes, so the line falls 4 bits into the
last byte. 75 is 64 + 8 + 2 + 1, which is `01001011`. Four host bits means 16 addresses per subnet.

| | Network bits | Host bits | Value |
|---|---|---|---|
| Address | `0100` | `1011` | 75 |
| Network (host bits → 0) | `0100` | `0000` | 64 |
| Broadcast (host bits → 1) | `0100` | `1111` | 79 |

The network is `10.4.4.64` and the broadcast is `10.4.4.79`, so the usable addresses are
`10.4.4.65` to `10.4.4.78`, 14 of them.

**A `/30`: `192.168.9.14/30`.** This is the size often used for a link between two routers. The
line falls 6 bits into the last byte, leaving just 2 host bits: 4 addresses, 2 usable. 14 is
8 + 4 + 2, which is `00001110`.

| | Network bits | Host bits | Value |
|---|---|---|---|
| Address | `000011` | `10` | 14 |
| Network (host bits → 0) | `000011` | `00` | 12 |
| Broadcast (host bits → 1) | `000011` | `11` | 15 |

The network is `192.168.9.12` and the broadcast is `192.168.9.15`, so the only usable addresses
are `192.168.9.13` and `192.168.9.14`.

The two usable addresses go to the two routers, one at each end of the cable. Nothing else needs
an address on that link.

**A `/20`: `172.20.130.9/20`.** 20 = 16 + 4, so the line falls 4 bits into the *third* byte. Convert
130: 128 + 2, which is `10000010`. The last byte is all host bits, so it becomes `0` for the network
and `255` for the broadcast, whatever it was.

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

```mermaid
block-beta
  columns 4
  a[".128"] b[".160"] c[".192"] d[".224"]
  space:2 x["200"] space
```

It's like finding which page of a book a line is on when every page holds 32 lines. The answer
matches the binary method because a multiple of 32 is exactly a number whose last 5 bits are zero.

For prefixes shorter than `/24`, use the same steps on the third byte. A `/22` has 10 host bits:
8 fill the last byte and 2 are in the third, so the third byte goes up in blocks of 2² = 4. 37
falls in the block starting at 36, giving `10.8.36.0/22`, the same as Example 3.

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

| Group | Needs | Gets | Subnet | Range |
|---|---|---|---|---|
| sales | 100 | /25 (126 usable) | `192.168.50.0/25` | `.0`–`.127` |
| engineering | 50 | /26 (62 usable) | `192.168.50.128/26` | `.128`–`.191` |
| guests | 20 | /27 (30 usable) | `192.168.50.192/27` | `.192`–`.223` |
| router link | 2 | /30 (2 usable) | `192.168.50.224/30` | `.224`–`.227` |
| spare | | | | `.228`–`.255` |

```mermaid
block-beta
  columns 8
  S["sales"]:4 E["eng"]:2 G["guest"]:1 L["rest"]:1
  a[".0"]:4 b[".128"]:2 c[".192"]:1 d[".224"]:1
```

Here are the first two in all 32 bits, so you can see the line move. Sales is a `/25`: 25
network bits, and 7 host bits for 128 addresses.

| | Network bits | Host bits | Address |
|---|---|---|---|
| Network (host bits → 0) | `11000000.10101000.00110010.0` | `0000000` | `192.168.50.0` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010.0` | `1111111` | `192.168.50.127` |

Engineering is a `/26`: one more network bit than sales, so the line moves one place right. Its
network bits end in `10`, where sales' ended in `0`, so the two subnets can never overlap. With 6
host bits, it holds 64 addresses.

| | Network bits | Host bits | Address |
|---|---|---|---|
| Network (host bits → 0) | `11000000.10101000.00110010.10` | `000000` | `192.168.50.128` |
| Broadcast (host bits → 1) | `11000000.10101000.00110010.10` | `111111` | `192.168.50.191` |

Why biggest first? A big block must start on a big multiple. If you placed the small guest subnet
at `.0` first, the `/25` for sales could no longer fit anywhere: its only possible starts are `.0`
and `.128`. Placing big blocks first lets the small ones fill the gaps behind them.

You can check each start in binary: its host bits must all be zero. Engineering's `.128` is
`10|000000` and the guests' `.192` is `110|00000`, so both are valid.

## Going the other way: route summarization

Subnetting cuts one big block into smaller prefixes. **Route summarization** (also called
**aggregation** or **supernetting**) does the exact reverse: it combines several neighbouring
subnets back into one shorter prefix so routers don't have to store every small LAN separately.

Suppose a branch office has four consecutive `/24` LANs: `192.168.0.0/24`, `192.168.1.0/24`,
`192.168.2.0/24` and `192.168.3.0/24`. Write the third byte of each in binary and find how many
bits from the left are identical across all four:

| Subnet | Third byte in binary |
|---|---|
| `192.168.0.0/24` | `000000` `00` |
| `192.168.1.0/24` | `000000` `01` |
| `192.168.2.0/24` | `000000` `10` |
| `192.168.3.0/24` | `000000` `11` |

The first two bytes (16 bits) plus the first 6 bits of the third byte (`000000`) match in every
row — 22 bits in total. So one summary route, **`192.168.0.0/22`**, covers all four LANs exactly.

Alignment matters just as much here as in VLSM. You *cannot* summarize `192.168.1.0/24` and
`192.168.2.0/24` into a single `/23`, because `1` (`00000001`) and `2` (`00000010`) already differ
at bit 23. The smallest single prefix that contains both is `192.168.0.0/22`, which also sweeps in
`.0` and `.3` — if those belong to another site, advertising that summary will pull their traffic
the wrong way.

## What goes wrong with a wrong mask

A host uses its own IP address and subnet mask to decide whether a destination is on its own LAN
or needs the default gateway. If two hosts on the same LAN are configured with different masks,
communication breaks in a subtle, one-sided way.

Suppose host A is `192.168.50.10/24` and host B is `192.168.50.140/25`, plugged into the same
switch. Host A's `/24` mask tells it that every `.0`–`.255` address is local, so A sends an
Address Resolution Protocol (ARP) request straight to B and delivers its packet directly.

Host B, however, uses a `/25` mask: to B, its local subnet is only `.128`–`.255`. When B builds a
reply to `.10`, B decides `.10` is on a *different* network and hands the reply to its default
gateway instead of sending it straight back to A. The request arrives, the reply takes the wrong
path (or gets dropped), and ping simply times out. You'll watch and fix this exact failure in
`basics-ipv4-addressing` and `basics-troubleshooting`.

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
- `basics-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `routing-static`: routes to subnets of different sizes, `/31` links and summary routes.

## Reference

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): original classful IPv4 addressing (Classes A, B and C).
- [RFC 1122 §3.2.1.3](https://www.rfc-editor.org/rfc/rfc1122#section-3.2.1.3): reserved `0.0.0.0/8` and `127.0.0.0/8` loopback ranges.
- [RFC 1519](https://www.rfc-editor.org/rfc/rfc1519) & [RFC 4632](https://www.rfc-editor.org/rfc/rfc4632): Classless Inter-Domain Routing (CIDR) and route aggregation.
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): private IPv4 address blocks (`10/8`, `172.16/12`, `192.168/16`).
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): `/31` prefixes on IPv4 point-to-point links.
- [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927): `169.254.0.0/16` IPv4 link-local addresses.
- [RFC 6598](https://www.rfc-editor.org/rfc/rfc6598): `100.64.0.0/10` shared address space for carrier-grade NAT.
