# Bits, binary and hex

Network addresses look strange at first: `aa:c1:ab:d7:f6:9b`, `192.168.10.12`, `255.255.255.192`,
`2001:db8::1`. They're just numbers, written in ways that make sense once you know how a computer
stores them. This lesson teaches the little bit of arithmetic the labs need: counting in binary and
in hexadecimal, by hand, and combining bits with masks. You'll use it to read Media Access Control
(MAC) addresses, work out subnets and read Internet Protocol version 6 (IPv6) addresses. Take it
slowly and try the examples yourself with a pen: after a few, it becomes automatic.

## Bits, nibbles, bytes and octets

A computer stores everything as **bits**. A bit is a single yes-or-no: `1` or `0`, on or off, like
a light switch. Computers use bits because electronics is very good at telling two states apart
(voltage or no voltage, light or no light in a fibre) and much worse at telling ten apart.

One bit can say only two things. Put bits side by side and the number of distinct patterns doubles
with every bit you add — `n` bits hold `2ⁿ` values, numbered from `0` to `2ⁿ − 1`:

| Bits | Name | Patterns | Count (`2ⁿ`) | Range |
|---|---|---|---|---|
| 1 | bit | `0`, `1` | 2 | 0–1 |
| 2 | — | `00`, `01`, `10`, `11` | 4 | 0–3 |
| 3 | — | `000` … `111` | 8 | 0–7 |
| 4 | **nibble** | `0000` … `1111` | 16 | 0–15 |
| 8 | **byte (octet)** | `00000000` … `11111111` | 256 | 0–255 |
| 16 | 2 bytes | 16 bits | 65,536 | 0–65,535 |
| 32 | 4 bytes | 32 bits | ~4.3 billion | IPv4 address space |
| 48 | 6 bytes | 48 bits | ~281 trillion | MAC address space |
| 128 | 16 bytes | 128 bits | ~3.4 × 10³⁸ | IPv6 address space |

A group of 4 bits is a **nibble** (half a byte — exactly one hexadecimal digit). A group of 8 bits
is a **byte**. In networking standards — Request for Comments (RFC) documents — you will often see
the word **octet** instead of byte. Both mean 8 bits today; standards say "octet" because some
historic computers had 7-bit or 9-bit bytes, and wire protocols cannot afford any ambiguity.

```mermaid
flowchart TD
  B1["1 bit: 2 values"] --> B4["4 bits = 1 nibble: 16 values"]
  B4 --> B8["8 bits = 1 byte: 256 values"]
  B8 --> B16["16 bits: 65,536 values"]
```

One practical trap to watch out for: **link speeds are measured in bits per second, while file
sizes are measured in bytes**. A 100 megabit-per-second (Mbit/s) link pushes 100,000,000 bits per
second (networking uses decimal prefixes: kilo = 1,000, mega = 1,000,000). Divide by 8 bits per
byte, and that link delivers at most 12.5 megabytes per second (MB/s), minus headers. (By contrast,
computer memory and buffers often use binary multiples of 1,024, written KiB and MiB.)

## Counting in binary

We normally count in **decimal**, base 10: each place is worth ten times the one to its right
(ones, tens, hundreds). **Binary** is base 2: each place is worth *two* times the one to its right.
In a byte, the eight places are worth:

```mermaid
block-beta
  columns 8
  a["128"] b["64"] c["32"] d["16"] e["8"] f["4"] g["2"] h["1"]
```

The leftmost bit (worth 128) is the **Most Significant Bit (MSB)**; the rightmost bit (worth 1) is
the **Least Significant Bit (LSB)**. Notice a quick sanity check: the LSB is the only odd place
value, so every odd number ends in `1` and every even number ends in `0`.

**Binary to decimal:** add up the place values wherever there's a `1`. For `10101000`:

| Place | 128 | 64 | 32 | 16 | 8 | 4 | 2 | 1 |
|---|---|---|---|---|---|---|---|---|
| Bit | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 |
| Counts | 128 | | 32 | | 8 | | | |

