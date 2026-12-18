# Subnetting by hand

When a network is built, it's given a block of addresses, for example `192.168.50.0/24`. It almost
never uses that block as one big network. Instead it cuts it into smaller pieces, called
**subnets**: one for each team, one for guests, and tiny ones for the links between routers.

Working out those pieces is called **subnetting**, and you'll do it in many labs. This lesson
teaches it slowly, one step at a time:

1. It starts with the simplest splits, the old classes A, B and C, written out in all 32 bits.
2. Then it moves the line inside a byte, which is real subnetting.
3. It shows a shortcut that gives the same answers in your head.
4. It ends with fitting subnets of different sizes into one block.

If binary is new to you, read `start-bits-binary-hex` first.

## Why cut a network into subnets

Picture a company that puts all 200 of its devices in one local area network (LAN). Every time
one device sends a broadcast, all 199 others have to stop and read it. A misbehaving laptop can
disturb everyone. And guests on the Wi-Fi sit on the same network as the payroll computers, with
nothing between them.

Now cut the block into subnets, one per group, and join them with a router. Broadcasts stay inside
their own subnet. And traffic between groups has to pass through the router, so the router can
decide who may talk to whom: guests can reach the Internet but not payroll.

```mermaid
flowchart TD
  B["192.168.50.0/24"] --> S["sales"]
  B --> E["eng"]
  B --> G["guests"]
  B --> L["links"]
```

It's like turning one big open-plan hall into rooms with doors. The building's street address
doesn't change, but each room gets its own range of numbers, and the walls keep the noise in.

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

