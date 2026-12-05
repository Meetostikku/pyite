# How a LAN delivers frames: Ethernet and ARP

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
| `r1` | the gateway router (FRR) | eth1 `192.168.10.1/24` |

## Concepts for this lab

This lab digs into Layer 2 delivery on an Ethernet local area network (LAN): how Ethernet headers
frame packets for a single link, how the Address Resolution Protocol (ARP) discovers hardware
addresses on demand, how hosts and routers age their ARP caches, and what breaks when two hosts
claim the same IP address. For the full background alongside IPv4 subnetting, see
`basics-reading-addressing-arp`.

### Ethernet II frames and 48-bit MAC addresses

Internet Protocol version 4 (IPv4) addresses identify endpoints across the whole network, but they
do not move bits across a physical cable. On a LAN, every packet is wrapped in an **Ethernet II
frame** (Institute of Electrical and Electronics Engineers, IEEE, 802.3) that delivers data from
one network interface to another on the same wire. The **14-byte Ethernet II header** carries a
6-byte Destination Media Access Control (MAC) address, a 6-byte Source MAC address, and a 2-byte
**EtherType** telling the receiver which protocol is inside (`0x0800` for IPv4, `0x0806` for ARP).

A 4-byte **Frame Check Sequence (FCS)** sits at the trailer to detect bit errors, and Ethernet
enforces a **64-byte minimum frame** (14-byte header + 46-byte minimum payload + 4-byte FCS;
captures strip the FCS, so padded short frames appear as 60 bytes). In `tcpdump`, each frame prints
its header left to right as `src-mac > dst-mac, ethertype ...`, letting you immediately see whether
a frame is unicast or broadcast and which protocol it carries.

```figure
type: header
title: Ethernet II frame (IEEE 802.3)
fields:
  - {name: Destination MAC, bytes: 6, about: "Hardware address of the next interface on this wire"}
  - {name: Source MAC, bytes: 6, about: "Hardware address of the interface sending the frame"}
  - {name: EtherType, bytes: 2, highlight: true, about: "Which protocol is inside: 0x0800 IPv4, 0x0806 ARP"}
  - {name: Payload, bytes: "46-1500", about: "The packet carried; padded to 46 bytes if shorter"}
  - {name: Frame Check Sequence, short: FCS, bytes: 4, about: "CRC-32 that lets the receiver detect bit errors"}
```

A **MAC address** is 48 bits written as six hexadecimal bytes (`aa:c1:ab:27:cb:f8`). The first
three bytes are the hardware vendor's **Organizationally Unique Identifier (OUI)**; the last three
are a per-interface serial number. In the very first byte (Request for Comments, RFC, 9542 §2), bit
0 (least significant bit) is **Individual/Group** (`0` = unicast to one interface, `1` = multicast
or broadcast), and bit 1 is **Universal/Local** (`0` = factory OUI, `1` = locally administered by
software, as used by containers and mobile Wi-Fi privacy modes). `ff:ff:ff:ff:ff:ff` is the
**broadcast** MAC accepted by every interface on the LAN.

### The 28-byte ARP message (RFC 826)

Because an application knows only a destination IPv4 address, the host needs ARP to learn the
matching 48-bit MAC before it can build the Ethernet header. ARP rides directly inside Ethernet
(EtherType `0x0806`) with no IP header. Every IPv4-over-Ethernet ARP message is **28 bytes** and
carries the same fields:

```figure
type: header
title: ARP message for IPv4 over Ethernet (RFC 826)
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

| Field | Size | Value | Meaning |
|---|---|---|---|
| `HTYPE` / `PTYPE` | 2 + 2 bytes | `1` / `0x0800` | Ethernet hardware / IPv4 protocol |
| `HLEN` / `PLEN` | 1 + 1 bytes | `6` / `4` | MAC length (6 B) and IPv4 length (4 B) |
| `OPER` | 2 bytes | `1` Request, `2` Reply | Question vs answer |
| `SHA` / `SPA` | 6 + 4 bytes | Sender Hardware Address & Sender Protocol Address | Who sent the message (learned immediately by the target) |
| `THA` / `TPA` | 6 + 4 bytes | Target Hardware Address & Target Protocol Address | `00:00:00:00:00:00` in a Request; target IP being resolved |

An ARP Request is **broadcast** to `ff:ff:ff:ff:ff:ff`, so the switch floods it out of every port
on the LAN. Every host inspects `TPA`, but only the owner answers with a **unicast** ARP Reply
(`OPER = 2`) addressed to the asker's `SHA`. Meanwhile, two things happen automatically: the switch
learns the asker's port from the request's source MAC (so the reply travels only to the asker's
port), and the target merges the asker's `SHA`/`SPA` into its own ARP cache so it does not have to
ARP back (RFC 826).

### ARP cache states, Gratuitous ARP and conflict detection

Hosts cache ARP answers so they do not broadcast before every frame, but entries must age out so
replaced hardware or reassigned IP addresses do not blackhole traffic (RFC 1122 §2.3.2.1). Linux
manages each entry in `ip neigh` using **Neighbor Unreachability Detection (NUD)**: `INCOMPLETE`
(waiting for reply) → `REACHABLE` (random 15–45 s around `base_reachable_time_ms` 30 s) → `STALE`
(still usable, queued for recheck) → `DELAY` (5 s grace period waiting for upper-layer confirmation)
→ `PROBE` (up to 3 unicast ARP requests sent directly to the cached MAC) → `FAILED` (dropped, next
packet broadcasts again).

Static `PERMANENT` entries bypass NUD completely: they never age, never probe, and survive a cache
flush, which protects against spoofed replies at the cost of manual updates if hardware changes.
Many routers hold dynamic entries much longer than hosts: Cisco's routers and Nokia SR Linux keep
them for four hours (14400 seconds) by default. `r1` runs FRR, which leaves ARP to the Linux kernel,
so its entries go through the same states and timers as the PCs'.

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

Because ARP has no authentication, a host accepts any reply it receives. If two hosts share an IPv4
address, both answer every ARP Request and neighbours flip-flop between the two MACs. RFC 5227
defines two special broadcasts to detect and recover from conflicts: an **ARP Probe** (Request with
`SPA = 0.0.0.0`, `arping -D`) checks whether an IP is already taken without poisoning existing
caches, and an **ARP Announcement** (Gratuitous ARP Request with `SPA = TPA`, `arping -U`) tells
every host on the LAN to refresh its cache with the true owner's MAC.

## Before you start

- `basics-packets-frr`: Media Access Control (MAC) and Internet Protocol (IP) addresses, reading a capture.
- `basics-ipv4-addressing-frr`: prefixes, "near or far", and the gateway.

You'll capture on links and run commands on the PCs. Two tasks ask you to write an answer into a
file under `/root/answers/`, where the checks read it.

Every host also has an `eth0` with a `172.20.20.x` address. That's the lab's management network.
Ignore it: the lab's traffic all uses `eth1`.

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
| a router | one per cable, often many; `r1` here uses `eth1` |
| this lab's PCs | `eth1` for the lab (and `eth0` for management, which you ignore) |

Every interface has its own **MAC address**. So a laptop with Ethernet and Wi-Fi has two MAC
addresses, and a router with ten cables has ten. When you run a command "on `eth1`", you're
talking about one interface.

**Frames.** On a LAN, data travels in **frames**, sent from one interface to another. A frame is
like a parcel handed between neighbours on one street: it only needs to say who it's for, who it's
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
| Destination MAC | which interface on this LAN should take it? | `aa:c1:ab:a9:46:33` |
| Source MAC | which interface sent it? | `aa:c1:ab:27:cb:f8` |
| EtherType | what's inside, so the receiver knows who to hand it to? | `0x0800` IPv4, `0x0806` ARP |

**What's in a MAC address.** A MAC address is 48 bits, written as 6 bytes in hexadecimal (each
byte is two digits from `0`–`9` and `a`–`f`). It has two halves:

```mermaid
block-beta
  columns 2
  A["aa:c1:ab"] B["27:cb:f8"]
  M["OUI: the maker"] S["serial number"]