128 + 32 + 8 = **168**.

**Decimal to binary:** go from left to right. If the place value fits into what's left, write `1`
and subtract it; if not, write `0`. For 192:

1. Does 128 fit in 192? Yes: write `1`, leaving 64.
2. Does 64 fit in 64? Yes: write `1`, leaving 0.
3. Nothing is left, so every other place is `0`.

So 192 is `11000000`. It's like paying an amount with coins worth 128, 64, 32 and so on, using each
coin at most once and always trying the biggest first.

Here's a harder one, 77, worked through every place. The "left" column is what's still to pay:

| Place | Fits into what's left? | Bit | Left |
|---|---|---|---|
| 128 | 128 doesn't fit in 77 | 0 | 77 |
| 64 | yes | 1 | 13 |
| 32 | 32 doesn't fit in 13 | 0 | 13 |
| 16 | no | 0 | 13 |
| 8 | yes | 1 | 5 |
| 4 | yes | 1 | 1 |
| 2 | no | 0 | 1 |
| 1 | yes | 1 | 0 |

Reading the bit column top to bottom, 77 is `01001101`. Check it the other way: 64 + 8 + 4 + 1 = 77.
A byte is always written with all eight bits, so keep the leading zeros.

<details class="deeper"><summary>Going deeper: network byte order (big-endian)</summary>

When a header field is larger than one byte — such as a 16-bit port number or a 32-bit IPv4
address — both computers must agree on which byte goes on the wire first. Different computer
processors store multi-byte numbers in different orders in memory (most modern desktop and phone
processors put the least significant byte first, called **little-endian**).

Internet protocols (RFC 1700) standardize on **network byte order**, which is **big-endian**: the
most significant byte goes on the wire first, just as you read numbers left to right. For example,
Transmission Control Protocol (TCP) port 443 is `0x01bb` in hex, so the wire always carries `01`
followed by `bb`, never `bb` followed by `01`.

</details>

## Hexadecimal: binary in shorthand

Long strings of ones and zeros are hard to read and easy to copy wrongly. **Hexadecimal** ("hex",
base 16) is a shorthand for them. It needs sixteen digits, so after `0`–`9` it borrows the letters
`a`–`f`:

| Decimal | 0–9 | 10 | 11 | 12 | 13 | 14 | 15 |
|---|---|---|---|---|---|---|---|
| Hex | 0–9 | a | b | c | d | e | f |
| Binary | `0000`–`1001` | `1010` | `1011` | `1100` | `1101` | `1110` | `1111` |

The trick is that one hex digit is exactly one nibble (four bits). So a byte is always exactly two
hex digits: split the eight bits in half and write each half as one digit.

```mermaid
block-beta
  columns 2
  L["1010"] R["1010"]
  A["a"] B["a"]
```

That's the byte `10101010`, written `aa` in hex. To get its decimal value, multiply the left digit
by 16 and add the right: `a` = 10, so 10 × 16 + 10 = **170**. Another: `1a` is `0001 1010`, which
is 1 × 16 + 10 = **26**. And `ff` is `1111 1111`, the biggest byte: 15 × 16 + 15 = **255**.

To go from **decimal to hex**, go through binary: write the number as 8 bits, split it into two
nibbles, and look each nibble up in the table. For 200: it's `11001000` in binary, the nibbles are
`1100` (12, so `c`) and `1000` (8), so 200 is `c8` in hex. Check: 12 × 16 + 8 = 200.

Hex numbers are often written with `0x` in front, like `0x0800`, so you can't mistake them for
decimal. Capital and small letters mean the same thing: `AA` and `aa` are equal.

For numbers wider than one byte, the same base-16 place values keep going: 1, 16, 256 (16²),
4,096 (16³). In packet captures you'll see 16-bit (2-byte) fields written as four hex digits — for
instance, `0x01bb` is 1 × 256 + 11 × 16 + 11 × 1 = **443** (the standard encrypted web port), and
`0x0800` is the Ethernet EtherType for IPv4.