```mermaid
block-beta
  columns 4
  a["192"] b["168"] c["50"] d["70"]
  n["network: 24 bits"]:3 h["host"]:1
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
were how computers knew where the network part ended.

A few first bytes were special. In class A, `0` and `127` were set aside: `0.0.0.0/8` means "this
network", and `127.0.0.0/8` is the host's own **loopback** address, such as `127.0.0.1` (Request
for Comments (RFC) 1122 §3.2.1.3). First bytes `224`–`239` were class D, for multicast (one sender
to a group). First bytes `240`–`255` were class E, reserved.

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

Here's one address from each class, written out in all 32 bits, with its mask on the top row. In
each table, the line between the "Network bits" and "Host bits" columns is the split. Look at the mask row first: ones over the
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
the Internet switched to **Classless Inter-Domain Routing (CIDR)** (RFC 1519, updated by RFC 4632).
With CIDR the line can go after *any* bit, and the prefix length says where. Writing it after a
slash, like `/22` or `/26`, is called **CIDR notation**. That's what the rest of this lesson does. The old names survive in conversation:
people still say "a class C" when they mean a `/24`.

<details class="deeper"><summary>Going deeper: from classes to subnets to CIDR, and why it mattered</summary>

The move away from classes happened in two steps, and both are still visible in old documentation.

1. **Subnetting inside a class (1985, RFC 950).** Organisations with a class A or B network wanted
   to cut it up internally. So RFC 950 let them add a subnet mask that moved the line further right
   *inside their own network*. The outside world still saw one classful network. Early rules
   forbade the first and last subnet ("subnet zero" and the "all-ones subnet"), because some
   software confused them with the whole network. Modern equipment uses them freely, and so does
   this lesson.
2. **Classless routing (1993, RFC 1519, now RFC 4632).** By the early 1990s two problems were
   urgent. Class B networks were running out, because so many organisations of 300 or 3,000 hosts
   needed more than a class C. And the routing tables of Internet routers were growing faster than
   router memory, because organisations that got several class Cs needed one route for each. CIDR
   solved both at once: hand out blocks of exactly the right size (a /22, a /20), and let providers
   announce one short prefix covering all their customers.

CIDR bought time, but not forever. The central pool of unallocated IPv4 addresses ran out on
3 February 2011. The regional registries then ran out one after another; the European registry
made its last regular allocation in November 2019. Since then, a network that needs more IPv4
addresses mostly gets them on a transfer market from another holder. And the Internet routing table
carries over a million IPv4 prefixes: the CIDR Report, which measures it daily, counted about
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
1918 reserves three blocks for **private** networks. Anyone may use them inside a home, office or
data centre, and routers on the public Internet never forward them:

| Block | Range | Common use |
|---|---|---|
| `10.0.0.0/8` | `10.0.0.0` – `10.255.255.255` | large enterprises, data centres, point-to-point links |
| `172.16.0.0/12` | `172.16.0.0` – `172.31.255.255` | medium networks, container platforms |
| `192.168.0.0/16` | `192.168.0.0` – `192.168.255.255` | home routers, small office LANs |

Three other special blocks show up regularly in captures and in router output:

- `127.0.0.0/8` is **loopback**: it always points back to the host itself.
- `169.254.0.0/16` is **link-local** (RFC 3927): an address a host picks for itself when it cannot
  reach a server to hand one out.
- `100.64.0.0/10` is shared address space for carrier-grade Network Address Translation (NAT)
  inside Internet providers (RFC 6598). NAT, which `start-what-a-network-is` introduces, lets many
  devices share one address.

<details class="deeper"><summary>Going deeper: the other special-use blocks you'll meet</summary>

All the special blocks are listed in one registry (RFC 6890). Beyond the ones above, these turn up
often enough to recognise on sight:

| Block | What it is | Where you'll see it |
|---|---|---|
| `0.0.0.0/8` | "this network"; `0.0.0.0` alone means "no address yet" or "any address" | the source of a Dynamic Host Configuration Protocol (DHCP) request; a server listening on all interfaces |
| `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` | documentation only, never used on a real network (RFC 5737) | books, RFCs and the examples in `start-what-a-network-is` |
| `198.18.0.0/15` | network benchmarking (RFC 2544) | test equipment |
| `224.0.0.0/4` | multicast, one sender to a group (old class D) | routing protocols such as Open Shortest Path First (OSPF) use `224.0.0.5` |
| `240.0.0.0/4` | reserved (old class E); most systems refuse to use it | nowhere, normally |
| `255.255.255.255/32` | the **limited broadcast**: every host on this link, never routed | a host that doesn't know its own subnet yet |

The documentation blocks exist so that an example never points at somebody's real network: RFC 5737
says designated ranges "reduce the likelihood of conflicts and confusion". `192.0.2.0/24` has been
set aside since RFC 1166 (1990); RFC 5737 (2010) added the other two. Use the documentation blocks in
your own diagrams and runbooks.

</details>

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
  - caption: The laptop sends a request with source 192.168.1.10, a private RFC 1918 address. Internet routers never forward private addresses.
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

<details class="deeper"><summary>Going deeper: two kinds of broadcast, and the attack that retired one</summary>

The broadcast address of a subnet (`192.168.50.127` for `.64/26`) is called a **directed
broadcast**. In principle, a host anywhere could address a packet to it. The routers would carry it
to that subnet as a normal packet, and the last router would then broadcast it onto the LAN. The
**limited broadcast** `255.255.255.255` only ever reaches the sender's own link.

Directed broadcasts were abused in the late 1990s in the "Smurf" attack. The attacker sent ping
requests to a big LAN's directed broadcast address with the victim's address forged as the source.
Every host on that LAN answered the victim at once, so one small packet became one reply per
host. RFC 2644 (1999) changed the rule: routers must drop directed broadcasts by default. You'll
still find the setting on routers (on Cisco routers, `ip directed-broadcast`). Cisco has had it off
by default since its software release 12.0.

On a `/31`, RFC 3021 removes both special addresses. A link with exactly two ends has no use for a
broadcast: whatever one end sends can only be for the other. Both Linux and the routers in these
labs accept `/31` without complaint. Some older equipment does not, which is the main reason `/30`
links are still common.

</details>

```show
title: Network, broadcast and usable addresses on a /26
text: The subnet 192.168.50.64/26 runs from .64 to .127.
simplifies: Two hosts and the router stand in for up to 62 devices. ARP and replies are left out.
stage:
  nodes:
    sw: {at: [250, 130], kind: switch}
    h65: {at: [40, 40], kind: host, label: .65 first usable}
    h100: {at: [40, 220], kind: host, label: .100}
    r: {at: [460, 40], label: router .126}
    h70: {at: [460, 220], kind: host, label: .70}
  links: [sw-h65, sw-h100, sw-r, sw-h70]
tables:
  "192.168.50.64/26":
    columns: [address, host bits, use]
    rows:
      - [.64, "000000", network: not for a device]
      - [.65 to .126, mixed, "62 usable"]
      - [.127, "111111", broadcast: not for a device]
simulate:
  - caption: A host sends to .127, where every host bit is 1. That's the broadcast address, so every device on the subnet receives it.
    send:
      - {path: [h65, sw, h100], label: "dst .127", color: "#1c7ed6"}
      - {path: [h65, sw, r], label: "dst .127", color: "#1c7ed6"}
      - {path: [h65, sw, h70], label: "dst .127", color: "#1c7ed6"}
  - caption: .64, with every host bit 0, names the subnet itself, like a street name. Routing tables write the subnet as 192.168.50.64/26, so no device can use .64.
    ports: {sw:h65: {text: not .64, tone: warn}}
  - caption: That leaves .65 to .126 for devices, 64 − 2 = 62 of them. The router takes .126 here and each host one other.
    send: [{path: [h100, sw, r], label: "dst .126", color: "#e8590c"}]
