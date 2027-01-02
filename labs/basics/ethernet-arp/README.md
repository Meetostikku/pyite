# How a LAN delivers frames: Ethernet and ARP

## Introduction

**The problem.** An Internet Protocol (IP) address says where a packet is going across the whole
network, but it doesn't move bits along a cable. On a local area network (LAN), that is the job of
an Ethernet frame, addressed to the hardware address of the next interface. A host that knows only
its neighbor's IP address has to find that hardware address first, and it asks for it with the
Address Resolution Protocol (ARP).

**Where it came from.** Ethernet began at Xerox, at its Palo Alto Research Center. Robert Metcalfe and David Boggs designed
it in 1973, inspired by the Additive Links On-line Hawaii Area network (ALOHAnet): Metcalfe's memo
described a single piece of "ether", and the first version sent data at up to 2.94 megabits per
second (Mbit/s). The 10 Mbit/s specification of 1980 became the Institute of Electrical and Electronics Engineers (IEEE) 802.3-1985 standard ([IEEE
Spectrum](https://spectrum.ieee.org/ethernet-ieee-milestone)).

David Plummer wrote ARP in November 1982, in Request for Comments (RFC) 826, for the Digital Equipment Corporation (DEC),
Intel and Xerox 10 Mbit/s Ethernet ([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)). The reading `basics-reading-addressing-arp` tells why ARP asks instead of computing the
address.

**Where this lab fits.** The module's first lesson, `basics-primer`, listed finding the next hop's
hardware address as one of a host's jobs; this lab shows it on the wire. It follows
`basics-ipv4-addressing`, and `basics-ping-traceroute` comes next.

## Before you start

<!-- only: srl -->
- `basics-packets`: Media Access Control (MAC) and Internet Protocol (IP) addresses, reading a capture.
- `basics-ipv4-addressing`: prefixes, "near or far", and the gateway.
<!-- /only -->
<!-- only: frr -->
- `basics-packets-frr`: Media Access Control (MAC) and Internet Protocol (IP) addresses, reading a capture.
- `basics-ipv4-addressing-frr`: prefixes, "near or far", and the gateway.
<!-- /only -->

You'll capture on links and run commands on the PCs. Two tasks ask you to write an answer into a
file under `/root/answers/`, where the checks read it.

Every host also has an `eth0` with a `172.20.20.x` address. That's the lab's management network.
Ignore it: the lab's traffic all uses `eth1`.

## Scenario

A small office has one local area network (LAN): three PCs and a router, `r1`, all plugged into a
switch, `sw1`. Everything mostly works. But since `pc3` arrived last week, the person at `pc2`
says their computer "drops off" now and then.

You'll look at how frames really move across this LAN: what's in an Ethernet header, how a PC
finds the hardware address that goes in it (with the Address Resolution Protocol, ARP), and how
long it remembers the answer. Then you'll use
what you've learned to find out what `pc3` did to `pc2`, and fix it.

| Node | Role | Addresses |
|---|---|---|
| `pc1`, `pc2` | PCs | `192.168.10.11/24`, `192.168.10.12/24`, gateway `192.168.10.1` |
| `pc3` | the new PC, set up by copying `pc2`'s settings | should be `192.168.10.13/24` |
| `sw1` | a switch joining the four cables into one LAN | none needed |
<!-- only: srl -->
| `r1` | the gateway router (SR Linux) | e1-1 `192.168.10.1/24` |
<!-- /only -->
<!-- only: frr -->
| `r1` | the gateway router (FRR) | eth1 `192.168.10.1/24` |
<!-- /only -->

## Concepts for this lab

This lab is about the last step of delivery: getting a packet from one device to the next on the
same LAN. Four ideas carry it. Here is a short tour; each Part then shows one of them on the wire.
For the background alongside IPv4 subnetting, see `basics-reading-addressing-arp`.

### Frames carry packets across one link

An Internet Protocol version 4 (IPv4) address says where a packet is going in the whole network.
It doesn't move bits along a cable. On a LAN, that's the job of an **Ethernet frame**. The frame
wraps the packet and carries it from one network interface to another on the same wire.

Every frame starts with a 14-byte header. It holds three fields: the destination MAC address
(6 bytes), the source MAC address (6 bytes), and the **EtherType** (2 bytes). The EtherType says
what's inside, so the receiver knows which code to hand it to: `0x0800` for IPv4, `0x0806` for
ARP. At the end, a 4-byte **Frame Check Sequence (FCS)** lets the receiver spot bit errors. Part 1
reads these fields in a capture.

The standard for Ethernet is 802.3, from the Institute of Electrical and Electronics Engineers
(IEEE). The Introduction tells where it came from.

```figure
type: header
title: Ethernet II frame
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bytes: 6, about: "Hardware address of the next interface on this wire"}
  - {name: Source MAC, bytes: 6, about: "Hardware address of the interface sending the frame"}
  - {name: EtherType, bytes: 2, highlight: true, about: "Which protocol is inside: 0x0800 IPv4, 0x0806 ARP"}
  - {name: Payload, bytes: "46-1500", about: "The packet carried; padded to 46 bytes if shorter"}
  - {name: Frame Check Sequence, short: FCS, bytes: 4, about: "CRC-32 that lets the receiver detect bit errors"}
```

<!-- only: srl -->
A **MAC address** is 48 bits, written as six bytes in hexadecimal: `aa:c1:ab:d7:f6:9b`. The first
<!-- /only -->
<!-- only: frr -->
A **MAC address** is 48 bits, written as six bytes in hexadecimal: `aa:c1:ab:27:cb:f8`. The first
<!-- /only -->
three bytes usually name the hardware maker (Request for Comments (RFC) 9542 §2 notes that the IEEE Registration Authority
also assigns longer prefixes). The last three number one interface the maker built.

Two bits
in the first byte have special jobs: one says "one interface or a group", the other says "from the
maker's registered prefix or made up by software". One address is special: `ff:ff:ff:ff:ff:ff` is the
**broadcast** MAC, and every interface on the LAN accepts it.

This layout is set out in
RFC 9542, one of the Internet's standards documents. Part 1 decodes a MAC address bit by
bit.

<details class="deeper"><summary>Going deeper: the type field, the minimum frame and the two special bits</summary>

**Ethernet II.** The layout above is the Ethernet II frame, with a type field after the two
addresses. The Ethernet standard, 802.3, accepts it too. It tells the uses of that field apart by
value: `0x0600` or more means the field is an EtherType.

**The minimum frame.** Ethernet frames must be at least 64 bytes: a 14-byte header, at least 46
bytes of payload and the 4-byte FCS. Captures strip the FCS, so a short frame padded to the minimum
shows as 60 bytes.

**Reading a capture.** `tcpdump` prints each frame's header left to right as
`src-mac > dst-mac, ethertype ...`. So you can see at once whether a frame is unicast or broadcast,
and which protocol it carries.

**The two special bits** (RFC 9542 §2). Both are in the first byte:

| Bit | Name | `0` means | `1` means |
|---|---|---|---|
| bit 0, the least significant | Individual/Group | unicast, to one interface | multicast or broadcast |
| bit 1 | Universal/Local | globally unique, from the maker's registered prefix | locally administered: made up by software |

An address that software makes up, like a container's, is locally administered. RFC 9542 §6 notes
that a MAC address can be used to track a device, and points to randomization as a partial
mitigation.

</details>

### ARP: asking for the missing address

An application knows only the destination's IPv4 address. But the host can't build the Ethernet
header without the matching MAC. ARP finds it, by asking the LAN (RFC 826):

1. The host **broadcasts** an ARP Request to `ff:ff:ff:ff:ff:ff`: "who has 192.168.10.1? tell
   192.168.10.11". The switch floods it out of every port except the one it came in on.
2. Every host reads the question. Only the owner answers, with a **unicast** ARP Reply sent
   straight to the asker's MAC.
3. Two things are learned along the way. The switch learns which port the asker is on, from the
   request's source MAC, so the reply goes out of that port only. And the target stores the
   asker's addresses from the request, so it doesn't have to ask back.

ARP rides directly inside Ethernet, with EtherType `0x0806` and no IP header. For IPv4 over
Ethernet, every ARP message is 28 bytes and carries the same fields. `OPER` says whether it's a
question or an answer. `TPA` is the address being asked about.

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

Parts 1 and 2 capture this exchange and follow it through the switch.

Why does every ARP message for IPv4 on Ethernet spend 6 bytes saying "Ethernet" and "IPv4" and
giving their lengths? ARP was written for Ethernet, but generalized so that other protocols and other hardware could use
the same format ([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)). The two type fields say which
pair of address kinds is being resolved. The two length fields are, in theory,
redundant, since the types already imply the lengths. They were kept for optional consistency
checking, and for network monitoring and debugging.

### The ARP cache: remembering, then checking again

Asking before every frame would be slow and noisy. So hosts keep the answers in an **ARP cache**.
But the answers can't be kept forever. A PC might be replaced, or its address given to another
one, and traffic would keep going to a MAC that's gone. So entries age out: RFC 1122 §2.3.2.1 requires a way to flush out-of-date entries.

On Linux, the cache is `ip neigh`, and each entry has a state. In short: a fresh answer is
`REACHABLE` for about 30 seconds. Then it goes `STALE`: still used, but due for a check. The check
asks the cached MAC directly, not the whole LAN. If nobody answers, the entry is `FAILED`, and the
next packet starts again with a broadcast. Part 3 walks through each state.

A static entry, `PERMANENT` on Linux, never ages and is never checked. It even survives a cache
flush. That protects against fake replies, but someone has to update it by hand if the hardware
changes.

<!-- only: srl -->
Routers can keep dynamic entries much longer than hosts. SR Linux keeps them for 14400 seconds (four
hours) by default (`timeout 14400`; Nokia documents the 4-hour default), and `show arpnd arp-entries` lists them.
<!-- /only -->
<!-- only: frr -->
Some routers keep dynamic entries much longer than hosts: Cisco Internetwork Operating System (IOS) and Nokia SR Linux keep
them for four hours (14400 seconds) by default ([Cisco](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html), [Nokia](https://documentation.nokia.com/srlinux/25-3/books/interfaces/ipv4-arp-ipv6-nd.html)). `r1` runs FRR, which leaves ARP to the Linux
kernel. So its entries go through the same states and timers as the PCs'.
<!-- /only -->

<details class="deeper"><summary>Going deeper: every Linux neighbor state</summary>

Linux runs the cache with **Neighbor Unreachability Detection (NUD)**. Each entry moves through
these states:

| State | Means |
|---|---|
| `INCOMPLETE` | a Request is out; waiting for the Reply |
| `REACHABLE` | confirmed; lasts a random 15–45 s, around `base_reachable_time_ms` (30 s) |
| `STALE` | still usable, waiting to be checked |
| `DELAY` | used again; a 5 s grace period, waiting for the layer above to confirm the neighbor |
| `PROBE` | up to 3 unicast ARP Requests, sent straight to the cached MAC |
| `FAILED` | dropped; the next packet broadcasts again |
| `PERMANENT` | a static entry: never ages, never probed |

```mermaid
stateDiagram-v2
  [*] --> INCOMPLETE: ARP Request sent
  [*] --> PERMANENT: static entry added
  INCOMPLETE --> REACHABLE: ARP Reply received
  INCOMPLETE --> FAILED: retries exhausted
  REACHABLE --> STALE: reachable time expires
  STALE --> DELAY: packet sent using entry
  DELAY --> REACHABLE: upper layer confirms
  DELAY --> PROBE: 5 s, no confirmation
  PROBE --> REACHABLE: unicast ARP Reply
  PROBE --> FAILED: no answer after probes
```

</details>

### Two hosts, one address

ARP has no authentication: a host believes any reply it gets. So if two hosts share an IPv4
address, both answer every ARP Request. Their neighbors flip back and forth between the two MACs.

RFC 5227 defines two special broadcasts to find and fix such a conflict:

| Message | How it's built | Job |
|---|---|---|
| **ARP Probe** (`arping -D`) | a Request with `SPA = 0.0.0.0` | asks "is anyone using this address?" without changing what other hosts have cached |
| **ARP Announcement** (`arping -U`) | a Gratuitous ARP Request with `SPA = TPA` | tells every host on the LAN to update its cache with the true owner's MAC |

Part 4 finds a conflict like this and uses both messages.

## Part 1 — MAC addresses and the Ethernet header

### The idea

**Network interfaces first.** A device doesn't join a network as a whole: it joins through a
**network interface**, the piece of hardware where the network connects. It's the socket you plug
an Ethernet cable into, or the Wi-Fi chip inside a laptop or phone. Think of an interface as a
door: a house can have several, and each one opens onto a different street.

| Device | Its interfaces |
|---|---|
| a laptop | usually two: Ethernet and Wi-Fi |
| a phone | Wi-Fi (plus the mobile network) |
<!-- only: srl -->
| a router | one per cable, often many; `r1` here uses `e1-1` |
<!-- /only -->
<!-- only: frr -->
| a router | one per cable, often many; `r1` here uses `eth1` |
<!-- /only -->
| this lab's PCs | `eth1` for the lab (and `eth0` for management, which you ignore) |

Every interface has its own **MAC address**. So a laptop with Ethernet and Wi-Fi has two MAC
addresses, and a router with ten cables has ten. When you run a command "on `eth1`", you're
talking about one interface.

**Frames.** On a LAN, data travels in **frames**, sent from one interface to another. A frame is
like a parcel handed between neighbors on one street: it only needs to say who it's for, who it's
from, and what's inside. That's exactly the **Ethernet header**, 14 bytes at the front of every
frame:

```mermaid
block-beta
  columns 3
  D["Destination MAC<br/>6 bytes"] S["Source MAC<br/>6 bytes"] T["EtherType<br/>2 bytes"]
  H["header: 14 bytes"]:3
```

| Field | Question it answers | Example |
|---|---|---|
<!-- only: srl -->
| Destination MAC | which interface on this LAN should take it? | `1a:ad:03:ff:00:01` |
| Source MAC | which interface sent it? | `aa:c1:ab:d7:f6:9b` |
<!-- /only -->
<!-- only: frr -->
| Destination MAC | which interface on this LAN should take it? | `aa:c1:ab:a9:46:33` |
| Source MAC | which interface sent it? | `aa:c1:ab:27:cb:f8` |
<!-- /only -->
| EtherType | what's inside, so the receiver knows who to hand it to? | `0x0800` IPv4, `0x0806` ARP |

**What's in a MAC address.** A MAC address is 48 bits, written as 6 bytes in hexadecimal (each
byte is two digits from `0`–`9` and `a`–`f`). It has two halves:

<!-- only: srl -->
```mermaid
block-beta
  columns 2
  A["aa:c1:ab"] B["d7:f6:9b"]
  M["OUI: the maker"] S["serial number"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
block-beta
  columns 2
  A["aa:c1:ab"] B["27:cb:f8"]
  M["OUI: the maker"] S["serial number"]
```
<!-- /only -->

The first three bytes are the **Organizationally Unique Identifier (OUI)**: a prefix the Institute
of Electrical and Electronics Engineers (IEEE), the body that looks after the Ethernet standards,
sells to each hardware maker. The maker then numbers the last three bytes itself, one value per
interface it builds, never repeating. It's like a car's registration plate where the first part
says which region issued it: the prefix is unique, so the whole address is too.

That makes an OUI a clue. The IEEE publishes the list of who owns which prefix, so if a capture
shows a MAC you don't recognize, looking up its first three bytes tells you who made the hardware:
a printer brand, a phone maker, a virtual machine product.

Two bits in the first byte have special jobs:

| Bit (of the first byte) | 0 means | 1 means |
|---|---|---|
| lowest bit | one interface (**unicast**) | a group of interfaces (**multicast**, or broadcast) |
| second-lowest bit | from a maker's OUI | made up by software (**locally administered**) |

<!-- only: srl -->
Take `aa:c1:ab:d7:f6:9b`. The first byte `aa` is `10101010` in binary. The lowest bit is `0`, so it
<!-- /only -->
<!-- only: frr -->
Take `aa:c1:ab:27:cb:f8`. The first byte `aa` is `10101010` in binary. The lowest bit is `0`, so it
<!-- /only -->
names one interface. The next bit is `1`, so it's locally administered: no maker's OUI, software
chose it. That's right: this lab's PCs are containers, and the lab software made up their
addresses. Some phones can make up a MAC for each Wi-Fi network they join, which makes them
harder to track from place to place (RFC 9542 §6).

### See it

Look at `pc1`'s own MAC:

```bash on:pc1
ip -br link show eth1
```

<!-- only: srl -->
```text
eth1@if2892      UP             aa:c1:ab:d7:f6:9b <BROADCAST,MULTICAST,UP,LOWER_UP>
```
<!-- /only -->
<!-- only: frr -->
```text
eth1@if21731     UP             aa:c1:ab:27:cb:f8 <BROADCAST,MULTICAST,UP,LOWER_UP>
```
<!-- /only -->

Read the columns left to right:

| Column | Means |
|---|---|
<!-- only: srl -->
| `eth1@if2892` | the interface name, and the index of the other end of its virtual cable (`@if…`) |
<!-- /only -->
<!-- only: frr -->
| `eth1@if21731` | the interface name, and the index of the other end of its virtual cable (`@if…`) |
<!-- /only -->
| `UP` | the interface is working |
<!-- only: srl -->
| `aa:c1:ab:d7:f6:9b` | its MAC address |
<!-- /only -->
<!-- only: frr -->
| `aa:c1:ab:27:cb:f8` | its MAC address |
<!-- /only -->
| `<BROADCAST,MULTICAST,UP,LOWER_UP>` | flags: it can send broadcast and multicast, it's switched on (`UP`), and its cable has a signal (`LOWER_UP`) |

Your MAC will differ: the lab picks new ones each time it starts.

**Predict:** `pc1` knows `r1` only as `192.168.10.1`. Before it can send `r1` anything, what's the
one field of the Ethernet header it can't fill in yet?

Open **Capture** on the `pc1`–`sw1` link and type `arp or icmp` in the filter box. Then make
`pc1` forget what it knows and ping `r1`:

```bash on:pc1
ip neigh flush dev eth1
ping -c2 192.168.10.1
```

**Task 1.** Find `r1`'s MAC address in the capture and write it into `/root/answers/r1-mac` on `pc1`:

```bash on:pc1
echo <r1's MAC> > /root/answers/r1-mac
```

### What happened

The capture shows four kinds of frame:

<!-- only: srl -->
```text
aa:c1:ab:d7:f6:9b > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806): Request who-has 192.168.10.1 tell 192.168.10.11
1a:ad:03:ff:00:01 > aa:c1:ab:d7:f6:9b, ethertype ARP (0x0806): Reply 192.168.10.1 is-at 1a:ad:03:ff:00:01
aa:c1:ab:d7:f6:9b > 1a:ad:03:ff:00:01, ethertype IPv4 (0x0800): 192.168.10.11 > 192.168.10.1: ICMP echo request
1a:ad:03:ff:00:01 > aa:c1:ab:d7:f6:9b, ethertype IPv4 (0x0800): 192.168.10.1 > 192.168.10.11: ICMP echo reply
```
<!-- /only -->
<!-- only: frr -->
```text
aa:c1:ab:27:cb:f8 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.11, length 28
aa:c1:ab:a9:46:33 > aa:c1:ab:27:cb:f8, ethertype ARP (0x0806), length 42: Reply 192.168.10.1 is-at aa:c1:ab:a9:46:33, length 28
aa:c1:ab:27:cb:f8 > aa:c1:ab:a9:46:33, ethertype IPv4 (0x0800), length 98: 192.168.10.11 > 192.168.10.1: ICMP echo request, id 2447, seq 1, length 64
aa:c1:ab:a9:46:33 > aa:c1:ab:27:cb:f8, ethertype IPv4 (0x0800), length 98: 192.168.10.1 > 192.168.10.11: ICMP echo reply, id 2447, seq 1, length 64
```
<!-- /only -->

<!-- only: srl -->
Read each line left to right as the header: source MAC `>` destination MAC, then the EtherType.
<!-- /only -->
<!-- only: frr -->
Read each line left to right as the header: source MAC `>` destination MAC, then the EtherType and
the frame's length in bytes.
<!-- /only -->
The missing field was the destination MAC. `pc1` couldn't send the ping until it had asked, and
the first two frames are that question and its answer. They carry a different EtherType,
`0x0806`, because what's inside isn't an IP packet: it's an ARP message.
The pings that follow use `0x0800`, IPv4, and carry Internet Control Message Protocol (ICMP) echo
messages.

<!-- only: srl -->
`r1`'s MAC, `1a:ad:03:…`, starts with `1a` = `00011010`: unicast, and locally administered too.
<!-- /only -->
<!-- only: frr -->
`r1`'s MAC, `aa:c1:ab:a9:46:33`, starts with `aa` too: unicast, and locally administered. `r1`
is a container like the PCs, and the lab software made up its addresses the same way. A real
router's interfaces carry its maker's OUI.
<!-- /only -->

<!-- only: srl -->
```show
title: The four frames of Task 1, header by header
text: pc1 has flushed its ARP cache and pings r1. Each step adds one frame's Ethernet header to the table.
simplifies: The ARP request is flooded to pc2 and pc3 too (Part 2); here only the copy that reaches r1 is drawn.
tables:
  "Ethernet headers on the pc1–sw1 link":
    columns: [frame, src MAC, dst MAC, EtherType]
    rows: []
simulate:
  - caption: "pc1 can fill in its source MAC and the EtherType, but not r1's MAC. So it first sends an ARP request to the broadcast address, EtherType 0x0806."
    send: [{path: [pc1, sw1, r1], label: "ARP who has .1?", color: "#1c7ed6"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[1 ARP request, "aa:c1:…:9b (pc1)", "ff:ff:ff:ff:ff:ff", "0x0806"]]}}
  - caption: r1 answers with a unicast ARP reply. Its source MAC is the address pc1 was missing.
    send: [{path: [r1, sw1, pc1], label: ".1 is at 1a:ad:…", color: "#2b8a3e"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[2 ARP reply, "1a:ad:…:01 (r1)", "aa:c1:…:9b", "0x0806"]]}}
  - caption: Now the echo request can go, with r1's MAC as destination and EtherType 0x0800 because an IPv4 packet is inside.
    send: [{path: [pc1, sw1, r1], label: ICMP echo request, color: "#e8590c"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[3 echo request, "aa:c1:…:9b", "1a:ad:…:01", "0x0800"]]}}
  - caption: r1's echo reply needs no ARP of its own; it learned pc1's MAC from the request.
    send: [{path: [r1, sw1, pc1], label: ICMP echo reply, color: "#c2255c"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[4 echo reply, "1a:ad:…:01", "aa:c1:…:9b", "0x0800"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The four frames of Task 1, header by header
text: pc1 has flushed its ARP cache and pings r1. Each step adds one frame's Ethernet header to the table.
simplifies: The ARP request is flooded to pc2 and pc3 too (Part 2); here only the copy that reaches r1 is drawn.
tables:
  "Ethernet headers on the pc1–sw1 link":
    columns: [frame, src MAC, dst MAC, EtherType]
    rows: []
simulate:
  - caption: "pc1 can fill in its source MAC and the EtherType, but not r1's MAC. So it first sends an ARP request to the broadcast address, EtherType 0x0806."
    send: [{path: [pc1, sw1, r1], label: "ARP who has .1?", color: "#1c7ed6"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[1 ARP request, "aa:c1:ab:27:… (pc1)", "ff:ff:ff:ff:ff:ff", "0x0806"]]}}
  - caption: r1 answers with a unicast ARP reply. Its source MAC is the address pc1 was missing.
    send: [{path: [r1, sw1, pc1], label: ".1 is at aa:c1:ab:a9:…", color: "#2b8a3e"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[2 ARP reply, "aa:c1:ab:a9:… (r1)", "aa:c1:ab:27:…", "0x0806"]]}}
  - caption: Now the echo request can go, with r1's MAC as destination and EtherType 0x0800 because an IPv4 packet is inside.
    send: [{path: [pc1, sw1, r1], label: ICMP echo request, color: "#e8590c"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[3 echo request, "aa:c1:ab:27:…", "aa:c1:ab:a9:…", "0x0800"]]}}
  - caption: r1's echo reply needs no ARP of its own; it learned pc1's MAC from the request.
    send: [{path: [r1, sw1, pc1], label: ICMP echo reply, color: "#c2255c"}]
    tables: {"Ethernet headers on the pc1–sw1 link": {set: [[4 echo reply, "aa:c1:ab:a9:…", "aa:c1:ab:27:…", "0x0800"]]}}
```
<!-- /only -->

```quiz
question: "Why do the first two frames of Task 1's capture carry EtherType 0x0806 and the pings 0x0800?"
choices:
  - text: "The first two carry ARP messages, the pings carry IPv4 packets; EtherType names what's inside the frame"
    correct: true
    why: "The receiver reads the EtherType to know which code to hand the payload to: ARP for 0x0806, IPv4 for 0x0800."
  - text: "0x0806 means broadcast and 0x0800 means unicast"
    why: "Broadcast or unicast is decided by the destination MAC. The ARP reply is unicast and still 0x0806."
  - text: "r1 uses a different EtherType from pc1"
    why: "Both directions of each exchange use the same EtherType; it depends on the content, not the sender."
```

```quiz
question: "A capture shows a MAC starting 3c:22:fb. What can you tell from its first byte, 0x3c = 00111100?"
choices:
  - text: "Unicast, and from a maker's OUI (globally unique)"
    correct: true
    why: "The lowest bit is 0 (one interface) and the second-lowest is 0 (not locally administered), so it's a globally unique address whose OUI you can look up."
  - text: "Multicast"
    why: "Multicast needs the lowest bit set, as in 0x01 or 0x33."
  - text: "Locally administered, made up by software"
    why: "That needs the second-lowest bit set, as in 0xaa or 0x1a."
```

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: why the reply is "length 60"</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: why the ARP frames are "length 42"</summary>
<!-- /only -->

<!-- only: srl -->
Turn on **Every layer** and you'll see the request is 42 bytes (14 of header + 28 of ARP) but the
reply is 60. Ethernet frames have a minimum size of 64 bytes, including a 4-byte checksum at the end
that the capture doesn't show. `r1` pads short frames with zeros to reach it. `pc1`'s request was not padded: the capture shows it at 42 bytes.
<!-- /only -->
<!-- only: frr -->
Both ARP frames are 42 bytes: 14 of header + 28 of ARP. That's shorter than Ethernet allows: a frame
on a real cable must be at least 64 bytes, including a 4-byte checksum at the end that the capture
doesn't show. Frames padded to the minimum would show as length 60 in a capture. Here, neither `pc1` nor `r1`
padded its ARP frames, so they stay at 42.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: the ARP request, byte by byte</summary>

The whole 42-byte frame `pc1` sent in Task 1 fits on four lines. Here it is laid out by hand from the
fields in the capture, 14 bytes of Ethernet header and then the 28-byte ARP message:

<!-- only: srl -->
```text
ff ff ff ff ff ff  aa c1 ab d7 f6 9b  08 06    dst MAC (broadcast), src MAC, EtherType ARP
00 01  08 00  06  04  00 01                         HTYPE 1, PTYPE IPv4, HLEN 6, PLEN 4, OPER 1 = Request
aa c1 ab d7 f6 9b  c0 a8 0a 0b                       SHA = pc1's MAC, SPA = 192.168.10.11
00 00 00 00 00 00  c0 a8 0a 01                       THA = unknown, TPA = 192.168.10.1
```
<!-- /only -->
<!-- only: frr -->
```text
ff ff ff ff ff ff  aa c1 ab 27 cb f8  08 06    dst MAC (broadcast), src MAC, EtherType ARP
00 01  08 00  06  04  00 01                         HTYPE 1, PTYPE IPv4, HLEN 6, PLEN 4, OPER 1 = Request
aa c1 ab 27 cb f8  c0 a8 0a 0b                       SHA = pc1's MAC, SPA = 192.168.10.11
00 00 00 00 00 00  c0 a8 0a 01                       THA = unknown, TPA = 192.168.10.1
```
<!-- /only -->

Each IPv4 byte is one decimal part of the address in hex: `c0` is 192, `a8` is 168, `0a` is 10. The
Linux kernel leaves the Target Hardware Address all zeros in a request, because that's the field it
is asking about; a receiver doesn't use that field in a request.

A receiver works through the message in order. It checks the EtherType (`0x0806`), then that
`HTYPE`/`PTYPE` are types it speaks, then updates any entry it already holds for the sender, and only
then looks at `TPA` to decide whether the question is for it. That order is why even hosts that don't
answer can refresh an old entry from a request they overhear. `basics-reading-addressing-arp` walks
through RFC 826's full reception algorithm.

</details>

## Part 2 — Broadcast and unicast: one question, one answer

### The idea

`pc1` needed `r1`'s MAC but had no idea which interface was `r1`'s. So it asked everyone. A frame sent
to `ff:ff:ff:ff:ff:ff`, the **broadcast** address, is delivered to every interface on the LAN. It's like
standing in an office and calling out "whose is the blue car?". Everyone hears; only the owner
answers, and they walk over to you rather than shouting back.

ARP works the same way (RFC 826):

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant P1 as pc1
  participant SW as sw1
  participant R as r1
  P1->>SW: who has .1? tell .11
  Note over SW: broadcast: out of every port
  SW->>R: who has .1? tell .11
  R->>P1: .1 is at 1a:ad:… (unicast)
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant P1 as pc1
  participant SW as sw1
  participant R as r1
  P1->>SW: who has .1? tell .11
  Note over SW: broadcast: out of every port
  SW->>R: who has .1? tell .11
  R->>P1: .1 is at a9:46:… (unicast)
```
<!-- /only -->

The request carries both of `pc1`'s addresses, its IP and its MAC. So `r1` learns how to reach
`pc1` from the question itself, and doesn't need to ask back.

How does the reply find its way only to `pc1`? The switch keeps a table of which MAC it last saw
<!-- only: srl -->
on which port. The broadcast request just taught it that `aa:c1:…` lives on port 1. So when the
reply arrives, addressed to `aa:c1:…`, the switch sends it out of port 1 only. (`switching-mac-learning`
<!-- /only -->
<!-- only: frr -->
on which port. The broadcast request just taught it that `pc1`'s MAC, `aa:c1:ab:27:cb:f8`, lives
on port 1. So when the reply arrives, addressed to that MAC, the switch sends it out of port 1 only. (`switching-mac-learning`
<!-- /only -->
is all about that table.)

<!-- only: srl -->
```show
title: Who hears the ARP?
text: The request is flooded to every PC. The reply goes to pc1 alone. Live shows ARP on pc3's link.
live: {link: "pc3:eth1", filter: "arp", label: "ARP", color: "#1c7ed6"}
simulate:
  - caption: "pc1 needs its gateway's MAC, so it sends an ARP request for 192.168.10.1 to the broadcast MAC ff:ff:ff:ff:ff:ff."
    send:
      - from: pc1
        to: sw1
        label: "who has .1?"
        color: "#1c7ed6"
        pdu: {proto: ARP Request, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.11, Sender MAC: "pc1's MAC (aa:c1:…)", Target IP: 192.168.10.1}
        tag: [Destination MAC, Target IP]
  - caption: "sw1 floods the broadcast out of every other port. pc2 and pc3 hear it too, which is why a capture on pc3's link shows the request. Only r1 owns .1, so only r1 will answer. sw1 has also learned that pc1's MAC is behind its port eth1."
    send:
      - {from: sw1, to: pc2, label: "who has .1?", color: "#1c7ed6"}
      - {from: sw1, to: pc3, label: "who has .1?", color: "#1c7ed6"}
      - {from: sw1, to: r1, label: "who has .1?", color: "#1c7ed6"}
    ports: {sw1:eth1: {text: "pc1 learned", tone: info}}
  - caption: "r1 answers with a unicast reply addressed to pc1's MAC. sw1 knows that MAC is behind eth1, so the reply leaves that port only, and pc3 never sees it."
    send:
      - path: [r1, sw1, pc1]
        label: ".1 is at 1a:ad:…"
        color: "#2b8a3e"
        pdu: {proto: ARP Reply, Destination MAC: pc1's MAC, Sender IP: 192.168.10.1, Sender MAC: "r1's MAC (1a:ad:03:…)", Target IP: 192.168.10.11}
        tag: [Sender IP, Sender MAC]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Who hears the ARP?
text: The request is flooded to every PC. The reply goes to pc1 alone. Live shows ARP on pc3's link.
live: {link: "pc3:eth1", filter: "arp", label: "ARP", color: "#1c7ed6"}
simulate:
  - caption: "pc1 needs its gateway's MAC, so it sends an ARP request for 192.168.10.1 to the broadcast MAC ff:ff:ff:ff:ff:ff."
    send:
      - from: pc1
        to: sw1
        label: "who has .1?"
        color: "#1c7ed6"
        pdu: {proto: ARP Request, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.11, Sender MAC: aa:c1:ab:27:cb:f8, Target IP: 192.168.10.1}
        tag: [Destination MAC, Target IP]
  - caption: "sw1 floods the broadcast out of every other port. pc2 and pc3 hear it too, which is why a capture on pc3's link shows the request. Only r1 owns .1, so only r1 will answer. sw1 has also learned that pc1's MAC is behind its port eth1."
    send:
      - {from: sw1, to: pc2, label: "who has .1?", color: "#1c7ed6"}
      - {from: sw1, to: pc3, label: "who has .1?", color: "#1c7ed6"}
      - {from: sw1, to: r1, label: "who has .1?", color: "#1c7ed6"}
    ports: {sw1:eth1: {text: "pc1 learned", tone: info}}
  - caption: "r1 answers with a unicast reply addressed to pc1's MAC. sw1 knows that MAC is behind eth1, so the reply leaves that port only, and pc3 never sees it."
    send:
      - path: [r1, sw1, pc1]
        label: ".1 is at a9:46:…"
        color: "#2b8a3e"
        pdu: {proto: ARP Reply, Destination MAC: pc1's MAC, Sender IP: 192.168.10.1, Sender MAC: "aa:c1:ab:a9:46:33", Target IP: 192.168.10.11}
        tag: [Sender IP, Sender MAC]
```
<!-- /only -->

**Predict:** you capture on `pc3`'s link while `pc1` asks for `r1` again. Will `pc3` see the
request, the reply, both, or neither? What about the pings after them?

Move **Capture** to the `pc3`–`sw1` link (filter `arp or icmp`), then run **pc1 forgets r1, then
pings it** from the **Tests** panel.

**Task 2.** Write what reached `pc3`, `request`, `reply` or `both`, into `/root/answers/heard` on
`pc3`:

```bash on:pc3
echo <request, reply or both> > /root/answers/heard
```

### What happened

`pc3` saw exactly one frame, the request:

<!-- only: srl -->
```text
aa:c1:ab:d7:f6:9b > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806): Request who-has 192.168.10.1 tell 192.168.10.11
```
<!-- /only -->
<!-- only: frr -->
```text
aa:c1:ab:27:cb:f8 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.11, length 28
```
<!-- /only -->

The broadcast went everywhere, because a broadcast is addressed to everyone. The reply and the
pings were **unicast**, addressed to one MAC, and the switch already knew where both those MACs
were. So `pc3` never saw them. Every PC on a LAN hears every ARP request, which is one reason very
large LANs get noisy.

<!-- only: srl -->
```show
title: Why pc3 heard only the request
text: Follow sw1's MAC table while pc1 asks for r1 again. Watch which ports each frame leaves.
simplifies: sw1's MAC table starts empty here, as just after the lab starts; the reply and pings are one frame each.
tables:
  "sw1: MAC table":
    columns: [MAC, port]
    rows: []
simulate:
  - caption: pc1's broadcast request arrives on sw1's eth1. sw1 learns pc1's MAC on eth1, then floods the broadcast out every other port, so pc2, pc3 and r1 all get a copy.
    send:
      - {path: [pc1, sw1, pc2], label: "who has .1?", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "who has .1?", color: "#1c7ed6"}
      - {path: [pc1, sw1, r1], label: "who has .1?", color: "#1c7ed6"}
    tables: {"sw1: MAC table": {set: [["aa:c1:…:9b (pc1)", eth1]]}}
    ports: {pc3:eth1: {text: heard request, tone: info}}
  - caption: r1's unicast reply arrives on eth4. sw1 learns r1's MAC there, and already knows pc1 is on eth1, so the reply leaves eth1 only.
    send: [{path: [r1, sw1, pc1], label: ".1 is at 1a:ad:…", color: "#2b8a3e"}]
    tables: {"sw1: MAC table": {set: [["1a:ad:…:01 (r1)", eth4]]}}
  - caption: The pings are unicast between two known MACs, so they also never reach pc3's port.
    send:
      - {path: [pc1, sw1, r1], label: echo request, color: "#e8590c"}
      - {path: [r1, sw1, pc1], label: echo reply, color: "#c2255c", at: 1.4}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Why pc3 heard only the request
text: Follow sw1's MAC table while pc1 asks for r1 again. Watch which ports each frame leaves.
simplifies: sw1's MAC table starts empty here, as just after the lab starts; the reply and pings are one frame each.
tables:
  "sw1: MAC table":
    columns: [MAC, port]
    rows: []
simulate:
  - caption: pc1's broadcast request arrives on sw1's eth1. sw1 learns pc1's MAC on eth1, then floods the broadcast out every other port, so pc2, pc3 and r1 all get a copy.
    send:
      - {path: [pc1, sw1, pc2], label: "who has .1?", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "who has .1?", color: "#1c7ed6"}
      - {path: [pc1, sw1, r1], label: "who has .1?", color: "#1c7ed6"}
    tables: {"sw1: MAC table": {set: [["aa:c1:ab:27:… (pc1)", eth1]]}}
    ports: {pc3:eth1: {text: heard request, tone: info}}
  - caption: r1's unicast reply arrives on eth4. sw1 learns r1's MAC there, and already knows pc1 is on eth1, so the reply leaves eth1 only.
    send: [{path: [r1, sw1, pc1], label: ".1 is at aa:c1:ab:a9:…", color: "#2b8a3e"}]
    tables: {"sw1: MAC table": {set: [["aa:c1:ab:a9:… (r1)", eth4]]}}
  - caption: The pings are unicast between two known MACs, so they also never reach pc3's port.
    send:
      - {path: [pc1, sw1, r1], label: echo request, color: "#e8590c"}
      - {path: [r1, sw1, pc1], label: echo reply, color: "#c2255c", at: 1.4}
```
<!-- /only -->

```quiz
question: "pc2 pings pc1 while you capture on pc3's link. Assuming sw1 already knows both MACs, what does pc3 see?"
choices:
  - text: "Possibly pc2's ARP request for pc1, but none of the pings"
    correct: true
    why: "ARP requests are broadcast and reach every port. The pings are unicast between MACs sw1 knows, so they leave only the right ports."
  - text: "All the pings, because every PC hears everything on a LAN"
    why: "That was true of old hubs. A switch sends unicast frames only out the port where the destination lives."
  - text: "Nothing at all"
    why: "If pc2 has no cache entry for pc1, its broadcast request reaches pc3 too."
```

## Part 3 — The ARP cache and how it ages

### The idea

Asking before every single frame would be slow and noisy. So each host keeps the answers in an
**ARP cache** (Linux calls it the neighbor table). But it can't keep them forever: a PC could be
swapped, or an address handed to someone else. So entries age, and a host checks an old one again
before trusting it.

A Linux host gives each entry a state:

```mermaid
stateDiagram-v2
  [*] --> REACHABLE: reply heard
  REACHABLE --> STALE: about 30 s, unconfirmed
  STALE --> DELAY: used again
  DELAY --> PROBE: 5 s, still unconfirmed
  PROBE --> REACHABLE: unicast ARP answered
  PROBE --> FAILED: no answer
```

| State | Means | What the host does |
|---|---|---|
| `REACHABLE` | confirmed recently; the state lasts 15–45 s, picked at random around 30 s | uses it |
| `STALE` | not confirmed lately | still uses it, but plans to check |
| `DELAY`, `PROBE` | being checked | sends ARP straight to the cached MAC (unicast), not to everyone |
| `FAILED` | nobody answered | gives up on that MAC; the next packet starts with a broadcast again |

That unicast check is polite: it asks the one interface the host already believes in, rather than
waking up the whole LAN.

<!-- only: srl -->
A router can keep answers much longer. `r1` (SR Linux) keeps each one for 14400 seconds, four hours, its default.
<!-- /only -->
<!-- only: frr -->
`r1` runs FRR on Linux, and FRR leaves ARP to the Linux kernel, so `r1`'s cache works exactly
like the PCs': the same states and the same timers. Some routers keep answers much longer: Cisco IOS
and Nokia SR Linux keep each one for four hours (14400 seconds) by default.
<!-- /only -->

### See it

```bash on:pc1
ip neigh show dev eth1
```

<!-- only: srl -->
```text
192.168.10.1 lladdr 1a:ad:03:ff:00:01 REACHABLE
```
<!-- /only -->
<!-- only: frr -->
```text
192.168.10.1 lladdr aa:c1:ab:a9:46:33 REACHABLE
```
<!-- /only -->

Run it again after a minute and the same entry says `STALE`. Then ping `r1` once and look again
straight away: it says `DELAY`, and a few seconds later it's `REACHABLE` again.

<!-- only: srl -->
```show
title: pc1's entry for r1 aging, one look every few seconds
text: "One real run: pc1 pings r1 once, then ip -s neigh shows the entry every 3 seconds; then one more ping."
simplifies: "From a run of this lab; a handful of the 3-second looks are shown. used a/b/c: seconds since used / confirmed / updated."
scene: {type: terminal, host: "root@pc1", prompt: "#", from: "basics-ethernet-arp: ip -s neigh (iproute2 6.9.0) on pc1, every 3 s"}
simulate:
  - caption: "Straight after the ping the entry is REACHABLE: r1's reply has just confirmed it. pc1's base_reachable_time_ms is 30000."
    run:
      cmd: ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  ref 1 used 0/0/0probes 4 REACHABLE"
      hl: {REACHABLE: ok}
  - caption: "24 seconds later, nothing has confirmed it since, and it's still REACHABLE. The time is picked at random between 15 and 45 seconds each time."
    run:
      cmd: ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  ref 1 used 24/24/24probes 4 REACHABLE"
      hl: {"24/24/24": info}
  - caption: "At 27 seconds it's STALE. pc1 would still use it, but no longer trusts it."
    run:
      cmd: ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  used 27/27/1probes 4 STALE"
      hl: {STALE: warn}
  - caption: "Nearly 80 seconds after the ping, still STALE: with nothing sent to r1, pc1 has no reason to check."
    run:
      cmd: ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  used 75/75/50probes 4 STALE"
  - caption: "One ping uses the stale entry at once, and it moves to DELAY: wait for a sign of life before asking."
    run:
      cmd: ping -c1 -W1 192.168.10.1 >/dev/null; ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  ref 1 used 0/80/0probes 4 DELAY"
      hl: {DELAY: warn, "0/80/0": info}
  - caption: "Five seconds on (delay_first_probe_time is 5), still DELAY. A ping gives the kernel no confirmation of its own."
    run:
      cmd: ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  ref 1 used 5/85/5probes 4 DELAY"
  - caption: "At 6 seconds it's REACHABLE again after one probe: pc1 asked r1's MAC directly, and r1 answered."
    run:
      cmd: ip -s neigh show 192.168.10.1
      out: "192.168.10.1 dev eth1 lladdr 1a:ae:03:ff:00:01  ref 1 used 0/0/0probes 1 REACHABLE"
      hl: {"probes 1": ok, REACHABLE: ok}
```

<!-- /only -->
Now look at `r1`'s side:

<!-- only: srl -->
```on:r1
show arpnd arp-entries interface ethernet-1/1
info from state interface ethernet-1/1 subinterface 0 ipv4 arp timeout
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip neigh
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    show ip arp
    # the default ARP timeout is 14400 seconds (4 hours); change it per interface with arp timeout
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_arp-config-arp-0.html
junos:
  cmd: show arp expiration-time
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-arp.html
sros:
  cmd: show router arp
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-a-commands-all--2.html#ai9j784j4g
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip arp
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_arp-config-arp-0.html
junos:
  cmd: show arp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-arp.html
sros:
  cmd: show router arp
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-a-commands-all--2.html#ai9j784j4g
```
<!-- /only -->

<!-- only: srl -->
```text
| ethernet-1/1 | 0 | 192.168.10.11 | dynamic | AA:C1:AB:D7:F6:9B | 3 hours from now |
...
timeout 14400
```
<!-- /only -->
<!-- only: frr -->
```text
Interface            Neighbor                       MAC                #Rules
eth0                 fe80::42:acff:fe14:1404        02:42:ac:14:14:04  0
...
eth1                 192.168.10.11                  aa:c1:ab:27:cb:f8  0
eth1                 fe80::a8c1:abff:fe27:cbf8      aa:c1:ab:27:cb:f8  0
...
```
<!-- /only -->

<!-- only: srl -->
Read `r1`'s table left to right. It shows the interface (`ethernet-1/1`) and subinterface (`0`),
then the neighbor's IP (`192.168.10.11`). Next comes where the entry came from: `dynamic` means
learned through ARP, rather than typed in as `static`. Then the neighbor's MAC
(`AA:C1:AB:D7:F6:9B`), and the time left before the entry expires, counting down from
`timeout 14400` seconds.
<!-- /only -->
<!-- only: frr -->
That's FRR's copy of the kernel's neighbor table. Read it left to right: the interface, the
neighbor's address, its MAC, and a count of rules FRR has attached to the entry (none here). The
`eth0` lines are the management network, and the `fe80::` lines are IPv6 neighbors, which you can
ignore for now. FRR's table has no state or timer column; the kernel's own view shows them, the same
as on `pc1`:

```bash on:r1
ip neigh show dev eth1
sysctl net.ipv4.neigh.eth1.base_reachable_time_ms
```

```text
192.168.10.11 lladdr aa:c1:ab:27:cb:f8 REACHABLE
net.ipv4.neigh.eth1.base_reachable_time_ms = 30000
```
<!-- /only -->

`r1` has an entry for `pc1` it never asked for. It learned it from `pc1`'s request in Part 2.

You can also type an entry in by hand. A **static** (Linux: `PERMANENT`) entry never ages and is
never checked. Some networks pin the gateway's MAC like this so a fake ARP reply can't redirect a
PC's traffic.

**Predict:** you pin `r1`'s MAC on `pc1`, then flush `pc1`'s cache. Which entry is left?

**Task 3.** Give `pc1` a permanent ARP entry for `r1`, using the MAC you found in Task 1. Then flush
the cache and look:

```bash on:pc1
ip neigh replace 192.168.10.1 lladdr $(cat /root/answers/r1-mac) dev eth1 nud permanent
ip neigh flush dev eth1
ip neigh show dev eth1
ping -c2 192.168.10.1
```

### What happened

<!-- only: srl -->
```text
192.168.10.1 lladdr 1a:ad:03:ff:00:01 PERMANENT
```
<!-- /only -->
<!-- only: frr -->
```text
192.168.10.1 lladdr aa:c1:ab:a9:46:33 PERMANENT
```
<!-- /only -->

The flush emptied everything except the permanent entry, and the ping went out without a single
ARP request. Capture on `pc1`'s link and ping again to see that no ARP appears.

<details class="deeper"><summary>Going deeper: the Linux ARP timers and switches</summary>

Every number in this Part is a setting you can read. The neighbor timers live in
`/proc/sys/net/ipv4/neigh/<interface>/`, one directory per interface, plus `default/`:

| Setting | Default | What it controls |
|---|---|---|
| `mcast_solicit` | 3 | broadcast requests for a new entry before it becomes `FAILED` |
| `retrans_time_ms` | 1000 | the gap between those requests |
| `base_reachable_time_ms` | 30000 | `REACHABLE` lasts a random 0.5–1.5 times this |
| `delay_first_probe_time` | 5 | seconds in `DELAY` before probing |
| `ucast_solicit` | 3 | unicast probes in `PROBE` before `FAILED` |
| `gc_stale_time` | 60 | seconds an unused entry can sit before the clean-up may remove it |
| `locktime` | 1 second | a different MAC arriving within 1 s of the last update is ignored |

What moves an entry from `DELAY` back to `REACHABLE` without a probe? Confirmation from the layer
above: a Transmission Control Protocol (TCP) connection that is receiving new acknowledgments tells
the kernel the neighbor is alive. A ping gives no such confirmation, so after a ping the entry goes
`DELAY`, waits its 5 seconds, sends one unicast probe in `PROBE`, and the probe's reply makes it
`REACHABLE`. That's the sequence you see in Part 3.

The table also has a size limit, set system-wide in `/proc/sys/net/ipv4/neigh/default/`:
`gc_thresh1` (128, no clean-up below this), `gc_thresh2` (512, clean-up gets aggressive) and
`gc_thresh3` (1024, a hard maximum). Those are the kernel's defaults; the PYITE VM raises them to
8192, 16384 and 32768 in `/etc/sysctl.d/90-pyite.conf`, because many lab nodes run on one kernel.

A Linux router or server on one big LAN with more neighbors than `gc_thresh3` logs
`neighbor table overflow` and can't add new entries, so some destinations fail at random. The fix
is to raise the thresholds.

Four switches per interface in `/proc/sys/net/ipv4/conf/<interface>/` change how ARP is answered:

- `arp_ignore` (0): answer for any of the host's addresses, whichever interface the request came in
  on. Setting it to 1 answers only for addresses on the
  ingress interface.
- `arp_announce` (0): the sender address in a request may be any of the host's addresses; 2 forces the
  best one for that interface.
- `arp_accept` (0): don't create new entries from overheard gratuitous ARP, but do update existing
  ones. That's why Part 4's announcement fixes `pc1`'s entry but doesn't add one on hosts that never
  had one.
- `arp_filter` (0): with several interfaces on one LAN, any of them may answer.

</details>

### What if the gateway's hardware is replaced?

A permanent entry never notices a change. Pretend `r1` was swapped for a new router with a new MAC by
pinning a MAC that no interface on this LAN has, then put the right one back:

```bash on:pc1
ip neigh replace 192.168.10.1 lladdr 02:00:00:00:00:01 dev eth1 nud permanent
ping -c2 -W1 192.168.10.1
ip neigh replace 192.168.10.1 lladdr $(cat /root/answers/r1-mac) dev eth1 nud permanent
ping -c2 -W1 192.168.10.1
```

The first ping loses every packet: `pc1` sends each frame to `02:00:00:00:00:01`, no interface takes it,
and `pc1` never asks again. An ordinary entry would have gone `STALE`, failed its check and been
replaced within a minute. Aging is what lets ordinary entries heal themselves; a permanent one
waits for someone to fix it by hand.

<!-- only: srl -->
```show
title: A permanent entry that points at the wrong MAC
text: pc1 has pinned r1's IP to 02:00:00:00:00:01, a MAC no interface on the LAN has. Then the right MAC goes back.
simplifies: sw1's flooding of the unknown destination is shown as one frame to each port.
tables:
  "pc1: ip neigh for 192.168.10.1":
    columns: [address, MAC, state]
    rows: [[192.168.10.1, "02:00:00:00:00:01", PERMANENT]]
simulate:
  - caption: pc1 sends its ping in a frame for 02:00:00:00:00:01. sw1 has never seen that MAC, so it floods the frame out every other port, and every interface ignores it because it isn't theirs.
    send:
      - {path: [pc1, sw1, r1], label: "dst 02:00:…:01", color: "#e8590c", drop: not my MAC}
      - {path: [pc1, sw1, pc2], label: "dst 02:00:…:01", color: "#e8590c", drop: not my MAC}
      - {path: [pc1, sw1, pc3], label: "dst 02:00:…:01", color: "#e8590c", drop: not my MAC}
  - caption: A PERMANENT entry is never checked, so pc1 sends no ARP and keeps making the same mistake. An ordinary entry would have failed its probe and been replaced.
    ports: {pc1:eth1: {text: never re-checks, tone: bad}}
  - caption: You put r1's real MAC back. The next ping is addressed correctly and r1 answers.
    tables: {"pc1: ip neigh for 192.168.10.1": {set: [[192.168.10.1, "1a:ad:…:01", PERMANENT]]}}
    ports: {pc1:eth1: null}
    send:
      - {path: [pc1, sw1, r1], label: "echo dst 1a:ad:…", color: "#e8590c"}
      - {path: [r1, sw1, pc1], label: echo reply, color: "#c2255c", at: 1.4}
```

```show
title: pc1's entry for r1, as ip neigh prints it
text: The same entry through Part 3, from an ordinary entry that ages to one pinned by hand.
simplifies: Output from the lab's own run, as the README prints it. The table repeats the same entry so the changes line up.
scene:
  - {type: terminal, host: "root@pc1", prompt: "#", from: "basics-ethernet-arp: ip neigh on pc1 (iproute2, pyite/host)"}
  - {type: table, from: "basics-ethernet-arp: pc1's entry for 192.168.10.1, Part 3"}
tables:
  "pc1: entry for 192.168.10.1":
    columns: [MAC, state, how it got there]
    rows: []
simulate:
  - caption: "After a ping, pc1 holds r1's real MAC. The entry is confirmed for now (REACHABLE); later it goes stale and gets checked again."
    run:
      cmd: ip neigh show dev eth1
      out: "192.168.10.1 lladdr 1a:ad:03:ff:00:01 REACHABLE"
      hl: {"REACHABLE": ok}
    tables: {"pc1: entry for 192.168.10.1": {set: [["1a:ad:03:ff:00:01", REACHABLE, learned by ARP]]}}
  - caption: "Task 3 pins the same MAC by hand (PERMANENT) and flushes the cache. Everything else is gone; the pinned entry stays, and is never checked again."
    run:
      cmd: ip neigh flush dev eth1; ip neigh show dev eth1
      out: "192.168.10.1 lladdr 1a:ad:03:ff:00:01 PERMANENT"
      hl: {"PERMANENT": info}
    tables: {"pc1: entry for 192.168.10.1": {set: [["1a:ad:03:ff:00:01", PERMANENT, "typed in, Task 3"]]}}
    mark: {"pc1: entry for 192.168.10.1": {"1a:ad:03:ff:00:01": info}}
  - caption: "Pinning 02:00:00:00:00:01, a MAC nobody on the LAN has, breaks the ping: pc1 never asks again. Putting the real MAC back fixes it."
    tables: {"pc1: entry for 192.168.10.1": {set: [["02:00:00:00:00:01", PERMANENT, "typed in, wrong"]]}}
    mark: {"pc1: entry for 192.168.10.1": {"02:00:00:00:00:01": bad, "1a:ad:03:ff:00:01": muted}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A permanent entry that points at the wrong MAC
text: pc1 has pinned r1's IP to 02:00:00:00:00:01, a MAC no interface on the LAN has. Then the right MAC goes back.
simplifies: sw1's flooding of the unknown destination is shown as one frame to each port.
tables:
  "pc1: ip neigh for 192.168.10.1":
    columns: [address, MAC, state]
    rows: [[192.168.10.1, "02:00:00:00:00:01", PERMANENT]]
simulate:
  - caption: pc1 sends its ping in a frame for 02:00:00:00:00:01. sw1 has never seen that MAC, so it floods the frame out every other port, and every interface ignores it because it isn't theirs.
    send:
      - {path: [pc1, sw1, r1], label: "dst 02:00:…:01", color: "#e8590c", drop: not my MAC}
      - {path: [pc1, sw1, pc2], label: "dst 02:00:…:01", color: "#e8590c", drop: not my MAC}
      - {path: [pc1, sw1, pc3], label: "dst 02:00:…:01", color: "#e8590c", drop: not my MAC}
  - caption: A PERMANENT entry is never checked, so pc1 sends no ARP and keeps making the same mistake. An ordinary entry would have failed its probe and been replaced.
    ports: {pc1:eth1: {text: never re-checks, tone: bad}}
  - caption: You put r1's real MAC back. The next ping is addressed correctly and r1 answers.
    tables: {"pc1: ip neigh for 192.168.10.1": {set: [[192.168.10.1, "aa:c1:ab:a9:…", PERMANENT]]}}
    ports: {pc1:eth1: null}
    send:
      - {path: [pc1, sw1, r1], label: "echo dst aa:c1:ab:a9:…", color: "#e8590c"}
      - {path: [r1, sw1, pc1], label: echo reply, color: "#c2255c", at: 1.4}
```
<!-- /only -->

```quiz
question: "pc1's entry for r1 is STALE when pc1 pings r1. What happens?"
choices:
  - text: "The ping goes at once using the cached MAC, the entry moves to DELAY, and if nothing confirms it a unicast ARP probe checks it"
    correct: true
    why: "STALE entries are still used. Linux checks them afterwards, with an ARP sent straight to the cached MAC rather than a broadcast."
  - text: "pc1 holds the ping and broadcasts a new ARP request"
    why: "That's what happens with no entry or a FAILED one. A stale entry is still trusted for sending."
  - text: "The entry is deleted and the ping is lost"
    why: "STALE doesn't mean wrong; it means not confirmed lately."
```

```quiz
question: "Why do some networks pin the gateway's MAC with a static (PERMANENT) entry, despite the risk shown above?"
choices:
  - text: "A fake ARP reply can't overwrite a permanent entry, so nobody on the LAN can redirect the PC's traffic for the gateway"
    correct: true
    why: "ARP believes any reply. A pinned entry ignores replies, which stops spoofing at the cost of never healing itself."
  - text: "It makes ARP replies faster"
    why: "A permanent entry skips ARP altogether; speed isn't the reason."
  - text: "Routers require it"
    why: "Routers work fine with dynamic entries; pinning is a host-side security choice."
```

## Part 4 — Two hosts, one address

### The idea

ARP trusts whoever answers. If two hosts are given the same IP address, both answer, and the asker
believes one of them. Which one wins can change from minute to minute. To users, one of the two
PCs just "drops off" now and then. In this office, that's `pc2`'s complaint.

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant P1 as pc1
  participant P2 as pc2
  participant P3 as pc3
  P1->>P2: who has .12?
  P1->>P3: who has .12?
  P2->>P1: .12 is at 79:b1:…
  P3->>P1: .12 is at f6:99:…
  Note over P1: keeps one answer
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant P1 as pc1
  participant P2 as pc2
  participant P3 as pc3
  P1->>P2: who has .12?
  P1->>P3: who has .12?
  P2->>P1: .12 is at b6:95:…
  P3->>P1: .12 is at af:e6:…
  Note over P1: keeps one answer
```
<!-- /only -->

### See it

**Predict:** `pc3` was set up by copying `pc2`'s settings. If you ask the LAN "who has
192.168.10.12?" three times, how many answers do you expect?

Run **pc1 asks who has 192.168.10.12** from the **Tests** panel, or:

```bash on:pc1
arping -b -c3 -I eth1 192.168.10.12
```

<!-- only: srl -->
```text
Unicast reply from 192.168.10.12 [AA:C1:AB:F6:99:49]  0.618ms
Unicast reply from 192.168.10.12 [AA:C1:AB:79:B1:25]  0.627ms
...
Sent 3 probes (3 broadcast(s))
Received 6 response(s)
```
<!-- /only -->
<!-- only: frr -->
```text
Unicast reply from 192.168.10.12 [AA:C1:AB:AF:E6:7B]  0.641ms
Unicast reply from 192.168.10.12 [AA:C1:AB:B6:95:68]  0.655ms
...
Sent 3 probes (3 broadcast(s))
Received 6 response(s)
```
<!-- /only -->

Two different MACs answer for one address. Now find whose they are, with `ip -br link show eth1` on
`pc2` and on `pc3`. Then see which one `pc1` believes. `arping` keeps its answers to itself, so
ping first to make `pc1` fill in its own cache:

```bash on:pc1
ping -c1 192.168.10.12
ip neigh show 192.168.10.12
```

Whichever PC's MAC is there gets everything `pc1` sends to "`pc2`".

**Task 4.** Give `pc3` its own address, `192.168.10.13/24`, and remove the copied one. Delete the
old address first: on Linux, deleting a PC's main address also removes any other address in the
same subnet.

```bash on:pc3
ip addr del 192.168.10.12/24 dev eth1
ip addr add 192.168.10.13/24 dev eth1
ip route replace default via 192.168.10.1
```

### What happened

Run the test again: only one MAC answers now, `pc2`'s. But hosts that cached `pc3`'s MAC for
`.12` still have it, until the entry ages and they check again.

`pc2` can tell everyone at once by sending a **gratuitous ARP**: an ARP message nobody asked for.
The kind used here is the **ARP Announcement** of RFC 5227 §2.3. It's an ARP Request (`OPER = 1`),
broadcast to the whole LAN, with both `SPA` and `TPA` set to `pc2`'s own IP. `arping -U` sends one;
`arping -A` sends an unsolicited ARP Reply instead.

```bash on:pc2
arping -U -c1 -I eth1 192.168.10.12
```

Afterwards, `ip neigh show 192.168.10.12` on `pc1` shows `pc2`'s MAC, even if it held `pc3`'s
before. A host that already has an entry for that address updates it. RFC 5227 has a host send the
same kind of announcement after its address probe succeeds, which it does when its link comes up
or it is given a new address.

Step through the whole story: two answers for `.12`, then `pc3` moving and `pc2` announcing itself:

<!-- only: srl -->
```show
title: Two PCs answer for 192.168.10.12, then pc3 moves
text: pc3 was set up as a copy of pc2. pc1 asks who has .12, then pc3 takes .13 and pc2 announces itself.
simplifies: The ARP request flood to r1 is not shown; which reply pc1 keeps can vary, and here it keeps pc3's.
tables:
  "pc1: ip neigh for 192.168.10.12":
    columns: [address, MAC, belongs to]
    rows: []
simulate:
  - caption: "pc1 broadcasts who has 192.168.10.12. pc2 and pc3 both have that address, so both answer."
    send:
      - {path: [pc1, sw1, pc2], label: "who has .12?", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "who has .12?", color: "#1c7ed6"}
      - {path: [pc2, sw1, pc1], label: ".12 is at 79:b1:…", color: "#2b8a3e", at: 1.6}
      - {path: [pc3, sw1, pc1], label: ".12 is at f6:99:…", color: "#2b8a3e", at: 1.4}
  - caption: pc1 keeps one of the two answers, here pc3's. Linux keeps the first and ignores a different MAC arriving within the next second, so the winner is whichever reply is faster. Everything pc1 sends to "pc2" now goes to pc3.
    tables: {"pc1: ip neigh for 192.168.10.12": {set: [[192.168.10.12, "f6:99:…", pc3 (wrong)]]}}
    send: [{path: [pc1, sw1, pc3], label: "echo for .12", color: "#e8590c"}]
    ports: {pc3:eth1: {text: "also .12", tone: bad}}
  - caption: Task 4 gives pc3 its own address, 192.168.10.13. But pc1's cache still points .12 at pc3's MAC until it ages.
    ports: {pc3:eth1: {text: ".13 now", tone: ok}}
  - caption: pc2 sends a gratuitous ARP announcing .12 at its own MAC. Every host that has a .12 entry updates it at once, pc1 included.
    send:
      - {path: [pc2, sw1, pc1], label: "GARP .12 is 79:b1:…", color: "#2b8a3e"}
      - {path: [pc2, sw1, pc3], label: "GARP .12 is 79:b1:…", color: "#2b8a3e"}
      - {path: [pc2, sw1, r1], label: "GARP .12 is 79:b1:…", color: "#2b8a3e"}
    tables: {"pc1: ip neigh for 192.168.10.12": {set: [[192.168.10.12, "79:b1:…", pc2 (right)]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two PCs answer for 192.168.10.12, then pc3 moves
text: pc3 was set up as a copy of pc2. pc1 asks who has .12, then pc3 takes .13 and pc2 announces itself.
simplifies: The ARP request flood to r1 is not shown; which reply pc1 keeps can vary, and here it keeps pc3's.
tables:
  "pc1: ip neigh for 192.168.10.12":
    columns: [address, MAC, belongs to]
    rows: []
simulate:
  - caption: "pc1 broadcasts who has 192.168.10.12. pc2 and pc3 both have that address, so both answer."
    send:
      - {path: [pc1, sw1, pc2], label: "who has .12?", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc3], label: "who has .12?", color: "#1c7ed6"}
      - {path: [pc2, sw1, pc1], label: ".12 is at b6:95:…", color: "#2b8a3e", at: 1.6}
      - {path: [pc3, sw1, pc1], label: ".12 is at af:e6:…", color: "#2b8a3e", at: 1.4}
  - caption: pc1 keeps one of the two answers, here pc3's. Linux keeps the first and ignores a different MAC arriving within the next second, so the winner is whichever reply is faster. Everything pc1 sends to "pc2" now goes to pc3.
    tables: {"pc1: ip neigh for 192.168.10.12": {set: [[192.168.10.12, "af:e6:…", pc3 (wrong)]]}}
    send: [{path: [pc1, sw1, pc3], label: "echo for .12", color: "#e8590c"}]
    ports: {pc3:eth1: {text: "also .12", tone: bad}}
  - caption: Task 4 gives pc3 its own address, 192.168.10.13. But pc1's cache still points .12 at pc3's MAC until it ages.
    ports: {pc3:eth1: {text: ".13 now", tone: ok}}
  - caption: pc2 sends a gratuitous ARP announcing .12 at its own MAC. Every host that has a .12 entry updates it at once, pc1 included.
    send:
      - {path: [pc2, sw1, pc1], label: "GARP .12 is b6:95:…", color: "#2b8a3e"}
      - {path: [pc2, sw1, pc3], label: "GARP .12 is b6:95:…", color: "#2b8a3e"}
      - {path: [pc2, sw1, r1], label: "GARP .12 is b6:95:…", color: "#2b8a3e"}
    tables: {"pc1: ip neigh for 192.168.10.12": {set: [[192.168.10.12, "b6:95:…", pc2 (right)]]}}
```
<!-- /only -->

You can also check an address *before* using it. Probing "is anyone using this?" from the address
`0.0.0.0` is called **duplicate address detection**, and it's what the Task 4 check runs on `pc2`:

```bash on:pc2
arping -D -c2 -w3 -I eth1 192.168.10.12
```

`Received 0 response(s)` means no one else claims it. Before your fix, `pc3` answered. Dynamic Host
Configuration Protocol (DHCP) clients should make a similar check on each address they're
<!-- only: srl -->
given (RFC 2131 §3.1) (`basics-dhcp`).
<!-- /only -->
<!-- only: frr -->
given (RFC 2131 §3.1) (`basics-dhcp-frr`).
<!-- /only -->

<details class="deeper"><summary>Going deeper: five ARP messages side by side</summary>

ARP has only two operations, Request and Reply, but filling the address fields differently gives
five messages with different jobs. Compare them field by field:

| Message | `OPER` | `SPA` | `TPA` | Ethernet destination | Job |
|---|---|---|---|---|---|
| Request | 1 | sender's own IP | the IP wanted | broadcast | "who has `TPA`?" |
| Reply | 2 | owner's IP | the asker's IP | the asker's MAC | "`SPA` is at `SHA`" |
| ARP Probe (`arping -D`) | 1 | `0.0.0.0` | the candidate IP | broadcast | "is anyone using `TPA`?" |
| ARP Announcement (`arping -U`) | 1 | own IP | own IP | broadcast | "`SPA` is at `SHA`, update your caches" |
| Gratuitous Reply (`arping -A`) | 2 | own IP | own IP | broadcast | the same, as an unsolicited reply |

`SHA` is always the sender's MAC. In a Probe and an Announcement, RFC 5227 §2.1.1 says the Target
Hardware Address is ignored and should be zero.

Why announce with a Request rather than a Reply? RFC 5227 §3 answers it: gratuitous ARP was
historically implemented with Requests, and some ARP implementations may reject an unsolicited Reply but
are less likely to reject a broadcast Request. A Virtual Router Redundancy Protocol (VRRP) backup router
sends a gratuitous ARP request when it becomes Master (RFC 5798 §6.4.2), so every host moves to the
new MAC at once instead of waiting for its entry to age.

The conflict in this Part is also why Linux keeps the *first* of two quick answers rather than the
last. After an entry is updated, a different MAC arriving within `locktime` (1 second) is ignored, to
stop the cache thrashing. Which PC wins then depends on which reply arrives first, and that can
change from one request to the next.

</details>

> **Think about it:** ARP believes any reply. What could a program on `pc3` do to `pc1`'s traffic
> to `r1` by sending a gratuitous ARP for `192.168.10.1` with its own MAC? Which entry from Part 3
> would stop it?

```quiz
question: "Before Task 4, why did pc2 seem to drop off the network now and then, rather than all the time?"
choices:
  - text: "pc1 kept whichever ARP answer won the race, so its cache flipped between pc2's MAC and pc3's as entries were refreshed"
    correct: true
    why: "Both PCs answer every request. Whichever reply wins decides where pc1's traffic goes until the next refresh."
  - text: "sw1 alternated between the two ports"
    why: "sw1 forwards by MAC. The two PCs have different MACs; the confusion is in pc1's ARP cache, not the switch."
  - text: "pc2's cable was loose"
    why: "The capture showed two different MACs answering for one IP, which a cable fault can't explain."
```

```quiz
question: "A program on pc3 sends a gratuitous ARP claiming 192.168.10.1 is at pc3's MAC. What happens to pc1's traffic for other networks, and what would stop it?"
choices:
  - text: "pc1 updates its entry and sends its gateway traffic to pc3; a PERMANENT entry for r1 (Part 3) would ignore the forged announcement"
    correct: true
    why: "ARP trusts any reply, so pc3 can step into the path. A pinned entry never changes, so the forgery has no effect."
  - text: "Nothing: pc1 only accepts ARP from r1's MAC"
    why: "Plain ARP has no such check; it believes whoever answers or announces."
  - text: "sw1 drops the gratuitous ARP because it's a broadcast"
    why: "Switches flood broadcasts. Only a defense like ARP inspection, in the switching module, would filter it."
```

## Explore: every ARP exchange as a ladder

You found each ARP message with `tcpdump`, one link at a time. The lab also records every link at once,
and the viewer draws each exchange as a ladder. On the lab page, click **⛶ Open the viewer**; it opens on
its **Experiments** tab.

1. Empty `pc1`'s cache and ask for `r1` once:

   ```bash on:pc1
   ip neigh flush dev eth1; ping -c1 192.168.10.1
   ```

   Within a few seconds the newest exchange is picked: **pc1: who has 192.168.10.1?**. It has two arrows,
   the request and `r1`'s reply.

   The pills above the ladder say where each one was recorded: **request
   on 4 links** (`sw1` flooded the broadcast out of every port) and **reply on 2 links** (`pc1`'s and
   `r1`'s: `sw1` had learned which port `pc1` is on). That is Part 2's answer, for every link at once.

   Beside `pc1`'s lane are its cache states: `INCOMPLETE` while it waits, `REACHABLE` once the
<!-- only: srl -->
   reply is in. In our runs `r1` (SR Linux) answered in 1.1 to 2.3 ms; the time varies from run to run.
<!-- /only -->
<!-- only: frr -->
   reply is in. In our runs `r1` (FRR on Linux) answered in 36 to 83 µs; the time varies from run to run.

   About 5 seconds later a second exchange appears and becomes the newest: **r1: who has
   192.168.10.11?**. `r1` learned `pc1`'s MAC from the request, sent its ping reply with it, and then
   re-checked it (step 3 explains this kind of request). `r1`'s `delay_first_probe_time` is 5 seconds
   (`cat /proc/sys/net/ipv4/neigh/eth1/delay_first_probe_time` on `r1`). To keep `pc1`'s exchange on
   screen, pick it in the list above the ladder.
<!-- /only -->

2. Click a message. The right-hand side lists its fields, what it does, and every link it was recorded
   on. **Full decode** shows the whole frame as Wireshark decodes it.

3. A request that is not a broadcast is a re-check of an entry already in the cache: it is recorded on
<!-- only: srl -->
   2 links only, its Ethernet destination is the cached MAC, and the asker's lane says `PROBE`. Linux
<!-- /only -->
<!-- only: frr -->
   2 links only, its Ethernet destination is the cached MAC, and, if the asker is a PC, its lane says `PROBE`
   (the ladder shows cache states for the PCs only). Linux
<!-- /only -->
   sends these for an entry that has gone stale (Part 3).

   Leave the lab alone for a minute, then ping
   `r1` again with `ping -c8 192.168.10.1`, and look for one. Whether you see one depends on what the
<!-- only: srl -->
   two ends did in that minute. In our run, `pc1` sent one after 50 seconds of quiet, and `r1` answered it in 1.1 ms.
<!-- /only -->
<!-- only: frr -->
   two ends did in that minute. In our run, `pc1` sent none in that minute, but `r1` (whose cache works like the PCs') re-checked `pc1` this way twice.
<!-- /only -->

## Implementation notes

- `sw1` is a Linux bridge. It forwards frames by MAC address only, which is why it needs no IP
  address. It also learns which MAC is on which port, which is why Part 2's reply didn't reach `pc3`.
- Linux hosts keep their own ARP settings in `/proc/sys/net/ipv4/neigh/eth1/`: `base_reachable_time_ms`
  (30000) and `delay_first_probe_time` (5) are the timers in Part 3's diagram. `arp -a` prints the cache in BSD-style output (arp(8)).
<!-- only: srl -->
- SR Linux keeps ARP entries for 4 hours by default (`timeout 14400`). It only learns from ARP
  messages addressed to it (`learn-unsolicited false`), which is why it learned `pc1` from a request
  for its own address.
<!-- /only -->
<!-- only: frr -->
- `r1` runs FRR, which leaves the neighbor table to the Linux kernel, so its timers are the same
  files under `/proc/sys/net/ipv4/neigh/eth1/`. The kernel adds an entry for the sender of a request
  aimed at one of its own addresses, which is how `r1` learned `pc1` in Part 2. It doesn't create
  entries from other ARP traffic it overhears (`arp_accept` is `0`), but it does update an entry it
  already has.
<!-- /only -->
- This lab's PCs are containers that forward IP packets like a router would. That doesn't change
  anything in the tasks, but a real PC wouldn't.

## Summary

- An Ethernet header is 14 bytes: destination MAC, source MAC and the EtherType, which says what
  is inside the frame.
- The first byte of a MAC address carries two special bits. One tells a single interface from a
  group; the other tells a maker's address from one that software made up.
- ARP finds the MAC address for an IPv4 address by asking the LAN. The request is a broadcast that
  every host hears; the reply is a unicast that only the asker receives.
- In your capture, pc3 heard the request but not the reply or the pings, because the switch
  already knew which port each MAC was on.
- On Linux, an ARP entry counts as reachable for 15 to 45 seconds and then goes stale. A stale entry is
  still used, and then checked with a unicast request.
- A permanent entry never ages and ignores forged replies, but someone has to change it by hand
  when the hardware changes.
- Two hosts with one address both answer ARP, so their neighbors' caches flip between two MACs.
  You found the copied address on pc3 and gave it its own.
- An ARP Probe checks whether an address is in use without changing any cache. An ARP Announcement
  makes hosts that already hold an entry update it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MAC address | 48 bits that name one network interface, written as six bytes in hexadecimal | Frames carry packets across one link |
| EtherType | The 2-byte field that says what a frame carries: IPv4 or ARP, for example | Frames carry packets across one link |
| FCS (Frame Check Sequence) | The 4 bytes at the end of a frame that let the receiver spot bit errors | Frames carry packets across one link |
| OUI (Organizationally Unique Identifier) | The first three bytes of a MAC address, a prefix that belongs to a hardware maker | Part 1 — MAC addresses and the Ethernet header |
| Locally administered address | A MAC address made up by software, not taken from a maker's OUI | Part 1 — MAC addresses and the Ethernet header |
| Broadcast | A frame to the all-ones MAC address, delivered to every interface on the LAN | Part 2 — Broadcast and unicast: one question, one answer |
| Unicast | A frame addressed to one MAC address | Part 2 — Broadcast and unicast: one question, one answer |
| ARP cache | A host's stored ARP answers; Linux calls it the neighbor table | Part 3 — The ARP cache and how it ages |
| Permanent (static) entry | An ARP entry typed in by hand, which never ages and is never checked | Part 3 — The ARP cache and how it ages |
| ARP Probe | A request with sender IP 0.0.0.0 that asks whether anyone is using an address | Two hosts, one address |
| ARP Announcement | A gratuitous ARP request with sender and target set to the host's own IP | Two hosts, one address |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check basics-ethernet-arp
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check basics-ethernet-arp-frr
```
<!-- /only -->

## Further consideration

1. A LAN has 2,000 PCs and every one asks for the gateway about once a minute. How many broadcast
   frames does each PC receive per second, and what does that say about how big one LAN should be?
<!-- only: srl -->
2. The gateway's ARP entries last four hours, a PC's about 30 seconds. What goes wrong with each
<!-- /only -->
<!-- only: frr -->
2. Some routers keep ARP entries for four hours, a Linux PC (and `r1`) only about 30 seconds. What goes wrong with each
<!-- /only -->
   choice when a server is replaced by a new one with the same IP address?
3. A permanent entry stops a fake ARP reply on one PC. Why doesn't that scale to a whole office, and
   where else could the protection live (hint: the switch sees every ARP)?
4. Two PCs share an address and the gratuitous ARP from Task 4 makes every cache point to `pc2`.
   What happens a minute later if `pc3` is still misconfigured?

## Reference

- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP, the packet format and how a receiver merges the sender's addresses (Concepts, Parts 1 and 2)
- [RFC 1122 §2.3.2.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-2.3.2.1): ARP cache validation, a required way to flush out-of-date entries (Part 3)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): IP over Ethernet, the 46-octet minimum data field (Concepts fold). [RFC 5798 §6.4.2](https://www.rfc-editor.org/rfc/rfc5798.html#section-6.4.2): a VRRP backup sends a gratuitous ARP on becoming Master (Part 4 fold). [RFC 2131 §3.1](https://www.rfc-editor.org/rfc/rfc2131.html#section-3.1): the DHCP client's ARP check (Part 4)
- [RFC 5227](https://www.rfc-editor.org/rfc/rfc5227.html): IPv4 address conflict detection, probes and announcements; §2.1.1 and §2.3 give their field values, §3 explains why announcements are Requests (Part 4)
- [RFC 9542 §2](https://www.rfc-editor.org/rfc/rfc9542.html#section-2) and [§3](https://www.rfc-editor.org/rfc/rfc9542.html#section-3): the structure of 48-bit MAC addresses, the group and local bits; the Length/Type field, where EtherTypes are `0x0600` or more (Concepts, Part 1)
<!-- only: frr -->
- [Cisco, ARP timeout Q&A](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html): Cisco IOS default ARP cache timeout, four hours (Part 3)
<!-- /only -->
- [Nokia SR Linux, IPv4 ARP and IPv6 ND](https://documentation.nokia.com/srlinux/25-3/books/interfaces/ipv4-arp-ipv6-nd.html): the dynamic ARP entry timeout, default 4 hours (Part 3)
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): Linux neighbor states and timers, including `locktime` ("prevents ARP cache thrashing", default 1 second) (Parts 3 and 4)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): reading and setting the Linux ARP cache (Parts 3 and 4)
- [Linux ip-sysctl: neigh and arp_* settings](https://docs.kernel.org/networking/ip-sysctl.html): `arp_ignore`, `arp_announce`, `arp_accept`; `neigh/default/gc_thresh1–3` defaults 128, 512, 1024; `mcast_solicit`, `ucast_solicit` (Parts 3 and 4)
- [iputils arping(8)](https://man7.org/linux/man-pages/man8/arping.8.html): `-D` duplicate address detection, `-U` unsolicited request, `-A` unsolicited reply (Part 4)
- [IEEE Spectrum, "Ethernet is Still Going Strong After 50 Years"](https://spectrum.ieee.org/ethernet-ieee-milestone): Metcalfe and Boggs, ALOHAnet, the "ether" memo, 2.94 Mbit/s, the 1980 specification becoming IEEE 802.3-1985 (Introduction)
- David C. Plummer, ["An Ethernet Address Resolution Protocol"](https://www.rfc-editor.org/rfc/rfc826.html), RFC 826, November 1982: designed for the DEC/Intel/Xerox 10 Mbit/s Ethernet and generalized for other hardware; the length fields redundant in theory, kept for consistency checking, monitoring and debugging (Introduction, Concepts)