## Why addresses look the way they do

Now all three network address formats make sense. Each one is a fixed number of bits, written in
whichever form is easiest to read for its size:

| Address | Bits | Bytes | Written as | Example |
|---|---|---|---|---|
| MAC | 48 | 6 | 12 hex digits, in pairs | `aa:c1:ab:d7:f6:9b` |
| Internet Protocol version 4 (IPv4) | 32 | 4 | 4 decimal numbers, 0–255 | `192.168.10.12` |
| IPv6 | 128 | 16 | 8 groups of 4 hex digits | `2001:0db8:0000:0000:0000:0000:0000:0001` |

### MAC addresses (48 bits)

A **MAC address** is 6 bytes. Each byte is two hex digits, so a MAC is 12 hex digits, usually
written in pairs with colons. Under the Institute of Electrical and Electronics Engineers (IEEE)
802 standard, the 6 bytes have two halves:

- **First 3 bytes (24 bits):** the **Organizationally Unique Identifier (OUI)**, assigned by IEEE
  to the hardware maker (so you can often tell who built a network card from its first six hex
  digits).
- **Last 3 bytes (24 bits):** assigned by the manufacturer to identify that specific interface.

Two bits inside the very first byte carry special meaning (IEEE 802 §8.2): the rightmost bit
(worth 1) distinguishes **unicast** (`0`, one host) from **multicast or broadcast** (`1`, a group
— notice `ff:ff:ff:ff:ff:ff` has `1` in that bit). The bit next to it (worth 2) distinguishes a
factory-assigned address (`0`, universal) from one set by software or a virtual machine (`1`,
local — like `aa` = `10101010`, whose last two bits are `10`).

### IPv4 addresses (32 bits)

An **IPv4 address** is 4 bytes, each written as a decimal number separated by dots. That's why no
part of an IPv4 address is ever bigger than 255: one byte can't hold more.

```mermaid
block-beta
  columns 4
  a["192"] b["168"] c["10"] d["12"]
  e["11000000"] f["10101000"] g["00001010"] h["00001100"]
```

The top row is how people write `192.168.10.12`; the bottom row is the same four bytes as the
computer holds them.

### IPv6 addresses (128 bits)

IPv4's 32 bits give about 4.3 billion addresses, which ran out as the Internet grew. **IPv6** uses
128 bits (16 bytes). Writing 16 decimal numbers would be unreadable, so IPv6 uses hex: 32 hex
digits grouped into **8 groups of 4 hex digits** (16 bits each), separated by colons.

```mermaid
block-beta
  columns 4
  g1["2001"] g2["0db8"] g3["0000"] g4["0000"]
  g5["0000"] g6["0000"] g7["0000"] g8["0001"]
```

Because real IPv6 addresses often contain long runs of zeros, RFC 4291 §2.2 and RFC 5952 define
two shortening rules:

1. **Drop leading zeros in each group:** `0db8` becomes `db8`, `0000` becomes `0`, `0001` becomes
   `1`. Never drop trailing zeros (`2001` stays `2001`).
2. **Collapse one run of consecutive all-zero groups to `::`:** you may use `::` **at most once**
   in an address, because the reader works out how many zero groups it replaced by counting how
   many groups are left to reach 8.

Applying both rules to `2001:0db8:0000:0000:0000:0000:0000:0001` gives **`2001:db8::1`**. Two
groups are shown (`2001`, `db8`) before `::` and one (`1`) after, so `::` stands for 8 − 3 = 5
groups of `0000`. Because every hex digit is 4 bits, an IPv6 prefix length like `/64` lands cleanly
after 16 hex digits — exactly the first four groups!

## Masks and bitwise operations

A **prefix length**, the number after the slash in `192.168.10.12/24`, says how many bits at the
front of the address name the network. Written out as bits, it's a **mask**: that many ones,
followed by zeros, to make 32 bits.