```

The first three bytes are the **Organizationally Unique Identifier (OUI)**: a prefix the Institute
of Electrical and Electronics Engineers (IEEE), the body that looks after the Ethernet standards,
sells to each hardware maker. The maker then numbers the last three bytes itself, one value per
interface it builds, never repeating. It's like a car's registration plate where the first part
says which region issued it: the prefix is unique, so the whole address is too.

That makes an OUI a clue. The IEEE publishes the list of who owns which prefix, so if a capture
shows a MAC you don't recognise, looking up its first three bytes tells you who made the hardware:
a printer brand, a phone maker, a virtual machine product.

Two bits in the first byte have special jobs:

| Bit (of the first byte) | 0 means | 1 means |
|---|---|---|
| lowest bit | one interface (**unicast**) | a group of interfaces (**multicast**, or broadcast) |
| second-lowest bit | from a maker's OUI | made up by software (**locally administered**) |

Take `aa:c1:ab:27:cb:f8`. The first byte `aa` is `10101010` in binary. The lowest bit is `0`, so it
names one interface. The next bit is `1`, so it's locally administered: no maker's OUI, software
chose it. That's right: this lab's PCs are containers, and the lab software made up their
addresses. Phones do the same on Wi-Fi, making up a new MAC for each network they join, so they're
harder to track from place to place.

### See it

Look at `pc1`'s own MAC:

```bash on:pc1
ip -br link show eth1
```

```text
eth1@if21731     UP             aa:c1:ab:27:cb:f8 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

Read the columns left to right: `eth1@if21731` is the interface name and its paired virtual cable
index (`@if…`), `UP` is the operational state, `aa:c1:ab:27:cb:f8` is the MAC address, and the
angle-bracket flags show capabilities and link status (`BROADCAST` and `MULTICAST` supported, `UP`
administratively enabled, `LOWER_UP` physical/virtual carrier detected). Yours will differ: the lab
picks new ones each time it starts.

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

```text
aa:c1:ab:27:cb:f8 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.11, length 28
aa:c1:ab:a9:46:33 > aa:c1:ab:27:cb:f8, ethertype ARP (0x0806), length 42: Reply 192.168.10.1 is-at aa:c1:ab:a9:46:33, length 28
aa:c1:ab:27:cb:f8 > aa:c1:ab:a9:46:33, ethertype IPv4 (0x0800), length 98: 192.168.10.11 > 192.168.10.1: ICMP echo request, id 2447, seq 1, length 64
aa:c1:ab:a9:46:33 > aa:c1:ab:27:cb:f8, ethertype IPv4 (0x0800), length 98: 192.168.10.1 > 192.168.10.11: ICMP echo reply, id 2447, seq 1, length 64
```

Read each line left to right as the header: source MAC `>` destination MAC, then the EtherType and
the frame's length in bytes.
The missing field was the destination MAC. `pc1` couldn't send the ping until it had asked, and
the first two frames are that question and its answer. They carry a different EtherType,
`0x0806`, because what's inside isn't an IP packet: it's an ARP message.
The pings that follow use `0x0800`, IPv4, and carry Internet Control Message Protocol (ICMP) echo
messages.

`r1`'s MAC, `aa:c1:ab:a9:46:33`, starts with `aa` too: unicast, and locally administered. `r1`
is a container like the PCs, and the lab software made up its addresses the same way. A real
router's interfaces carry its maker's OUI.

<details class="deeper"><summary>Going deeper: why the ARP frames are "length 42"</summary>

Both ARP frames are 42 bytes: 14 of header + 28 of ARP. That's shorter than Ethernet allows: a frame
on a real cable must be at least 64 bytes, including a 4-byte checksum at the end that the capture
doesn't show. A real network card pads short frames with zeros on the way out. `pc1` and `r1` are
both Linux, which leaves padding to the hardware, and the virtual cables in this lab don't add any,
so the frames stay short. Some routers pad in software, and then a capture shows their ARP replies
as length 60.

</details>

## Part 2 — Broadcast and unicast: one question, one answer

### The idea

`pc1` needed `r1`'s MAC but had no idea which interface was `r1`'s. So it asked everyone. A frame sent
to `ff:ff:ff:ff:ff:ff`, the **broadcast** address, is delivered to every interface on the LAN. It's like
standing in an office and calling out "whose is the blue car?". Everyone hears; only the owner
answers, and they walk over to you rather than shouting back.

ARP works the same way (Request for Comments (RFC) 826):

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

The request carries both of `pc1`'s addresses, its IP and its MAC. So `r1` learns how to reach
`pc1` from the question itself, and doesn't need to ask back.

How does the reply find its way only to `pc1`? The switch keeps a table of which MAC it last saw
on which port. The broadcast request just taught it that `pc1`'s MAC, `aa:c1:ab:27:cb:f8`, lives
on port 1. So when the reply arrives, addressed to that MAC, the switch sends it out of port 1 only. (`switching-mac-learning`
is all about that table.)