```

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

Watch one `/24` become four `/26` subnets, each on its own router interface:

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

The byte-by-byte rule from the classes still works for every `255` and `0` byte. The one byte in
between, like the `192` in `255.255.255.192`, needs bits. Keep the address bits where the mask has
a `1`, and set the rest to `0` (for the network address) or `1` (for the broadcast). A computer does
exactly this, bit by bit, every time it decides whether an address is on its own network. The worked
examples below do it by hand, with the mask on the top row.

```quiz
question: "A router shows 10.1.1.5/28. A Windows PC on the same LAN should get which mask?"
choices:
  - text: "255.255.255.240"
    correct: true
    why: "/28 is 28 ones: three bytes of 255, then 11110000 in the last byte, which is 128 + 64 + 32 + 16 = 240."
  - text: "255.255.255.28"
    why: "The prefix length is a count of ones, not a byte value. 28 ones put four ones in the last byte."
  - text: "255.255.255.224"
    why: "That's /27, three ones in the last byte. A different mask on the PC would break traffic in one direction."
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

Here is Example 2 done the way a router does it, one step per move:

```show
title: The three moves on 172.16.4.200/27
text: The router on this LAN needs the subnet's network and broadcast addresses.
simplifies: Only the last byte is worked, because the first three are copied unchanged. Hosts are drawn as two.
stage:
  nodes:
    r: {at: [250, 40], label: "router .193"}
    sw: {at: [250, 150], kind: switch}
    h200: {at: [60, 230], kind: host, label: .200}
    h210: {at: [440, 230], kind: host, label: .210}
  links: [r-sw, sw-h200, sw-h210]
tables:
  "last byte of 172.16.4.200/27":
    columns: [move, network bits, host bits, value]
    rows: [[address 200, "110", "01000", 200]]
simulate:
  - caption: "Move 1: /27 puts the line 3 bits into the last byte. 200 is 110|01000."
    ports: {sw:r: {text: /27, tone: info}}
  - caption: "Move 2: keep the network bits, set the host bits to 0. 110|00000 = 192, so the network is 172.16.4.192."
    tables: {"last byte of 172.16.4.200/27": {set: [[network, "110", "00000", 192]]}}
  - caption: "Move 3: set the host bits to 1. 110|11111 = 223, so the broadcast is 172.16.4.223, and a packet sent there reaches both hosts."
    tables: {"last byte of 172.16.4.200/27": {set: [[broadcast, "110", "11111", 223]]}}
    send:
      - {path: [r, sw, h200], label: "dst .223", color: "#1c7ed6"}
      - {path: [r, sw, h210], label: "dst .223", color: "#1c7ed6"}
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

```show
title: Block sizes in your head
text: Which /27 subnet holds 172.16.4.200? Count in blocks of 32.
simplifies: The same answer as the binary method, without writing bits. Hosts are drawn as one per subnet.
stage:
  nodes:
    r: {at: [250, 130], label: router}
    s160: {at: [40, 130], kind: host, label: .160/27}
    s192: {at: [460, 130], kind: host, label: .192/27}
  links: [r-s160, r-s192]
tables:
  "/27 blocks":
    columns: [step, answer]
    rows: []
simulate:
  - caption: 32 − 27 = 5 host bits, and 2⁵ = 32. Every /27 subnet starts at a multiple of 32.
    tables: {"/27 blocks": {set: [[block size, 32]]}}
  - caption: "The starts are .0, .32, .64, .96, .128, .160, .192, .224. 200 lies between 192 and 224."
    tables: {"/27 blocks": {set: [[network, .192]]}}
  - caption: The broadcast is one below the next block, 223. So the router sends a packet for .200 out the interface for .192/27.
    tables: {"/27 blocks": {set: [[broadcast, .223]]}}
    send: [{from: r, to: s192, label: "dst .200", color: "#e8590c"}]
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

