# Bits, binary and hex

## Introduction

**Why addresses look strange.** Network addresses look strange at first: `aa:c1:ab:d7:f6:9b`, `192.168.10.12`, `255.255.255.192`,
`2001:db8::1`. They're just numbers, written in ways that make sense once you know how a computer
stores them. This lesson teaches the little bit of arithmetic the labs need:

- counting in binary and in hexadecimal, by hand;
- combining bits with masks.

You'll use it to read Media Access Control (MAC) addresses, to read Internet Protocol version 4
(IPv4) addresses and work out their subnets, and to read Internet Protocol version 6 (IPv6)
addresses. Take it slowly, and try the examples yourself with a pen. After a few, it becomes
automatic.

**Where the words came from.** Computers store everything as **bits**, each a 0 or a 1, and
group them in **bytes** of 8 (the first section shows how). The word "bit" dates from 1948. In "A Mathematical Theory of Communication", published in the Bell
System Technical Journal, Claude Shannon measured information in base-2 units, "binary digits, or
more briefly bits", and credited the short word to J. W. Tukey. Shannon gave the engineer's view of
it in the same paragraph: a device with two stable positions, such as a relay or a flip-flop
circuit, stores one bit, and N such devices store N bits
([Shannon, 1948](https://people.math.harvard.edu/~ctm/home/text/others/shannon/entropy/entropy.pdf)).

The byte has a history of its own. The Computer History Museum's timeline of IBM's Stretch computer
credits Werner Buchholz with the word, in a 1956 report written early in the design. In the same
report, Stretch supported the National Security Agency's requirement for 8-bit bytes
([Computer History Museum, Stretch timeline](http://archive.computerhistory.org/resources/text/IBM/Stretch/102636400.txt)).
The "y" in the spelling was deliberate, to keep "bite" from accidentally becoming "bit" (the
Stretch book's own wording, as [Wikipedia, "Werner Buchholz"](https://en.wikipedia.org/wiki/Werner_Buchholz)
quotes it). IBM's System/360 later used 8-bit bytes too
([Bellovin, 2023](https://www.cs.columbia.edu/~Smb/blog/2023-03/index.html)).

**Where this lesson fits.** This is the third lesson of the module "Before the first lab". It
builds on `start-what-a-network-is` and `start-layers`, and its masks and bitwise operations are
the tools that `start-subnetting`, the next lesson, uses throughout.

## Before you start

The arithmetic starts from zero: you only need to add, subtract, multiply and divide small whole
numbers. The examples use a few ideas from the first two lessons of this module:

- **What a network is:** hosts, switches and routers, and the two kinds of address, MAC and IP.
- **Network layers:** a message travels as a frame, with headers in front that a receiver reads one
  by one.

## Bits, nibbles, bytes and octets

A computer stores everything as **bits**. A bit is a single yes-or-no: `1` or `0`, on or off, like
a light switch. Computers use bits because they are built from devices with two stable states, such as a relay or a
flip-flop circuit. A signal on a wire or in a fiber can likewise be on or off.

One bit can say only two things. Put bits side by side, and the number of different patterns
doubles with every bit you add. So `n` bits hold `2ⁿ` values, numbered from `0` to `2ⁿ − 1`:

```play
zoom: next
say: >-
  Everything a computer stores, it stores as bits. A bit is a single yes or no: a one or a zero, like a light
  switch that is on or off. Computers use bits because they are built from devices with two stable states,
  such as a relay or a flip-flop circuit. One bit can say only two things. Put two bits side by side, and you
  get four patterns: zero zero, zero one, one zero and one one. Every bit you add doubles the number of
  patterns, so n bits hold two to the power n values, counted from zero. Four bits give sixteen values, zero
  to fifteen. Eight bits, one byte, give 256, from zero to 255. Sixteen bits give 65,536. And the three kinds
  of address you'll meet are just wider still: 32 bits for IPv4, 48 for a MAC address, and 128 for IPv6.
mark: [(none), bit, ~, "0, 1", "00, 01, 10, 11", "Count (2ⁿ)", [nibble, "0–15"], ["byte (octet)", "0–255"], "65,536", [IPv4 address space, MAC address space, IPv6 address space]]
```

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

```play
zoom: same
think: 4
wait: 1
say: >-
  Try one. A field in a packet header is 16 bits wide. What is the biggest number it can hold?
mark: [(none), "16 bits", ~]
```
```play
zoom: same
say: >-
  65,535. Sixteen bits make 65,536 patterns, but counting starts at zero, so the biggest is one less. That's
  why port numbers stop at 65,535.
mark: ["0–65,535", "65,536", "0–65,535"]
```

A group of 4 bits is a **nibble**: half a byte, and exactly one hexadecimal digit (explained
below). A group of 8 bits is a **byte**. Networking standards, the Request for Comments (RFC)
documents, say **octet** instead of byte, and RFC 791 defines it in its glossary as "an eight bit
byte" ([RFC 791](https://www.rfc-editor.org/rfc/rfc791.html)). Both mean 8 bits today.

"Octet" is the unambiguous word because "byte" has not always meant 8 bits: the Jargon File's entry says older
systems used 6- or 7-bit groupings, and 9-bit bytes appeared on 36-bit machines
([Jargon File, "byte"](https://lysator.liu.se/hackdict/split/byte.html)).

```play
zoom: next
say: >-
  Two of those sizes have names of their own. Four bits are a nibble: half a byte, and exactly one
  hexadecimal digit, which comes later in this lesson. Eight bits are a byte. The networking standards, the
  RFC documents, often say octet instead of byte. Both mean eight bits today. The standards say octet because
  some historic computers had seven-bit or nine-bit bytes, and wire protocols cannot afford any ambiguity.
mark: [(none), "4 bits = 1 nibble: 16 values", "8 bits = 1 byte: 256 values", ~, ~, ~]
```
```mermaid
flowchart TD
  B1["1 bit: 2 values"] --> B4["4 bits = 1 nibble: 16 values"]
  B4 --> B8["8 bits = 1 byte: 256 values"]
  B8 --> B16["16 bits: 65,536 values"]
```

One practical trap to watch out for: **link speeds are measured in bits per second, while file
sizes are measured in bytes**. A 100 megabit-per-second (Mbit/s) link pushes 100,000,000 bits per
second. (Here kilo = 1,000 and mega = 1,000,000, as in the SI prefixes.) Divide by 8 bits per
byte, and that link delivers at most 12.5 megabytes per second (MB/s), minus headers.

By contrast, the binary prefixes kibi and mebi mean 1,024 and 1,048,576 (2²⁰), and KiB and MiB are the byte
units that use them ([NIST](https://physics.nist.gov/cuu/Units/binary.html)).

```play
show: next
say: >-
  One practical trap. Link speeds are measured in bits per second, but file sizes are measured in bytes. Here
  a laptop sends a 10 megabyte photo over a 100 megabit per second link. Every byte is eight bits, so ten
  megabytes is eighty megabits. The link pushes a hundred megabits onto the wire every second, so eighty
  megabits take 0.8 seconds. Networking uses decimal prefixes like these: kilo is a thousand, and mega is a
  million. Seen as bytes, the same link moves 100 divided by 8, twelve and a half megabytes per second, a
  little less after headers. Mix the two units up, and a transfer looks eight times slower or faster than it
  really is.
card: [0, ~, ~, 1, 2, ~, 3, ~]
mark: [(none), ~, ["100 Mbit/s", "10 MB"], "10 × 8 = 80 Mbit", "80 ÷ 100 = 0.8 s", (none), 12.5 MB/s, ~]
```

```show
title: Bits on the wire, bytes in the file
text: A laptop sends a 10 MB photo over a 100 Mbit/s link. Watch the units change.
simplifies: Headers and gaps between frames are ignored, so the real transfer takes a little longer than the sum.
stage:
  nodes:
    laptop: {at: [60, 130], kind: host}
    printer: {at: [440, 130], kind: host, label: photo printer}
  links: [{laptop-printer: 100 Mbit/s}]
tables:
  "the sum":
    columns: [step, value]
    rows: [[photo size, 10 MB]]
simulate:
  - caption: The file size is in bytes, but the link counts bits. Every byte is 8 bits, so 10 megabytes is 80 megabits.
    tables: {"the sum": {set: [[in bits, "10 × 8 = 80 Mbit"]]}}
  - caption: The link pushes 100 megabits onto the wire every second, so 80 megabits takes 0.8 seconds.
    send: [{from: laptop, to: printer, label: 80 Mbit of photo, color: "#e8590c"}]
    tables: {"the sum": {set: [[time, "80 ÷ 100 = 0.8 s"]]}}
  - caption: Seen as bytes per second, the same link moves 100 ÷ 8 = 12.5 MB/s. Mixing up the two units makes a transfer look eight times slower or faster than it is.
    tables: {"the sum": {set: [[link in bytes, 12.5 MB/s]]}}
```

```quiz
question: "A field in a header is 16 bits wide. What is the biggest number it can hold?"
choices:
  - text: "65,535"
    correct: true
    why: "16 bits make 2¹⁶ = 65,536 patterns, numbered 0 to 65,535. That's why port numbers stop at 65,535."
  - text: "65,536"
    why: "That's how many patterns there are, but counting starts at 0, so the biggest is one less."
  - text: "255"
    why: "That's the biggest value of 8 bits, one byte. Every extra bit doubles the count."
```

```quiz
question: "Your provider sells you a 400 Mbit/s line. Roughly how many megabytes per second can a download reach?"
choices:
  - text: "400 MB/s"
    why: "Line speeds are in bits; files are in bytes. There are 8 bits in every byte."
  - text: "About 50 MB/s, a little less after headers"
    correct: true
    why: "400 ÷ 8 = 50. Headers take a small share of every packet, so real downloads sit just under that."
  - text: "3,200 MB/s"
    why: "That multiplies by 8 instead of dividing. Bytes are bigger than bits, so the byte number is smaller."
```

## Counting in binary

We normally count in **decimal**, base 10: each place is worth ten times the one to its right
(ones, tens, hundreds). **Binary** is base 2: each place is worth *two* times the one to its right.
In a byte, the eight places are worth:

```play
zoom: next
say: >-
  We normally count in decimal, base ten: each place is worth ten times the one to its right, so ones, tens,
  hundreds. Binary is base two: each place is worth two times the one to its right. In a byte, the eight
  places are worth 128, 64, 32, 16, 8, 4, 2 and 1. The leftmost bit, worth 128, is the most significant bit,
  the MSB. The rightmost, worth 1, is the least significant bit, the LSB. That gives a quick sanity check.
  One is the only odd place value, so every odd number ends in a one, and every even number ends in a zero.
mark: [(none), ["1", "2", "4", "8"], ["128", "64", "32", "16", "8", "4", "2", "1"], "128", "1", (none), "1"]
```
```mermaid
block-beta
  columns 8
  a["128"] b["64"] c["32"] d["16"] e["8"] f["4"] g["2"] h["1"]
```

The leftmost bit (worth 128) is the **Most Significant Bit (MSB)**; the rightmost bit (worth 1) is
the **Least Significant Bit (LSB)**. Notice a quick sanity check: the LSB is the only odd place
value, so every odd number ends in `1` and every even number ends in `0`.

**Binary to decimal:** add up the place values wherever there's a `1`. For `10101000`:

```play
zoom: next
say: >-
  To turn binary into decimal, add up the place values wherever there's a one. Take one zero one zero, one
  zero zero zero. Its ones sit in the 128, 32 and 8 places. 128 plus 32 plus 8 is 168.
mark: [(none), Bit, ["128", "32", "8"], ~]
```

| Place | 128 | 64 | 32 | 16 | 8 | 4 | 2 | 1 |
|---|---|---|---|---|---|---|---|---|
| Bit | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 |
| Counts | 128 | | 32 | | 8 | | | |

128 + 32 + 8 = **168**.

```play
zoom: same
think: 4
wait: 1
say: >-
  Your turn. What is one zero one zero, zero zero zero zero in decimal?
mark: [(none), Place]
```
```play
zoom: same
say: >-
  160. The ones sit in the 128 and 32 places, and 128 plus 32 is 160.
mark: [(none), ["128", "32"]]
```

**Decimal to binary:** go from left to right. If the place value fits into what's left, write `1`
and subtract it; if not, write `0`. For 192:

1. Does 128 fit in 192? Yes: write `1`, leaving 64.
2. Does 64 fit in 64? Yes: write `1`, leaving 0.
3. Nothing is left, so every other place is `0`.

So 192 is `11000000`. It's like paying an amount with coins worth 128, 64, 32 and so on, using each
coin at most once and always trying the biggest first.

Here's a harder one, 77, worked through every place. The "left" column is what's still to pay:

```play
zoom: next
say: >-
  Going the other way, from decimal to binary, you try the places one by one, biggest first. If the
  place value fits into what's left, write a one and subtract it. If it doesn't fit, write a zero. It's like
  paying an amount with coins worth 128, 64, 32 and so on, using each coin at most once, and always trying the
  biggest first. The left column is what's still to pay.
mark: [Place, "Fits into what's left?", Bit, (none), Left]
```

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

Watch the "coins" method fill in the byte for 77, then the finished byte cross a wire:

```play
show: next
say: >-
  Watch it fill in the byte for 77. 128 is bigger than 77, so that place gets a zero. 64 fits, so it gets a
  one, leaving 13. 32 and 16 are both bigger than 13, so both of those places are zero. 8 fits, leaving 5,
  and 4 fits, leaving 1. 2 doesn't fit in 1, but 1 does, and nothing is left to pay. Now read the bit column
  from top to bottom: zero one zero zero, one one zero one. Check it the other way: 64 plus 8 plus 4 plus 1
  is 77. It ends in a one, because 77 is odd. A byte is always written with all eight bits, so keep the
  leading zero.
card: [0, 1, ~, 2, 3, 4, 5, ~, ~, ~]
mark: [(none), "128", "64", ["32", "16"], ["8", "4"], "2", (none), ~, ~, ~]
```

```show
title: Turning 77 into a byte
text: Biggest coin first. Each step tries one or more place values against what's left.
simplifies: The table fills a few places at a time. On the wire the byte goes as eight signals, one after another.
scene: {type: table, from: "python3 3.12 on pyite/host: the place values of 77, biggest first"}
tables:
  "77 in binary":
    columns: [place, fits, bit, left]
    rows: []
simulate:
  - caption: 128 is bigger than 77, so that place is 0. 64 fits, leaving 13.
    tables: {"77 in binary": {set: [["128", no, "0", "77"], ["64", yes, "1", "13"]]}}
    mark: {"77 in binary": {"64": {bit: ok}}}
  - caption: 32 and 16 are both bigger than 13, so both places are 0.
    tables: {"77 in binary": {set: [["32", no, "0", "13"], ["16", no, "0", "13"]]}}
  - caption: 8 fits (5 left), then 4 fits (1 left).
    tables: {"77 in binary": {set: [["8", yes, "1", "5"], ["4", yes, "1", "1"]]}}
    mark: {"77 in binary": {"8": {bit: ok}, "4": {bit: ok}}}
  - caption: 2 doesn't fit in 1, but 1 does, leaving 0. Nothing is left to pay.
    tables: {"77 in binary": {set: [["2", no, "0", "1"], ["1", yes, "1", "0"]]}}
    mark: {"77 in binary": {"1": {bit: ok, left: ok}}}
  - caption: "Read the bit column top to bottom: 01001101. Check: 64 + 8 + 4 + 1 = 77. It ends in 1 because 77 is odd."
    mark: {"77 in binary": {"128": {bit: info}, "64": {bit: info}, "32": {bit: info}, "16": {bit: info}, "8": {bit: info}, "4": {bit: info}, "2": {bit: info}, "1": {bit: info}}}
```

```quiz
question: "What is 10100000 in decimal?"
choices:
  - text: "160"
    correct: true
    why: "The ones sit in the 128 and 32 places: 128 + 32 = 160."
  - text: "5"
    why: "That reads the bits right to left, as if the last bit were worth 128. The leftmost bit is the most significant, worth 128."
  - text: "101"
    why: "That reads the digits as decimal. In binary each place is worth twice the one to its right."
```

```quiz
question: "Without converting, how can you tell that 11001010 is an even number?"
choices:
  - text: "It ends in 0, and the last place (worth 1) is the only odd place value"
    correct: true
    why: "Every other place value is even, so only the least significant bit can make a number odd."
  - text: "It has an even number of ones"
    why: "The count of ones doesn't decide it: 00000011 has two ones and is 3, an odd number."
  - text: "It starts with 1"
    why: "The first bit is worth 128, an even value. It says the number is at least 128, not whether it's odd."
```

<details class="deeper"><summary>Going deeper: network byte order (big-endian)</summary>

Some header fields are larger than one byte, such as a 16-bit port number or a 32-bit IPv4
address. Both computers must agree on which byte goes on the wire first. Different processors
store multi-byte numbers in different orders in memory. Many processors, such as x86 and, in practice, those from Arm, put the least significant byte first,
which is called **little-endian** ([Wikipedia, "Endianness"](https://en.wikipedia.org/wiki/Endianness)).

Internet protocols standardize on **network byte order**, which is **big-endian**: the
most significant byte goes on the wire first, just as you read numbers left to right. For example,
Transmission Control Protocol (TCP) port 443 is `0x01bb` in hex, so the wire always carries `01`
followed by `bb`, never `bb` followed by `01`. The rule goes back to the IPv4 specification itself
([RFC 791, Appendix B](https://www.rfc-editor.org/rfc/rfc791.html#appendix-B)), and RFC 1700 calls big-endian the order used
throughout the Internet protocol documentation.

Every program that builds a header has to convert from its processor's order
to network order, which is what the C functions `htons` and `htonl` ("host to network, short/long")
are for ([POSIX](https://pubs.opengroup.org/onlinepubs/9799919799/functions/htonl.html)). A forgotten conversion gives wrong values: port 443 (`0x01bb`) read backwards becomes
`0xbb01`, port 47,873.

**Where the names came from.** The names "big-endian" and "little-endian" come from a 1980 note by Danny Cohen, Internet
Experiment Note 137, "On Holy Wars and a Plea for Peace"
([Cohen, 1980](https://history.rfc-editor.org/ien/ien137.txt)). He borrowed them from Jonathan
Swift's Gulliver's Travels, where two peoples fight over which end of an egg to break.

Cohen turned Swift's moral around. Swift's point was that the choice is trivial, so let everyone do as
they like. Cohen agreed it is trivial, but insisted that everyone must do it the same way, to
avoid anarchy: either order would work, but a decision must be made. Network byte order is such a
decision, made once for every Internet header.

Within each byte there is a second ordering question, and Ethernet answers it the other way round.
An Ethernet interface sends each byte's **least** significant bit first. RFC 2469 describes it for the
IEEE 802 LAN standards: the first bit of each byte on the wire is the least significant bit in memory.
That puts the multicast bit in the lowest bit of the first byte of a MAC address
([RFC 2469 §2](https://www.rfc-editor.org/rfc/rfc2469.html#section-2)).

</details>

## Hexadecimal: binary in shorthand

Long strings of ones and zeros are hard to read and easy to copy wrongly. **Hexadecimal** ("hex",
base 16) is a shorthand for them. It needs sixteen digits, so after `0`–`9` it borrows the letters
`a`–`f`:

```play
zoom: next
say: >-
  Long strings of ones and zeros are hard to read, and easy to copy wrongly. Hexadecimal, hex for short, is a
  shorthand for them. It's base sixteen, so it needs sixteen digits. After zero to nine it borrows letters:
  ten is written A, eleven is B, and so on, up to fifteen, which is F. And each hex digit stands for one
  four-bit pattern: F, fifteen, is one one one one.
mark: [(none), ~, Hex, [a, b, c, d, e, f], ["15", f, "1111"]]
```

| Decimal | 0–9 | 10 | 11 | 12 | 13 | 14 | 15 |
|---|---|---|---|---|---|---|---|
| Hex | 0–9 | a | b | c | d | e | f |
| Binary | `0000`–`1001` | `1010` | `1011` | `1100` | `1101` | `1110` | `1111` |

The trick is that one hex digit is exactly one nibble (four bits). So a byte is always exactly two
hex digits: split the eight bits in half and write each half as one digit.

```play
zoom: next
say: >-
  That's the whole trick: one hex digit is exactly one nibble, four bits. So a byte is always exactly two hex
  digits. Split the eight bits in half, and write each half as one digit. The byte one zero one zero, one zero
  one zero splits into two halves of one zero one zero, and each half is written A. To get its decimal value,
  multiply the left digit by sixteen and add the right one. A is ten, so ten times sixteen, plus ten, is 170.
mark: [(none), ~, (none), ["1010"], "a", ~]
```

```mermaid
block-beta
  columns 2
  L["1010"] R["1010"]
  A["a"] B["a"]
```

That's the byte `10101010`, written `aa` in hex. To get its decimal value, multiply the left digit
by 16 and add the right: `a` = 10, so 10 × 16 + 10 = **170**. Another: `1a` is `0001 1010`, which
is 1 × 16 + 10 = **26**. And `ff` is `1111 1111`, the biggest byte: 15 × 16 + 15 = **255**.

```play
zoom: same
think: 4
wait: 1
say: >-
  Try the biggest byte, F F, which is all ones. What is it in decimal?
mark: [(none), ~]
```
```play
zoom: same
say: >-
  255. F is fifteen, so fifteen times sixteen, plus fifteen, is 255.
mark: [(none), ~]
```

To go from **decimal to hex**, go through binary: write the number as 8 bits, split it into two
nibbles, and look each nibble up in the table. For 200: it's `11001000` in binary, the nibbles are
`1100` (12, so `c`) and `1000` (8), so 200 is `c8` in hex. Check: 12 × 16 + 8 = 200.

```play
zoom: next
say: >-
  To go from decimal to hex, go through binary. Take 200. In binary it's one one zero zero, one zero zero
  zero. The left nibble, one one zero zero, is twelve, which is C. The right nibble, one zero zero zero, is
  eight. So 200 is C 8 in hex. Check: twelve times sixteen, plus eight, is 200.
mark: [(none), (none), ["1100", "1000"], ["1100", c], ["1000", "8"], [c, "8"], ~]
```

```mermaid
block-beta
  columns 2
  L["1100"] R["1000"]
  A["c"] B["8"]
```

Hex numbers are often written with `0x` in front, like `0x0800`, so you can't mistake them for
decimal. Capital and small letters mean the same thing: `AA` and `aa` are equal.

For numbers wider than one byte, the same base-16 place values keep going: 1, 16, 256 (16²),
4,096 (16³). In packet captures you'll see 16-bit (2-byte) fields written as four hex digits. For
instance, `0x01bb` is 1 × 256 + 11 × 16 + 11 × 1 = **443**, the standard encrypted web port. And
`0x0800` is the Ethernet EtherType (the field that says what's inside) for IPv4.

A **packet capture** is a recording of the messages that crossed a link, and it prints their
headers in hex. On a link, each message travels as a **frame**: the data wrapped in headers, the
outermost one addressed by MAC address to the next device (`start-layers` unwraps one). Here is a
receiver reading two fields of a frame:

```play
show: next
say: >-
  A packet capture records the messages that crossed a link, and it prints their headers in hex. Here a
  frame arrives at a web server, and two of its 16-bit fields are written in hex. Hex numbers are often
  written with zero x in front, like these, so you can't mistake them for decimal. Capital and small letters
  mean the same thing. Sixteen bits are four hex digits, one nibble each. The EtherType field, which says
  what's inside the frame, holds zero x, zero eight zero zero. That pattern means IPv4 is inside, and nobody
  needs its decimal value. For wider numbers, the base sixteen place values keep going: 1, 16, 256 and
  4,096. The TCP destination port holds zero x, zero one B B. One times 256, plus eleven times sixteen, plus
  eleven, is 443, the standard encrypted web port.
card: [0, 1, ~, ~, ~, 2, ~, ~, 3, ~]
mark: [(none), ~, ~, ~, ~, EtherType, "2,048 = IPv4", (none), dst port, "443"]
```

```show
title: Reading hex fields in a frame
text: A frame arrives at the server. Its EtherType and TCP destination port are written in hex.
simplifies: Only two fields of the frame are shown, and both are decoded slowly by hand; a computer just reads the 16 bits.
stage:
  nodes:
    laptop: {at: [60, 130], kind: host}
    server: {at: [440, 130], kind: host, label: web server}
  links: [laptop-server]
tables:
  "server: decoding":
    columns: [field, hex, nibbles, decimal]
    rows: []
simulate:
  - caption: The frame arrives. Its EtherType field holds 0x0800 and, deeper inside, the TCP destination port holds 0x01bb.
    send: [{from: laptop, to: server, label: "0x0800 … 0x01bb", color: "#e8590c"}]
  - caption: "Each hex digit is one nibble. 0x0800 is 0000 1000 0000 0000. That pattern means IPv4 is inside; nobody needs its decimal value (2,048)."
    tables: {"server: decoding": {set: [[EtherType, "0x0800", "0000 1000 0000 0000", "2,048 = IPv4"]]}}
  - caption: "0x01bb: place values 4,096, 256, 16 and 1. 0 × 4,096 + 1 × 256 + 11 × 16 + 11 × 1 = 443, the encrypted web port."
    tables: {"server: decoding": {set: [[dst port, "0x01bb", "0000 0001 1011 1011", 443]]}}
```

```quiz
question: "What is the byte 0xc8 in decimal?"
choices:
  - text: "200"
    correct: true
    why: "c is 12, so 12 × 16 + 8 = 200. In binary it's 1100 1000."
  - text: "128"
    why: "That treats c8 as if it were 1000 0000. The left digit c is 1100, worth 12 sixteens."
  - text: "20"
    why: "That adds the two digits (12 + 8). The left hex digit counts sixteens, so it must be multiplied by 16."
```

```quiz
question: "Why does a byte always take exactly two hex digits?"
choices:
  - text: "One hex digit stands for exactly 4 bits, and a byte is 8 bits"
    correct: true
    why: "Sixteen values fit exactly in a nibble, so you split the byte in half and write each half as one digit."
  - text: "Hex was designed to have two digits per number"
    why: "Hex numbers can be any length: 0x01bb has four. It's the 4-bits-per-digit fit that makes a byte two digits."
  - text: "Because 255 has two digits in hex and three in decimal, by coincidence"
    why: "It's no coincidence: 16 × 16 = 256, exactly the number of values one byte can hold."
```

## Why addresses look the way they do

Now all three network address formats make sense. Each one is a fixed number of bits, written in
whichever form is easiest to read for its size:

```play
zoom: next
say: >-
  Now the three network address formats make sense. Each one is a fixed number of bits, written in whichever
  form is easiest to read for its size. A MAC address is 48 bits, six bytes, written as twelve hex digits, in
  pairs. An IPv4 address is 32 bits, four bytes, written as four decimal numbers. An IPv6 address is 128 bits,
  sixteen bytes, written as eight groups of four hex digits.
mark: [(none), [Bits, Written as], [MAC, "12 hex digits, in pairs"], [IPv4, "4 decimal numbers, 0–255"], [IPv6, "8 groups of 4 hex digits"]]
```

| Address | Bits | Bytes | Written as | Example |
|---|---|---|---|---|
| MAC | 48 | 6 | 12 hex digits, in pairs | `aa:c1:ab:d7:f6:9b` |
| IPv4 | 32 | 4 | 4 decimal numbers, 0–255 | `192.168.10.12` |
| IPv6 | 128 | 16 | 8 groups of 4 hex digits | `2001:0db8:0000:0000:0000:0000:0000:0001` |

### MAC addresses (48 bits)

A **MAC address** is 6 bytes. Each byte is two hex digits, so a MAC is 12 hex digits, usually
written in pairs with colons. Under the Institute of Electrical and Electronics Engineers (IEEE)
802 standard, the 6 bytes have two halves:

- **First 3 bytes (24 bits):** the **Organizationally Unique Identifier (OUI)**, assigned by the IEEE Registration Authority to an
  organization such as a hardware maker. The first six hex digits therefore point to the organization that
  registered the prefix ([RFC 9542 §2.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1)).
- **Last 3 bytes (24 bits):** assigned by the owner of that prefix to identify that specific interface.

```play
zoom: next
say: >-
  A MAC address is six bytes, and its standard splits them into two halves. The first three bytes are the
  Organizationally Unique Identifier, the OUI, assigned to the hardware maker. So you can often tell who
  built a network interface from its first six hex digits. The last three bytes are assigned by the
  manufacturer, to identify that one interface.
mark: [["First 3 bytes (24 bits)", "Last 3 bytes (24 bits)"], "OUI: the hardware maker", ~, "set by the maker: this one interface"]
```

```mermaid
block-beta
  columns 2
  oui["First 3 bytes (24 bits)"] dev["Last 3 bytes (24 bits)"]
  maker["OUI: the hardware maker"] nic["set by the maker: this one interface"]
```

Two bits inside the very first byte carry special meaning ([RFC 9542 §2.1.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1.1)):

- The rightmost bit (worth 1) tells **unicast** (`0`, one host) from **multicast or broadcast**
  (`1`, a group). Notice that `ff:ff:ff:ff:ff:ff` has `1` in that bit.
- The bit next to it (worth 2) tells an address the manufacturer assigned from its registered prefix (`0`, universal) from one assigned
  locally (`1`, local), for example by software. For example, `aa` is `10101010`, whose last two
  bits are `10`: unicast, and local.

That lowest bit of the first byte is what marks a frame as meant for one host or for a group:

```play
show: next
say: >-
  Two bits inside the very first byte carry special meaning. The rightmost bit, worth one, tells one host,
  unicast, from a group: multicast or broadcast. Here a frame arrives at a switch for the host on the top
  right. Its first byte is A A, which is one zero one zero, one zero one zero. The last bit is zero, so it's
  unicast, for one host. The bit next to it, worth two, tells an address the manufacturer assigned, zero, from
  one set by software or a virtual machine, one. Here it's one, so this address was set by software, not the
  manufacturer. It's unicast, and the switch's table knows the port, so the frame goes out that one port only.
  Now a frame arrives for the all-ones address, F F in every byte. F F is one one one one, one one one one,
  so its last bit is one: a group address. All ones is the broadcast, so the switch copies it out of every
  other port.
card: [0, ~, 1, ~, ~, ~, ~, 2, 3, ~, ~]
mark: [(none), ~, "aa:c1:ab:d7:f6:9b", "10101010", unicast (local), ~, ~, "aa:c1:ab:d7:f6:9b", (none), "11111111", broadcast]
```

```show
title: One bit decides unicast or broadcast
text: Two frames arrive at a switch. It looks at the last bit of the destination MAC's first byte.
simplifies: The switch's MAC address table already knows where aa:c1:ab:d7:f6:9b lives; learning is left out.
stage:
  nodes:
    sw: {at: [250, 130], kind: switch, label: switch}
    a: {at: [40, 130], kind: host, label: laptop}
    b: {at: [460, 40], kind: host, label: "aa:c1:ab:d7:f6:9b"}
    c: {at: [460, 220], kind: host, label: printer}
  links: [a-sw, sw-b, sw-c]
tables:
  "switch: first byte of the destination MAC":
    columns: [frame, first byte, binary, last bit, means]
    rows: []
simulate:
  - caption: "A frame for aa:c1:ab:d7:f6:9b arrives. Its first byte aa is 10101010: last bit 0 means unicast, one host. The bit before it is 1, so the address was set by software, not the manufacturer."
    send: [{from: a, to: sw, label: "dst aa:c1:…", color: "#e8590c"}]
    tables: {"switch: first byte of the destination MAC": {set: [[first, aa, "10101010", 0, unicast (local)]]}}
  - caption: Unicast, and the table knows the port, so the frame goes out that one port only.
    send: [{from: sw, to: b, label: "dst aa:c1:…", color: "#e8590c"}]
  - caption: "A frame for ff:ff:ff:ff:ff:ff arrives. ff is 11111111: last bit 1 means a group address. All ones is the broadcast, so the switch copies it out every other port."
    send:
      - {from: a, to: sw, label: "dst ff:ff:…", color: "#1c7ed6"}
      - {from: sw, to: b, label: broadcast, color: "#1c7ed6", at: 0.8}
      - {from: sw, to: c, label: broadcast, color: "#1c7ed6", at: 0.8}
    tables: {"switch: first byte of the destination MAC": {set: [[second, ff, "11111111", 1, broadcast]]}}
```

### IPv4 addresses (32 bits)

An **IPv4 address** is 4 bytes, each written as a decimal number separated by dots. That's why no
part of an IPv4 address is ever bigger than 255: one byte can't hold more.

```play
zoom: next
say: >-
  An IPv4 address is four bytes, each written as a decimal number, with dots between them. The top row is
  how people write 192.168.10.12. The bottom row is the same four bytes, as the computer holds them. That's
  why no part of an IPv4 address is ever bigger than 255: one byte can't hold more.
mark: [(none), ["192", "168", "10", "12"], ["11000000", "10101000", "00001010", "00001100"], (none)]
```

```mermaid
block-beta
  columns 4
  a["192"] b["168"] c["10"] d["12"]
  e["11000000"] f["10101000"] g["00001010"] h["00001100"]
```

The top row is how people write `192.168.10.12`; the bottom row is the same four bytes as the
computer holds them.

```play
zoom: same
think: 4
wait: 1
say: >-
  Someone writes an IPv4 address as 192.168.300.1. How do you know at once that it's wrong?
mark: [(none), ~]
```
```play
zoom: same
say: >-
  Each of the four numbers is one byte, and a byte can hold at most 255. 300 can't fit.
mark: [["192", "168", "10", "12"], ~]
```

A router reads the address as 32 bits in a row, from bit 0 on the left to bit 31 on the right.
The number after the slash, the **prefix length**, splits it into two parts ("Masks" below
explains it fully). With `/24`, the first 24 bits name the network and the last 8 name one host on
it:

```play
zoom: next
say: >-
  A router reads the address as 32 bits in a row. The number after the slash, the prefix length, splits it
  into two parts. With slash 24, the first 24 bits name the network. The last 8 bits name one host on it.
mark: [(none), ~, [First octet, Second octet, Third octet], Fourth octet]
```

```figure
type: header
title: The IPv4 address 192.168.10.12/24 as 32 bits, network part and host part
fields:
  - {name: First octet, bits: 8, value: "192 = 11000000", about: "part of the network"}
  - {name: Second octet, bits: 8, value: "168 = 10101000", about: "part of the network"}
  - {name: Third octet, bits: 8, value: "10 = 00001010", about: "the last 8 of the 24 network bits"}
  - {name: Fourth octet, bits: 8, value: "12 = 00001100", highlight: true, about: "the host part: which device on the network"}
```

### Why IPv4 has 32 bits

Why 32 bits, and not more? Vint Cerf, then the program manager of the Internet project, has told
the story himself. Around 1977, when the Internet Protocol (IP) was being split off from the
Transmission Control Protocol (TCP), the designers argued about how big an address should be. There
were three camps: 32 bits, 128 bits, and addresses of variable length.

Each choice had a cost. To Cerf, 128 bits seemed far too big at the time. Variable-length addresses
worried the software people, because a computer would spend extra work finding where each field of
the header starts. And any new packet format meant another round of building and testing.

**Cerf decided to stick with 32 bits, which left plenty of room to test the design at a reasonable
scale.** That test address became the address of the whole Internet, and its 4.3 billion addresses
ran out: the global free pool of IPv4 addresses was depleted on February 3, 2011
([American Registry for Internet Numbers](https://www.arin.net/vault/blog/2011/02/03/iana-ipv4-free-pool-depletion/)). IPv6, below, went to 128 bits: the size that had seemed far too big in 1977.

```play
show: next
say: >-
  Why 32 bits, and not more? Vint Cerf, then the program manager of the Internet project, has told the story
  himself. Around 1977, when the Internet Protocol was being split off from the Transmission Control
  Protocol, the designers argued about how big an address should be. There were three camps: 32 bits, 128
  bits, and addresses of variable length. Each choice had a cost. To Cerf, 128 bits seemed far too big at
  the time. Variable-length addresses worried the software people, because a computer would spend extra work
  finding where each field of the header starts. And any new packet format meant another round of building
  and testing.
card: [{still: 0}, ~, ~, 1, 2, ~, ~, ~]
mark: [(none), (none), (none), ["32 bits", "128 bits", variable length], (none), "seemed far too big", "extra work to find header fields", "another build-and-test round"]
```

```show
title: Choosing the size of an IPv4 address
text: "Step through the three options of 1977 and the one that was picked, as Vint Cerf told it (internet-history list, February 2019)."
simplifies: Cerf's own short account, reduced to one line per option; the debate itself ran through 1976 and 1977 among many people.
stage:
  nodes:
    cerf: {at: [60, 140], icon: "👤", label: "Cerf, program manager"}
    b32: {at: [330, 40], icon: "📄", label: "32 bits"}
    b128: {at: [330, 140], icon: "📄", label: "128 bits"}
    var: {at: [330, 240], icon: "📄", label: variable length}
    net: {at: [600, 40], kind: cloud, label: the whole Internet}
  links:
    - cerf-b32
    - cerf-b128
    - cerf-var
    - b32-net
tables:
  "address size, around 1977":
    columns: [option, the case for or against]
    rows:
      - ["32 bits", "?"]
      - ["128 bits", "?"]
      - [variable length, "?"]
      - [any new format, "?"]
simulate:
  - caption: Around 1977, as IP was split off from TCP, three camps argued about the address size (Cerf, 2019).
    send:
      - {from: b32, to: cerf, label: "32 bits"}
      - {from: b128, to: cerf, label: "128 bits"}
      - {from: var, to: cerf, label: variable length}
  - caption: Each had a cost. 128 bits seemed far too big; variable length meant extra work for every packet; and any new packet format meant another round of building and testing (Cerf, 2019).
    ports: {b128:cerf: {text: far too big, tone: bad}, var:cerf: {text: extra work, tone: bad}}
    tables: {"address size, around 1977": {set: [["128 bits", "seemed far too big"], [variable length, "extra work to find header fields"], [any new format, "another build-and-test round"]]}}
  - caption: As program manager, Cerf stuck with 32 bits, enough room to test the design at a reasonable scale (Cerf, 2019).
    send: [{from: cerf, to: b32, label: stick with 32, color: "#2b8a3e"}]
    ports: {b32:cerf: {text: chosen, tone: ok}}
    tables: {"address size, around 1977": {set: [["32 bits", "room to test at reasonable scale"]]}}
  - caption: "In the end, the test size became the whole Internet's, and its 4.3 billion addresses ran out (ARIN, February 3, 2011). IPv6 went to 128 bits."
    send: [{from: b32, to: net, label: 4.3 billion addresses}]
    ports: {b32:cerf: {text: test size, tone: warn}, net:b32: {text: ran out, tone: bad}, b128:cerf: {text: IPv6 uses it, tone: ok}}
```

```play
show: Choosing the size of an IPv4 address
say: >-
  Cerf decided to stick with 32 bits, which left plenty of room to test the design at a reasonable scale.
  That test address became the address of the whole Internet, and its 4.3 billion addresses ran out. IPv6,
  next, went to 128 bits: the size that had seemed far too big in 1977.
card: [{still: 3}, 4, ~]
mark: ["room to test at reasonable scale", "32 bits", "128 bits"]
```

### IPv6 addresses (128 bits)

IPv4's 32 bits give about 4.3 billion addresses, which ran out as the Internet grew. **IPv6** uses
128 bits (16 bytes). Writing 16 decimal numbers would be unreadable, so IPv6 uses hex: 32 hex
digits grouped into **8 groups of 4 hex digits** (16 bits each), separated by colons.

```play
zoom: next
say: >-
  IPv4's 32 bits give about 4.3 billion addresses, and they ran out as the Internet grew. IPv6 uses 128 bits,
  sixteen bytes. Sixteen decimal numbers would be unreadable, so IPv6 uses hex: 32 hex digits, in eight
  groups of four, separated by colons. Each group is four hex digits, so sixteen bits.
mark: [(none), (none), ["2001", "0db8", "0000", "0001"], "0db8"]
```

```mermaid
block-beta
  columns 4
  g1["2001"] g2["0db8"] g3["0000"] g4["0000"]
  g5["0000"] g6["0000"] g7["0000"] g8["0001"]
```

Because IPv6 addresses can contain long runs of zeros, RFC 4291 §2.2 and RFC 5952 define
two shortening rules:

1. **Drop leading zeros in each group:** `0db8` becomes `db8`, `0000` becomes `0`, `0001` becomes
   `1`. Never drop trailing zeros (`2001` stays `2001`).
2. **Collapse one run of consecutive all-zero groups to `::`.** You may use `::` **at most once**
   in an address. The reader works out how many zero groups it replaced by counting how many
   groups are missing from 8.

Applying both rules to `2001:0db8:0000:0000:0000:0000:0000:0001` gives **`2001:db8::1`**. Two
groups are shown (`2001`, `db8`) before `::` and one (`1`) after, so `::` stands for 8 − 3 = 5
groups of `0000`. Every hex digit is 4 bits, so an IPv6 prefix length like `/64` lands cleanly
after 16 hex digits: exactly the first four groups.

<details class="deeper"><summary>Going deeper: why IPv6 addresses are 128 bits</summary>

The 1977 argument about address size came back when IPv6 was chosen. RFC 1752 (January 1995), S.
Bradner and A. Mankin's recommendation for the next-generation Internet Protocol (IPng), calls
address size and format one of the most hotly discussed questions. Four views competed: 8 bytes,
16 bytes, the 20-byte addresses of the Open Systems Interconnection (OSI) protocols, and variable
length. Unanimity was not achieved, the authors write, but a clear majority saw 16-byte
fixed-length addresses as the best compromise between efficiency, functionality, flexibility and
global applicability ([RFC 1752 §10.2](https://www.rfc-editor.org/rfc/rfc1752.html#section-10.2)).

</details>

<details class="deeper"><summary>Going deeper: the one "right" way to write an IPv6 address</summary>

The two rules above allow several spellings of the same address: `2001:db8:0:0:1:0:0:1` can be
shortened as `2001:db8::1:0:0:1` or `2001:db8:0:0:1::1`. Both are valid input, but searching logs
for one misses the other. RFC 5952 §4 therefore fixes one **canonical** form that software should
print:

1. Leading zeros in each group are always dropped (`db8`, never `0db8`).
2. `::` replaces the **longest** run of zero groups; if two runs tie, the first one. So the
   example is written `2001:db8::1:0:0:1`.
3. `::` is never used for a single zero group: `2001:db8:0:1:1:1:1:1`, not `2001:db8::1:1:1:1:1`.
4. Hex letters are lower case.

Two more notations you will meet. When an address needs a port number, the colons would be
ambiguous, so it goes in square brackets: `[2001:db8::1]:443`. And an IPv4 address can be written
inside an IPv6 one in dotted form, as in `::ffff:192.0.2.1`, the IPv4-mapped form that the sockets interface
uses to show an IPv4 peer to an IPv6 socket ([RFC 3493 §3.7](https://www.rfc-editor.org/rfc/rfc3493.html#section-3.7)).

</details>

```play
show: next
say: >-
  Real IPv6 addresses often hold long runs of zeros, so the standards define two shortening rules. Rule one:
  drop the leading zeros in each group. Zero D B 8 becomes D B 8, four zeros become a single zero, and zero
  zero zero one becomes one. Never drop trailing zeros: 2001 keeps its zeros, because they aren't leading.
  Rule two: collapse one run of all-zero groups into a double colon. Here the five zero groups in a row
  become the double colon. You may use the double colon at most once in an address. The reader works out how
  many groups it hides by counting how many are missing from eight. Two groups before it and one after make
  three, so it stands for eight minus three: five zero groups. And on the wire, the address is still all 128
  bits.
card: [0, 1, ~, ~, 2, ~, ~, 3, ~, ~]
mark: [full, rule 1, ~, ~, rule 2, ~, ~, (none), ~, ~]
```

```show
title: Shortening an IPv6 address
text: The two rules, applied one at a time to a full 128-bit address.
simplifies: A worked example on paper; a router stores the address as 128 bits and only shortens it when printing.
stage:
  nodes:
    host: {at: [60, 130], kind: host, label: "2001:db8::1"}
    router: {at: [440, 130], label: router}
  links: [host-router]
tables:
  "the address":
    columns: [step, written]
    rows: [[full, "2001:0db8:0000:0000:0000:0000:0000:0001"]]
simulate:
  - caption: "Rule 1: drop leading zeros in each group. 0db8 becomes db8, 0000 becomes 0, 0001 becomes 1. 2001 keeps its zeros, because they aren't leading."
    tables: {"the address": {set: [[rule 1, "2001:db8:0:0:0:0:0:1"]]}}
  - caption: "Rule 2: collapse one run of all-zero groups to ::. Here five zero groups in a row become ::."
    tables: {"the address": {set: [[rule 2, "2001:db8::1"]]}}
  - caption: "Reading it back: 2 groups before :: and 1 after makes 3, so :: stands for 8 − 3 = 5 zero groups. The host sends with this address; on the wire it is still all 128 bits."
    send: [{from: host, to: router, label: "src 2001:db8::1", color: "#e8590c"}]
```

```play
show: next
say: >-
  Linux shortens an address the same way when it prints one. Here the address goes in written out in full,
  every leading zero included. Linux prints it back in the short form. Leading zeros are dropped, and the five
  zero groups are collapsed to a double colon.
card: [0, 1, 2, ~]
```

```show
title: Linux prints the short form
text: The address goes in written out in full, all 32 hex digits. ip prints it back in the canonical short form.
simplifies: A throwaway host with one test link. The link-local address the kernel also adds is left out.
scene: {type: terminal, host: "root@host", prompt: "#", from: "pyite/host, iproute2 6.9.0: an address added to a test link"}
simulate:
  - caption: The address is added in its full form, with every leading zero.
    run:
      cmd: ip -6 addr add 2001:0db8:0000:0000:0000:0000:0000:0001/64 dev eth1
      out: ""
  - caption: "ip shows it as 2001:db8::1: leading zeros dropped (rule 1), the five zero groups collapsed to :: (rule 2)."
    run:
      cmd: ip -6 addr show dev eth1
      out: |
        2: eth1: <BROADCAST,NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue state UNKNOWN
            inet6 2001:db8::1/64 scope global nodad
               valid_lft forever preferred_lft forever
      hl: {"2001:db8::1/64": ok}
```

```quiz
question: "Someone writes the IPv6 address 2001:db8::5::1. What's wrong with it?"
choices:
  - text: ":: appears twice, so nobody can tell how many zero groups each one stands for"
    correct: true
    why: ":: may be used at most once. The reader works out its size by counting how many groups are missing from 8; two of them make that impossible."
  - text: "5 isn't a valid hex digit"
    why: "5 is fine: hex digits run 0–9 then a–f."
  - text: "IPv6 addresses can't end in 1"
    why: "They can: 2001:db8::1 is the lesson's own example."
```

```quiz
question: "A frame's destination MAC is 01:00:5e:00:00:05. Is it for one host or a group?"
choices:
  - text: "A group (multicast): the first byte 01 is 00000001, so its last bit is 1"
    correct: true
    why: "The rightmost bit of the first byte is the group bit. 1 means multicast or broadcast, so a switch doesn't treat it as one host's address."
  - text: "One host: only ff:ff:ff:ff:ff:ff is a group"
    why: "ff:ff:ff:ff:ff:ff is just the all-hosts group. Any MAC whose first byte is odd is a group address."
  - text: "You can't tell without the manufacturer's OUI"
    why: "The OUI says which organization registered the prefix, but the group bit is in the address itself, so you can tell straight away."
```

## Masks and bitwise operations

The **prefix length**, the number after the slash in `192.168.10.12/24`, says how many bits at the
front of the address name the network. Written out as bits, it's a **mask**: that many ones,
followed by zeros, to make 32 bits.

Because the ones in a mask always come first in one unbroken run, any single byte of a subnet mask
can only ever be one of **nine values**:

```play
zoom: next
say: >-
  The prefix length, the number after the slash, says how many bits at the front of the address name the
  network. Written out as bits, it's a mask: that many ones, followed by zeros, to make 32 bits. The ones in a
  mask always come first, in one unbroken run. So any single byte of a mask can only be one of nine values.
  Each extra one adds the next place value: 128, then 192, then 224, and so on, up to 255. When that byte is
  the last byte of the mask, the last column gives the prefix: 192 there makes a slash 26.
mark: [(none), ~, Leading ones, Binary, ["128", "192", "224", "255"], ["192", "/26"]]
```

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

```play
zoom: same
think: 4
wait: 1
say: >-
  So could 160, one zero one zero, zero zero zero zero, ever be a byte of a mask?
mark: [Binary]
```
```play
zoom: same
say: >-
  No. It has a zero between two ones, so it isn't one unbroken run, and it isn't in the table.
mark: [(none), Binary]
```

### Bitwise AND: finding the network address

To find which network an address belongs to, keep the address bits where the mask has a `1`, and
turn the rest to `0`. Here's `10.1.1.70/27`, looking only at the last byte (the first three are
kept whole):

```play
zoom: next
say: >-
  To find which network an address belongs to, keep the address bits where the mask has a one, and turn the
  rest to zero. Take 10.1.1.70/27, and look only at the last byte, since the first three are kept whole.
  70 is zero one zero zero, zero one one zero. The last byte of a slash 27 mask is one one one zero, zero zero
  zero zero. And the result is zero one zero zero, zero zero zero zero: 64.
mark: [(none), address 70, "01000110", "11100000", [network 64, "01000000"]]
```

```mermaid
block-beta
  columns 2
  a["address 70"] b["01000110"]
  c["mask /27"] d["11100000"]
  e["network 64"] f["01000000"]
```

Work through it one column at a time, from the left. Where the mask has a `1`, copy the address
bit down. Where the mask has a `0`, write `0`, whatever the address bit was:

```play
zoom: next
say: >-
  Work through it one column at a time, from the left. Where the mask has a one, copy the address bit down.
  Where the mask has a zero, write a zero, whatever the address bit was. The first three columns are copied,
  zero one zero, and the last five become zeros. That's 64, so 10.1.1.70/27 is on the network 10.1.1.64/27.
  A result bit is one only when the address bit and the mask bit are both one, so engineers call this a
  bitwise AND. Computers do exactly this, billions of times a second.
mark: [Column, Mask /27, ~, Network (AND), ~, [Address 70, Mask /27, Network (AND)], (none)]
```

| Column | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Address 70 | 0 | 1 | 0 | 0 | 0 | 1 | 1 | 0 |
| Mask /27 | 1 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| Network (AND) | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 |

The first three columns are copied (`010`), and the last five become zeros. `01000000` is 64, so
`10.1.1.70/27` is on the network `10.1.1.64/27`. Computers do exactly this, billions of times a
second; engineers call it a **bitwise AND**, because a result bit is `1` only when the address bit
*and* the mask bit are both `1`.

Here is why a host does that AND. It decides whether a destination is on its own network, or
needs the **gateway**: the router that is its way off the LAN.

```play
show: A host uses AND to choose local or gateway
say: >-
  Why does a host do that AND? To decide whether a destination is on its own network, or needs the gateway:
  the router that is its way off the LAN. Here host 10.1.1.70 sends to 10.1.1.80. 80 is zero one zero one,
  zero zero zero zero. ANDed with the mask, that gives zero one zero zero, zero zero zero zero, which is 64.
  That's its own network, so it sends the packet straight onto the LAN.
card: [0, ~, 1, ~, ~, ~]
mark: [(none), gateway 10.1.1.65, dst 10.1.1.80, "01010000", "01000000", ".64 same"]
```
```play
show: A host uses AND to choose local or gateway
think: 4
wait: 1
say: >-
  Now it sends to 10.1.1.100. 100 is zero one one zero, zero one zero zero. Same network, or the gateway?
card: [{still: 1}, ~, ~]
mark: [(none), ~, ~]
```
```play
show: A host uses AND to choose local or gateway
say: >-
  ANDed with the mask, it gives zero one one zero, zero zero zero zero, which is 96. That's network 96, not its own 64, so
  the host hands the packet to its gateway.
card: [2, ~]
mark: ["01100000", ".96 other"]
```

```show
title: A host uses AND to choose local or gateway
text: Host 10.1.1.70/27 sends to two destinations. For each one it ANDs both addresses with its mask and compares.
simplifies: Only the last byte is shown, because the /27 mask keeps the first three bytes whole. The Address Resolution Protocol (ARP) lookup for each MAC address, and the replies, are left out.
stage:
  nodes:
    h70: {at: [40, 130], kind: host, label: 10.1.1.70/27}
    sw: {at: [240, 130], kind: switch}
    h80: {at: [440, 30], kind: host, label: 10.1.1.80}
    gw: {at: [440, 230], label: gateway 10.1.1.65}
  links: [h70-sw, sw-h80, sw-gw]
tables:
  "h70: last byte AND 11100000":
    columns: [address, last byte, AND result, network]
    rows: [[own 10.1.1.70, "01000110", "01000000", .64]]
simulate:
  - caption: "Destination 10.1.1.80. 80 is 01010000; AND 11100000 gives 01000000 = 64. Same network as its own .64, so the host sends it straight onto the LAN."
    tables: {"h70: last byte AND 11100000": {set: [[dst 10.1.1.80, "01010000", "01000000", ".64 same"]]}}
    send: [{path: [h70, sw, h80], label: "dst 10.1.1.80", color: "#e8590c"}]
  - caption: "Destination 10.1.1.100. 100 is 01100100; AND 11100000 gives 01100000 = 96. That's network .96, not its own .64, so the host hands the packet to its gateway."
    tables: {"h70: last byte AND 11100000": {set: [[dst 10.1.1.100, "01100100", "01100000", ".96 other"]]}}
    send: [{path: [h70, sw, gw], label: "dst 10.1.1.100", color: "#e8590c"}]
```

```play
show: next
say: >-
  Linux makes the same choice with its routing table. The host has two routes. The kernel made the first one
  from the address and its slash 27 mask, and the default route points at the gateway. Ask the kernel about
  10.1.1.80: 80 AND 224 is 64, the host's own network, so it goes straight out of eth1, with no via. Ask
  about 10.1.1.100: 100 AND 224 is 96, another network. Only the default route matches, so the packet goes
  via the gateway.
card: [0, 1, ~, 2, 3, ~]
mark: [(none), ["10.1.1.64/27", "via 10.1.1.65"], ~, [dst .80, "10.1.1.80 dev eth1"], dst .100, [dst .100, "via 10.1.1.65"]]
```

```show
title: The same choice, as the host's routing table makes it
text: A Linux host with 10.1.1.70/27 and gateway 10.1.1.65. ip route get asks the kernel what it would do with each destination.
simplifies: A throwaway host with one link and two routes. The AND itself happens inside the kernel; the table shows it for the last byte only.
scene:
  - {type: terminal, host: "root@host", prompt: "#", from: "pyite/host, iproute2 6.9.0: 10.1.1.70/27 on a test link"}
  - type: table
    from: "python3 3.12 on pyite/host: last byte AND 224"
tables:
  "last byte AND 11100000":
    columns: [address, last byte, AND result, network]
    rows: [[own .70, "01000110", "01000000", ".64"]]
simulate:
  - caption: The host has two routes. The kernel made the first from the address and its /27 mask; the default route points at the gateway.
    run:
      cmd: ip route
      out: |
        default via 10.1.1.65 dev eth1
        10.1.1.64/27 dev eth1 proto kernel scope link src 10.1.1.70
      hl: {"10.1.1.64/27": info, "via 10.1.1.65": info}
  - caption: "10.1.1.80: 80 AND 224 is 64, the host's own network. The kernel sends it straight out of eth1, with no via."
    run:
      cmd: ip route get 10.1.1.80
      out: "10.1.1.80 dev eth1 src 10.1.1.70 uid 0"
      hl: {"10.1.1.80 dev eth1": ok}
    tables: {"last byte AND 11100000": {set: [[dst .80, "01010000", "01000000", ".64 same"]]}}
    mark: {"last byte AND 11100000": {dst .80: ok}}
  - caption: "10.1.1.100: 100 AND 224 is 96, another network. Only the default route matches, so the packet goes via the gateway."
    run:
      cmd: ip route get 10.1.1.100
      out: "10.1.1.100 via 10.1.1.65 dev eth1 src 10.1.1.70 uid 0"
      hl: {"via 10.1.1.65": warn}
    tables: {"last byte AND 11100000": {set: [[dst .100, "01100100", "01100000", ".96 other"]]}}
    mark: {"last byte AND 11100000": {dst .100: warn}}
```

### Bitwise NOT and OR: finding the broadcast address

Two companion operations complete the picture:

- **Bitwise NOT** flips every bit (`1` → `0`, `0` → `1`). Flipping the `/27` mask's last byte
  `11100000` (224) gives `00011111` (31) — the **host mask** (some routers call it a wildcard
  mask). Notice `224 + 31 = 255`: a byte and its bitwise NOT always add up to 255.
- **Bitwise OR** outputs `1` whenever *either* input bit is `1`. Taking `address OR (NOT mask)`
  keeps the network bits and forces every host bit to `1`. That gives the **broadcast address**:
  `01000110 OR 00011111 = 01011111` (64 + 16 + 8 + 4 + 2 + 1 = 95). So the broadcast address for
  `10.1.1.64/27` is `10.1.1.95`.

The zeros at the end of the mask are the **host part**: here 5 bits, which give 32 addresses in
each network (`.64` through `.95`). That's all the arithmetic subnetting needs, and
`start-subnetting` builds on it.

<details class="deeper"><summary>Going deeper: the same AND inside a router, and a mask that isn't a mask</summary>

A router uses the identical operation to search its routing table. For every candidate line it
ANDs the packet's destination address with that line's mask and compares the result with the
line's network address. Several lines can match; the router picks the one with the most ones in
its mask, the **longest prefix match**. A packet for `10.1.1.70` matches `10.1.1.64/27`,
`10.1.1.0/24` and `0.0.0.0/0`, and the /27 wins. Routers must use the longest matching prefix
([RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2)).

A linear scan does not scale to router-sized tables, so networking chips use
other structures, such as a tree keyed on the address bits, or ternary content-addressable memory that
searches all its entries in a single cycle
([APNIC Blog](https://blog.apnic.net/2023/01/10/longest-prefix-matching-in-networking-chips/)).

The **host mask** (`0.0.0.31` for a /27) has a second life. Access lists on Cisco routers and Open Shortest Path First (OSPF) `network` statements, which pick the interfaces that run OSPF
([ipSpace.net](https://blog.ipspace.net/2007/07/be-smart-when-using-ospf-network/)), use it as a **wildcard mask**: a `0` bit means
"must match", a `1` bit means "don't care"
([Cisco](https://www.cisco.com/c/en/us/support/docs/security/ios-firewall/23602-confaccesslists.html)).

Read bit by bit, `10.1.0.1` with wildcard `0.0.254.0` would match `10.1.0.1`, `10.1.2.1`, `10.1.4.1` and so on: only the lowest bit of the third byte
must match, and it must be `0`, so the third byte must be even. Cisco's examples all use one unbroken run of ones, so check
whether your platform accepts anything else.

</details>

```play
show: next
say: >-
  Two companion operations complete the picture. Bitwise NOT flips every bit, ones to zeros and zeros to ones.
  Flipping the slash 27 mask's last byte, 224, gives zero zero zero one, one one one one, which is 31: the host
  mask. A byte and its NOT always add up to 255: 224 plus 31 is 255. Bitwise OR gives a one wherever either
  input bit is one. Address OR host mask keeps the network bits, and forces every host bit to one. 70 OR 31 is
  zero one zero one, one one one one, which is 95. So the broadcast address of 10.1.1.64/27 is 10.1.1.95. A
  packet sent there reaches every host on the network. The five zeros at the end of the mask are the host
  part, and they give 32 addresses in each network, from 64 to 95. That's all the arithmetic that subnetting
  needs.
card: [0, ~, 1, ~, ~, 2, ~, 3, ~, ~, ~]
mark: [(none), mask /27, NOT mask, ["224", "31"], (none), 70 OR 31, "95", (none), ~, mask /27, (none)]
```

```show
title: OR with the host mask gives the broadcast address
text: Host 10.1.1.70/27 works out its network's broadcast address, then uses it.
simplifies: Last byte only. The other hosts on the LAN are drawn as two; a /27 has room for 30.
stage:
  nodes:
    h70: {at: [40, 130], kind: host, label: 10.1.1.70/27}
    sw: {at: [240, 130], kind: switch}
    h80: {at: [440, 30], kind: host, label: 10.1.1.80}
    h90: {at: [440, 230], kind: host, label: 10.1.1.90}
  links: [h70-sw, sw-h80, sw-h90]
tables:
  "h70: working":
    columns: [step, bits, decimal]
    rows: [[mask /27, "11100000", 224]]
simulate:
  - caption: NOT flips every bit of the mask, giving the host mask.
    tables: {"h70: working": {set: [[NOT mask, "00011111", 31]]}}
  - caption: Address OR host mask keeps the network bits and forces every host bit to 1.
    tables: {"h70: working": {set: [[70 OR 31, "01011111", 95]]}}
  - caption: The broadcast address is 10.1.1.95. A packet with that destination reaches every host on the /27.
    send:
      - {path: [h70, sw, h80], label: "dst 10.1.1.95", color: "#1c7ed6"}
      - {path: [h70, sw, h90], label: "dst 10.1.1.95", color: "#1c7ed6"}
```

```quiz
question: "Host 10.1.1.70/27 sends to 10.1.1.97. What does it do?"
choices:
  - text: "Sends it straight onto the LAN, because the first three bytes match"
    why: "A /27 mask also covers 3 bits of the last byte. 97 AND 224 is 96, not 64, so 10.1.1.97 is on another network."
  - text: "Hands it to the gateway: 97 AND 224 = 96, a different network from its own .64"
    correct: true
    why: "The host ANDs both addresses with its mask. Different network results mean the destination isn't on its LAN."
  - text: "Treats it as a broadcast, because it's just above .95"
    why: "10.1.1.95 is the broadcast of the .64 network only. .97 is an ordinary host address on the .96 network."
```

```quiz
question: "Why can't 160 (10100000) appear in a subnet mask?"
choices:
  - text: "A mask's ones must come first in one unbroken run, and 10100000 has a 0 between two ones"
    correct: true
    why: "A mask says the first N bits are the network. A gap in the ones would mean no single prefix length, so only the nine values in the table can appear."
  - text: "160 is bigger than 128"
    why: "192, 224 and 255 are bigger still and are fine. The rule is about the pattern of bits."
  - text: "Masks must be even numbers"
    why: "Most mask bytes are even, but that isn't the rule: 10100000 is even and still invalid because of its gap."
```

<details class="deeper"><summary>Going deeper: a checksum worked by hand in hex</summary>

Every IPv4 header carries a 16-bit **header checksum** so a router can spot a header damaged in
transit. It is computed with nothing more than the hex addition from this lesson. Take a real
20-byte header: from 192.168.0.1 to 192.168.0.199, with User Datagram Protocol (UDP) inside, and a
Time to Live (TTL) of 64. Here it is as ten 16-bit words, with the checksum word set to zero:

`4500 0073 0000 4000 4011 0000 c0a8 0001 c0a8 00c7`

1. **Add the words.** `4500 + 0073 + 0000 + 4000 + 4011 + 0000 + c0a8 + 0001 + c0a8 + 00c7` =
   `2479c`. That's more than 16 bits.
2. **Fold the carry back in** ("end-around carry"): take the part above 16 bits (`2`) and add it to
   the bottom 16 bits: `479c + 2` = `479e`.
3. **Invert every bit** (bitwise NOT): `479e` is `0100 0111 1001 1110`; flipped, `1011 1000 0110 0001`,
   which is `b861`. That goes in the checksum field.

The receiver adds all ten words *including* `b861` the same way. A correct header always sums to
`ffff`, because a number plus its own inverse is all ones.

Any other result means the header was damaged, and the datagram is discarded at once by the device that detects the error ([RFC 791 §1.4](https://www.rfc-editor.org/rfc/rfc791.html#section-1.4)). TCP and UDP use the same "ones' complement" sum over
their own data ([RFC 1071](https://www.rfc-editor.org/rfc/rfc1071.html) explains how to compute it efficiently).

</details>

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
   assigned by the manufacturer).

   </details>

6. Expand the shortened IPv6 address `2001:db8:0:1::a` back to all 8 groups of 4 hex digits.

   <details class="deeper"><summary>Answer</summary>

   Four groups are written before `::` and one after, leaving 8 − 5 = 3 all-zero groups in the
   middle. Restore leading zeros in every group:
   **`2001:0db8:0000:0001:0000:0000:0000:000a`**.

   </details>

## Summary

- One bit has two values, and every extra bit doubles the count, so n bits hold two to the power n values, numbered from 0.
- A byte, or octet, is 8 bits and holds 0 to 255. Link speeds are counted in bits per second and file sizes in bytes, so divide a link speed by 8 to compare them.
- To read a binary byte, add up the place values (128, 64, 32, 16, 8, 4, 2, 1) that have a one. To write one, try the place values from the biggest down.
- One hex digit is exactly 4 bits, so a byte is always two hex digits.
- A MAC address is 48 bits in hex, an IPv4 address is 32 bits written as four decimal bytes, and an IPv6 address is 128 bits written as eight groups of four hex digits.
- The last bit of a MAC address's first byte tells one host from a group, and the bit next to it tells an address the manufacturer assigned from a locally assigned one.
- A prefix length written out as bits is a mask: that many ones, then zeros, 32 bits in all.
- Address AND mask gives the network address, and address OR the inverted mask gives the broadcast address. A host compares network addresses to choose between its own LAN and the gateway.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bit | a single yes-or-no value, 1 or 0 | Bits, nibbles, bytes and octets |
| Nibble | a group of 4 bits, exactly one hex digit | Bits, nibbles, bytes and octets |
| Byte (octet) | a group of 8 bits, holding 0 to 255 | Bits, nibbles, bytes and octets |
| Most Significant Bit (MSB) | the leftmost bit, worth 128 in a byte; the rightmost is the Least Significant Bit (LSB) | Counting in binary |
| Hexadecimal | base 16, a shorthand for binary with the digits 0 to 9 and a to f | Hexadecimal: binary in shorthand |
| Network byte order | the most significant byte goes on the wire first, also called big-endian | Counting in binary |
| Organizationally Unique Identifier (OUI) | the first 3 bytes of a MAC address, assigned to an organization | MAC addresses (48 bits) |
| Prefix length | how many bits at the front of an address name the network | Masks and bitwise operations |
| Mask | the prefix length written out as ones followed by zeros, 32 bits in all | Masks and bitwise operations |
| Bitwise AND | a result bit is 1 only when both input bits are 1 | Bitwise AND: finding the network address |
| Host mask | the mask with every bit flipped, called a wildcard mask on some routers | Bitwise NOT and OR: finding the broadcast address |
| Broadcast address | the address whose host bits are all 1 | Bitwise NOT and OR: finding the broadcast address |

## Check your understanding

1. How many different values can 4 bits hold, and how many can 8?

   <details class="deeper"><summary>Answer</summary>

   4 bits (a nibble) hold 16 values (0 to 15), which is why one hex digit is four bits. 8 bits
   (a byte or octet) hold 256 values (0 to 255).

   </details>

2. Convert `11110000` to decimal, then to hex.

   <details class="deeper"><summary>Answer</summary>

   128 + 64 + 32 + 16 = **240**. In hex, split it into `1111` and `0000`: that's `f` and `0`,
   so **`f0`**. You may also recognize it from the mask list: it's the last byte of a `/28`.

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

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): Internet Protocol (IPv4) 32-bit addressing and octet terminology; [Appendix B](https://www.rfc-editor.org/rfc/rfc791.html#appendix-B): data transmission order, most significant byte first (byte order fold).

- [RFC 1700](https://www.rfc-editor.org/rfc/rfc1700.html): big-endian "used throughout the Internet protocol documentation" (historic; now an online registry, RFC 3232).

- [RFC 1071](https://www.rfc-editor.org/rfc/rfc1071.html): computing the Internet checksum (checksum fold).

- [RFC 2469](https://www.rfc-editor.org/rfc/rfc2469.html#section-2) §2: canonical ("LSB") form, the first bit of each byte on the LAN is the least significant bit in memory, which puts the group indicator in the lowest bit of the first byte (byte order fold; MAC addresses).

- [Cisco, Configuring IP Access Lists](https://www.cisco.com/c/en/us/support/docs/security/ios-firewall/23602-confaccesslists.html): wildcard masks, 0 = match, 1 = ignore (mask fold).

- Vint Cerf, ["When did "32" bits for IP register as "not enough"?"](https://elists.isoc.org/pipermail/internet-history/2019-February/004939.html), internet-history mailing list, February 14, 2019: the 1977 address-size debate when IP split from TCP (32 bits, 128 bits, variable length), his choice of 32 bits as program manager and his reasons (why IPv4 has 32 bits).

- [RFC 4291](https://www.rfc-editor.org/rfc/rfc4291.html): IPv6 addressing. [§2.2](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.2): 128-bit address text representation and `::` compression; [§2.5.5.2](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.5.5.2): IPv4-mapped IPv6 addresses `::ffff:a.b.c.d` (IPv6 fold).

- [RFC 5952](https://www.rfc-editor.org/rfc/rfc5952.html): canonical text representation of IPv6 addresses. [§4](https://www.rfc-editor.org/rfc/rfc5952.html#section-4): the canonical form (leading zeros dropped, longest run, no `::` for one group, lower case); [§6](https://www.rfc-editor.org/rfc/rfc5952.html#section-6): `[address]:port` notation (IPv6 fold).

- [RFC 9542](https://www.rfc-editor.org/rfc/rfc9542.html) §2.1 and §2.1.1: IEEE-assigned 24-bit prefix (OUI) of a 48-bit MAC address, prefix owner assigns the rest, group (multicast) bit and universal/local bit as the two low bits of the first octet.

- C. E. Shannon, ["A Mathematical Theory of Communication"](https://people.math.harvard.edu/~ctm/home/text/others/shannon/entropy/entropy.pdf), Bell System Technical Journal, vol. 27, July and October 1948 (reprint with corrections), Introduction: "binary digits, or more briefly bits", the word credited to J. W. Tukey, and one bit per two-state device (Introduction).

- [Computer History Museum, Stretch timeline](http://archive.computerhistory.org/resources/text/IBM/Stretch/102636400.txt): the 1956 report in which Werner Buchholz's term "byte" first appears, and Stretch's support for the National Security Agency's 8-bit byte requirement. [Wikipedia, "Werner Buchholz"](https://en.wikipedia.org/wiki/Werner_Buchholz), quoting the 1962 book *Planning a Computer System*: "respelled to avoid accidental mutation to bit". [Jargon File, "byte"](https://lysator.liu.se/hackdict/split/byte.html): 6-, 7- and 9-bit bytes on older systems. [Bellovin, March 2023](https://www.cs.columbia.edu/~Smb/blog/2023-03/index.html): System/360's 8-bit bytes (Introduction).

- [Wikipedia, "Endianness"](https://en.wikipedia.org/wiki/Endianness): x86 little-endian; Arm little-endian in practice. [POSIX htonl](https://pubs.opengroup.org/onlinepubs/9799919799/functions/htonl.html): host and network byte order conversion.

- [NIST, binary prefixes](https://physics.nist.gov/cuu/Units/binary.html): kibi and mebi; kilo = 1,000.

- [American Registry for Internet Numbers, IANA IPv4 free pool depleted](https://www.arin.net/vault/blog/2011/02/03/iana-ipv4-free-pool-depletion/), February 3, 2011.

- [RFC 3493 §3.7](https://www.rfc-editor.org/rfc/rfc3493.html#section-3.7): IPv4-mapped addresses on IPv6 sockets.

- [RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2): longest matching prefix.

- [APNIC Blog, "Longest prefix matching in networking chips"](https://blog.apnic.net/2023/01/10/longest-prefix-matching-in-networking-chips/): linear scan does not scale; tries and TCAM. IANA [Ethernet numbers](https://www.iana.org/assignments/ieee-802-numbers/) (0x0800 = IPv4) and [service names and ports](https://www.iana.org/assignments/service-names-port-numbers/) (443 = https). Linux kernel [ip-sysctl](https://www.kernel.org/doc/html/latest/networking/ip-sysctl.html): ip_default_ttl default 64.

- Danny Cohen, ["On Holy Wars and a Plea for Peace" (IEN 137)](https://history.rfc-editor.org/ien/ien137.txt), April 1, 1980: the Big-Endian and Little-Endian names from Gulliver's Travels, and "Swift's point" (byte order fold).

- [RFC 1752 §10.2](https://www.rfc-editor.org/rfc/rfc1752.html#section-10.2): S. Bradner and A. Mankin, The Recommendation for the IP Next Generation Protocol, January 1995: the four views on address length and the majority for 16-byte fixed-length addresses (IPv6 size fold).