```show
title: Who hears the ARP?
text: The request is flooded to every PC. The reply goes to pc1 alone. Live shows ARP on pc3's link.
live: {link: "pc3:eth1", filter: "arp", label: "ARP", color: "#1c7ed6"}
simulate:
  - {from: pc1, to: sw1, label: "who has .1?", color: "#1c7ed6"}
  - {from: sw1, to: pc2, label: "who has .1?", at: 0.7, color: "#1c7ed6"}
  - {from: sw1, to: pc3, label: "who has .1?", at: 0.7, color: "#1c7ed6"}
  - {from: sw1, to: r1, label: "who has .1?", at: 0.7, color: "#1c7ed6"}
  - {path: [r1, sw1, pc1], label: ".1 is at a9:46:…", at: 1.6, color: "#2b8a3e"}
```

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

```text
aa:c1:ab:27:cb:f8 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.11, length 28
```

The broadcast went everywhere, because a broadcast is addressed to everyone. The reply and the
pings were **unicast**, addressed to one MAC, and the switch already knew where both those MACs
were. So `pc3` never saw them. Every PC on a LAN hears every ARP request, which is one reason very
large LANs get noisy, and why networks are cut into smaller ones.

## Part 3 — The ARP cache and how it ages

### The idea

Asking before every single frame would be slow and noisy. So each host keeps the answers in an
**ARP cache** (Linux calls it the neighbour table). But it can't keep them forever: a PC could be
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
| `REACHABLE` | confirmed recently (15–45 s ago, picked at random around 30 s) | uses it |
| `STALE` | not confirmed lately | still uses it, but plans to check |
| `DELAY`, `PROBE` | being checked | sends ARP straight to the cached MAC (unicast), not to everyone |
| `FAILED` | nobody answered | gives up on that MAC; the next packet starts with a broadcast again |

That unicast check is polite: it asks the one interface the host already believes in, rather than
waking up the whole LAN.

`r1` runs FRR on Linux, and FRR leaves ARP to the Linux kernel, so `r1`'s cache works exactly
like the PCs': the same states and the same timers. Many routers keep answers much longer: Cisco's
routers and Nokia SR Linux keep each one for four hours (14400 seconds) by default.

### See it

```bash on:pc1
ip neigh show dev eth1
```

```text
192.168.10.1 lladdr aa:c1:ab:a9:46:33 REACHABLE
```

Run it again after a minute and the same entry says `STALE`. Then ping `r1` once and look again
straight away: it says `DELAY`, and a few seconds later it's `REACHABLE` again.

Now look at `r1`'s side:

```on:r1
show ip neigh
```

```text
Interface            Neighbor                       MAC                #Rules
eth0                 fe80::42:acff:fe14:1404        02:42:ac:14:14:04  0
...
eth1                 192.168.10.11                  aa:c1:ab:27:cb:f8  0
eth1                 fe80::a8c1:abff:fe27:cbf8      aa:c1:ab:27:cb:f8  0
...
```

That's FRR's copy of the kernel's neighbour table. Read it left to right: the interface, the
neighbour's address, its MAC, and a count of rules FRR has attached to the entry (none here). The
`eth0` lines are the management network, and the `fe80::` lines are IPv6 neighbours, which you can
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

```text
192.168.10.1 lladdr aa:c1:ab:a9:46:33 PERMANENT
```

The flush emptied everything except the permanent entry, and the ping went out without a single
ARP request. Capture on `pc1`'s link and ping again to see that no ARP appears.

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
replaced within a minute. Ageing is what lets ordinary entries heal themselves; a permanent one
waits for someone to fix it by hand.

## Part 4 — Two hosts, one address

### The idea

ARP trusts whoever answers. If two hosts are given the same IP address, both answer, and the asker
believes one of them. Which one wins can change from minute to minute. To users, one of the two
PCs just "drops off" now and then. In this office, that's `pc2`'s complaint.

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

### See it

**Predict:** `pc3` was set up by copying `pc2`'s settings. If you ask the LAN "who has
192.168.10.12?" three times, how many answers do you expect?

Run **pc1 asks who has 192.168.10.12** from the **Tests** panel, or:

```bash on:pc1
arping -b -c3 -I eth1 192.168.10.12
```

```text
Unicast reply from 192.168.10.12 [AA:C1:AB:AF:E6:7B]  0.641ms
Unicast reply from 192.168.10.12 [AA:C1:AB:B6:95:68]  0.655ms
...
Sent 3 probes (3 broadcast(s))
Received 6 response(s)
```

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
`.12` still have it, until the entry ages and they check again. `pc2` can tell everyone at once by
sending a **gratuitous ARP** (specifically an RFC 5227 §2.4 **ARP Announcement**): an unsolicited
ARP Request (`OPER = 1`) broadcast to the whole LAN with both `SPA` and `TPA` set to `pc2`'s own
IP (`arping -U`; `arping -A` sends an unsolicited ARP Reply instead):

```bash on:pc2
arping -U -c1 -I eth1 192.168.10.12
```

Afterwards, `ip neigh show 192.168.10.12` on `pc1` shows `pc2`'s MAC, even if it held `pc3`'s
before. A host that already has an entry for that address updates it. PCs send the same kind of announcement when their link comes up
or they get a new address (RFC 5227).

You can also check an address *before* using it. Probing "is anyone using this?" from the address
`0.0.0.0` is called **duplicate address detection**, and it's what the Task 4 check runs on `pc2`:

```bash on:pc2
arping -D -c2 -w3 -I eth1 192.168.10.12
```

`Received 0 response(s)` means no one else claims it. Before your fix, `pc3` answered. Dynamic Host
Configuration Protocol (DHCP) clients are asked to make a similar check on each address they're
given (`basics-dhcp-frr`).

> **Think about it:** ARP believes any reply. What could a program on `pc3` do to `pc1`'s traffic
> to `r1` by sending a gratuitous ARP for `192.168.10.1` with its own MAC? Which entry from Part 3
> would stop it?

## Implementation notes

- `sw1` is a Linux bridge. It forwards frames by MAC address only, which is why it needs no IP
  address. It also learns which MAC is on which port, which is why Part 2's reply didn't reach `pc3`.
- Linux hosts keep their own ARP settings in `/proc/sys/net/ipv4/neigh/eth1/`: `base_reachable_time_ms`
  (30000) and `delay_first_probe_time` (5) are the timers in Part 3's diagram. Windows and macOS age
  their caches on similar timescales, and `arp -a` lists the cache on both.
- `r1` runs FRR, which leaves the neighbour table to the Linux kernel, so its timers are the same
  files under `/proc/sys/net/ipv4/neigh/eth1/`. The kernel adds an entry for the sender of a request
  aimed at one of its own addresses, which is how `r1` learned `pc1` in Part 2. It doesn't create
  entries from other ARP traffic it overhears (`arp_accept` is `0`), but it does update an entry it
  already has.
- This lab's PCs are containers that forward IP packets like a router would. That doesn't change
  anything in the tasks, but a real PC wouldn't.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-ethernet-arp-frr
```

## Further consideration

1. A LAN has 2,000 PCs and every one asks for the gateway about once a minute. How many broadcast
   frames does each PC receive per second, and what does that say about how big one LAN should be?
2. Many routers keep ARP entries for four hours, a Linux PC (and `r1`) only about 30 seconds. What goes wrong with each
   choice when a server is replaced by a new one with the same IP address?
3. A permanent entry stops a fake ARP reply on one PC. Why doesn't that scale to a whole office, and
   where else could the protection live (hint: the switch sees every ARP)?
4. Two PCs share an address and the gratuitous ARP from Task 4 makes every cache point to `pc2`.
   What happens a minute later if `pc3` is still misconfigured?

## Reference

- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP, the packet format and how a receiver merges the sender's addresses (Parts 1 and 2)
- [RFC 1122 §2.3.2.1](https://www.rfc-editor.org/rfc/rfc1122#section-2.3.2.1): ARP cache validation, why entries must age (Part 3)
- [RFC 5227](https://www.rfc-editor.org/rfc/rfc5227): IPv4 address conflict detection, probes and announcements (Part 4)
- [RFC 9542 §2](https://www.rfc-editor.org/rfc/rfc9542#section-2): the structure of 48-bit MAC addresses, the group and local bits (Part 1)
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): Linux neighbour states and timers (Part 3)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): reading and setting the Linux ARP cache (Parts 3 and 4)