Because the ones in a mask always come first in one unbroken run, any single byte of a subnet mask
can only ever be one of **nine values**:

| Leading ones | Binary | Decimal | Prefix (if in last byte) |
|---|---|---|---|
| 0 | `00000000` | 0 | /24 |
| 1 | `10000000` | 128 | /25 |
| 2 | `11000000` | 192 | /26 |
| 3 | `11100000` | 224 | /27 |
| 4 | `11110000` | 240 | /28 |
| 5 | `11111000` | 248 | /29 |
| 6 | `11111100` | 252 | /30 |
| 7 | `11111110` | 254 | /31 |
| 8 | `11111111` | 255 | /32 |

Each extra `1` in the mask adds the next place value: 128, then 128 + 64 = 192, then 192 + 32 = 224,
and so on. A byte like `10100000` (160) can never appear in a subnet mask: it has a zero between
two ones.

### Bitwise AND: finding the network address

To find which network an address belongs to, keep the address bits where the mask has a `1`, and
turn the rest to `0`. Here's `10.1.1.70/27`, looking only at the last byte (the first three are
kept whole):

```mermaid
block-beta
  columns 2
  a["address 70"] b["01000110"]
  c["mask /27"] d["11100000"]
  e["network 64"] f["01000000"]
```

Work through it one column at a time, from the left. Where the mask has a `1`, copy the address
bit down. Where the mask has a `0`, write `0`, whatever the address bit was:

| Column | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Address 70 | 0 | 1 | 0 | 0 | 0 | 1 | 1 | 0 |
| Mask /27 | 1 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| Network (AND) | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 |

The first three columns are copied (`010`), and the last five become zeros. `01000000` is 64, so
`10.1.1.70/27` is on the network `10.1.1.64/27`. Computers do exactly this, billions of times a
second; engineers call it a **bitwise AND**, because a result bit is `1` only when the address bit
*and* the mask bit are both `1`.

### Bitwise NOT and OR: finding the broadcast address

Two companion operations complete the picture:

- **Bitwise NOT** flips every bit (`1` → `0`, `0` → `1`). Flipping the `/27` mask's last byte
  `11100000` (224) gives `00011111` (31) — the **host mask** (some routers call it a wildcard
  mask). Notice `224 + 31 = 255`: a byte and its bitwise NOT always add up to 255.
- **Bitwise OR** outputs `1` whenever *either* input bit is `1`. Taking `address OR (NOT mask)`
  keeps the network bits and forces every host bit to `1`, giving the **broadcast address**:
  `01000110 OR 00011111 = 01011111` (64 + 16 + 8 + 4 + 2 + 1 = 95), so the broadcast address for
  `10.1.1.64/27` is `10.1.1.95`.

The zeros at the end of the mask are the **host part**: here 5 bits, which give 32 addresses in
each network (`.64` through `.95`). That's all the arithmetic subnetting needs, and
`start-subnetting` builds on it.

## Practice

Try these with a pen before opening the answers. Use the place values 128, 64, 32, 16, 8, 4, 2, 1,
and the hex table above.

1. Binary to decimal: `00101101`.

   <details class="deeper"><summary>Answer</summary>

   32 + 8 + 4 + 1 = **45**.

   </details>

2. Decimal to binary: 100.

   <details class="deeper"><summary>Answer</summary>

   64 fits (36 left), 32 fits (4 left), 16 and 8 don't, 4 fits (0 left). So **`01100100`**.

   </details>

3. Hex to decimal: `3c`.

   <details class="deeper"><summary>Answer</summary>

   `3` is 3 and `c` is 12, so 3 × 16 + 12 = **60**. In binary it's `0011 1100`.

   </details>

4. Decimal to hex: 10.

   <details class="deeper"><summary>Answer</summary>

   10 is `0000 1010`. The nibbles are `0000` (0) and `1010` (a), so **`0a`**. In a MAC address
   you'll always see both digits, `0a`, never just `a`.

   </details>