```show
title: Laying out VLSM subnets biggest first
text: Four groups share 192.168.50.0/24. Each gets the smallest block that fits, starting at a multiple of its own size.
simplifies: One router joins all four subnets, each drawn as one host or neighbour. Spare space at the end is left unused.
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

<details class="deeper"><summary>Going deeper: planning an address block the way operators do</summary>

The layout above is correct, but a real plan also has to survive the next five years. Engineers
add four habits on top of "biggest first":

- **Size for growth, not today.** A team of 50 today is 80 in two years. Changing a subnet's size
  later means re-addressing every device on it, so most plans round up one size (a /25 for 50).
- **Keep related subnets together and aligned.** If all of one site's subnets sit inside one
  aligned block (say `10.20.0.0/16`), the site can be announced to the rest of the network as a
  single summary route (next section). Scatter them and every router needs every route.
- **Reserve the ends.** Many teams always give the gateway the first usable address (`.1` or
  `.65`), and keep a few addresses at the top of each subnet for infrastructure, so anybody can
  guess the gateway from the subnet.
- **Carve links and loopbacks from their own block.** Router links (`/31` or `/30`) and router
  loopbacks (`/32`) come from a dedicated range, so they're easy to recognise in a routing table
  and easy to filter at the edge.

A worked check you can always do: list every subnet's start and end and confirm that each start
is a multiple of its block size and that no range overlaps another. Overlaps are the most common
planning mistake, and the routing labs show what a router does when two interfaces claim the same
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
**aggregation** or **supernetting**) does the exact reverse. It combines several neighbouring
subnets back into one shorter prefix, so routers don't have to store every small LAN separately.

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
`192.168.2.0/24` into a single `/23`. In the third byte, `1` (`00000001`) and `2` (`00000010`)
already differ at bit 23. The smallest single prefix that contains both is `192.168.0.0/22`. That
also sweeps in `.0` and `.3`. If those belong to another site, announcing that summary will pull
their traffic the wrong way.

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
    why: "Being neighbours isn't enough. A summary must start on a boundary of its own size."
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
gateway, instead of sending it straight back to A. The request arrives, but the reply takes the
wrong path (or gets dropped). A's ping (a small test message the other host should answer) simply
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
  addresses of the neighbouring `/24` are local. It sends ARP questions for them that nobody
  answers, so those destinations fail while everything else works.
  If the router answers ARP on behalf of the other subnet ("proxy ARP"), even that works by
  accident.

The lesson for troubleshooting: a wrong mask rarely breaks everything. It breaks *some*
destinations, sometimes in one direction only, and the first thing to compare is the mask on both
ends.

</details>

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
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): original classful IPv4 addressing (Classes A, B and C).
- [RFC 1122 §3.2.1.3](https://www.rfc-editor.org/rfc/rfc1122#section-3.2.1.3): reserved `0.0.0.0/8` and `127.0.0.0/8` loopback ranges.
- [RFC 1519](https://www.rfc-editor.org/rfc/rfc1519) & [RFC 4632](https://www.rfc-editor.org/rfc/rfc4632): Classless Inter-Domain Routing (CIDR) and route aggregation.
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): private IPv4 address blocks (`10/8`, `172.16/12`, `192.168/16`).
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): `/31` prefixes on IPv4 point-to-point links.
- [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927): `169.254.0.0/16` IPv4 link-local addresses.
- [RFC 6598](https://www.rfc-editor.org/rfc/rfc6598): `100.64.0.0/10` shared address space for carrier-grade NAT.
- [RFC 950](https://www.rfc-editor.org/rfc/rfc950): subnetting inside a classful network (history fold).
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890) and [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737): the special-purpose address registry and the documentation blocks.
- [RFC 2644](https://www.rfc-editor.org/rfc/rfc2644): routers drop directed broadcasts by default (broadcast fold).
- [CERT Advisory CA-1998-01, Smurf IP Denial-of-Service Attacks](https://www.sei.cmu.edu/documents/505/1998_019_001_496180.pdf) (in the SEI collection of 1998 CERT advisories): the attack and the advice to turn off directed broadcasts (broadcast fold).
- [Cisco, Configuring IPv4 Broadcast Packet Handling](https://www.cisco.com/en/US/docs/ios-xml/ios/ipapp/configuration/15-0s/iap-bph.html): `ip directed-broadcast` disabled by default from Cisco IOS 12.0 (broadcast fold).
- [RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.7.2): ICMP redirects sent by routers (wrong-mask fold).
- [RFC 2544, Appendix C](https://www.rfc-editor.org/rfc/rfc2544): `198.18.0.0/15` for benchmarking; [RFC 1166](https://www.rfc-editor.org/rfc/rfc1166): the original `192.0.2.0/24` test network (special blocks fold).
- [NRO, Free pool of IPv4 address space depleted (3 February 2011)](https://www.nro.net/ipv4-free-pool-depleted) and [RIPE NCC, The RIPE NCC has run out of IPv4 addresses (25 November 2019)](https://www.ripe.net/about-us/news/the-ripe-ncc-has-run-out-of-ipv4-addresses/): IPv4 run-out and the transfer market (history fold).
- [RFC 2328, Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.1): OSPF's `224.0.0.5` (AllSPFRouters) (special blocks fold).