5. The MAC address `1a:2b:3c:4d:5e:6f`: what is its first byte in binary, and what do its last two
   bits tell you?

   <details class="deeper"><summary>Answer</summary>

   `1` is `0001` and `a` is `1010`, so the first byte is **`00011010`** (decimal 26). The rightmost
   bit is `0` (unicast, not multicast), and the bit next to it is `1` (locally administered, not
   factory burned-in).

   </details>

6. Expand the shortened IPv6 address `2001:db8:0:1::a` back to all 8 groups of 4 hex digits.

   <details class="deeper"><summary>Answer</summary>

   Four groups are written before `::` and one after, leaving 8 − 5 = 3 all-zero groups in the
   middle. Restore leading zeros in every group:
   **`2001:0db8:0000:0001:0000:0000:0000:000a`**.

   </details>

## Check your understanding

1. How many different values can 4 bits hold, and how many can 8?

   <details class="deeper"><summary>Answer</summary>

   4 bits (a nibble) hold 16 values (0 to 15), which is why one hex digit is four bits. 8 bits
   (a byte or octet) hold 256 values (0 to 255).

   </details>

2. Convert `11110000` to decimal, then to hex.

   <details class="deeper"><summary>Answer</summary>

   128 + 64 + 32 + 16 = **240**. In hex, split it into `1111` and `0000`: that's `f` and `0`,
   so **`f0`**. You may also recognise it from the mask list: it's the last byte of a `/28`.

   </details>

3. Someone writes an IPv4 address as `192.168.300.1`. How do you know at once that it's wrong?

   <details class="deeper"><summary>Answer</summary>

   Each of the four numbers is one byte (8 bits), and a byte can hold at most 255.

   </details>

4. A MAC address is 48 bits and an IPv6 address is 128 bits. Why does a MAC have 12 hex digits and
   an IPv6 address have 32?

   <details class="deeper"><summary>Answer</summary>

   Each hex digit stands for 4 bits: 48 ÷ 4 = 12 hex digits (6 bytes) for a MAC address, and
   128 ÷ 4 = 32 hex digits (16 bytes, written as 8 groups of 4) for an IPv6 address.

   </details>

5. What is the mask for a `/26`, and what network is `172.16.5.130/26` on?

   <details class="deeper"><summary>Answer</summary>

   A `/26` is 26 ones: `255.255.255.192`. The last byte of the address is 130 = `10000010`; bitwise
   AND with `11000000` gives `10000000` = 128. The network is **`172.16.5.128/26`**.

   </details>

## Where you'll see this

- `basics-packets`: MAC addresses in hex and IP addresses in decimal, side by side in a capture.
- `start-subnetting`: cutting address blocks into subnets, worked in binary.
- `basics-ipv4-addressing`: prefixes, masks and subnetting by hand.
- `basics-ethernet-arp`: reading the special bits in the first byte of a MAC address.
- `basics-ping-traceroute`: small fields like the Time to Live (TTL), one byte each, counting down from 64.
- `routing-static`: prefixes of different lengths in a routing table.
- `routing-ipv6-nd`: 128-bit IPv6 addresses in hex, shortened with `::`.

## Reference

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): Internet Protocol (IPv4) 32-bit addressing and octet terminology.
- [RFC 1700](https://www.rfc-editor.org/rfc/rfc1700): network byte order (big-endian) convention for Internet headers.
- [RFC 4291 §2.2](https://www.rfc-editor.org/rfc/rfc4291#section-2.2): IPv6 128-bit address text representation and `::` compression.
- [RFC 5952](https://www.rfc-editor.org/rfc/rfc5952): canonical text representation of IPv6 addresses.
- [IEEE 802 §8.2](https://standards.ieee.org/ieee/802/5620/): 48-bit MAC address format, OUI, unicast/multicast (I/G) and universal/local (U/L) bits.
