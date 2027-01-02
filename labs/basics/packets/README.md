# What's inside a packet

## Introduction

**What this lab is about.** Everything a network carries travels as packets: a little data,
wrapped in one header per layer. A packet capture (a recording of every message that crossed a
link) shows those headers byte by byte. Reading one is the skill every later lab leans on, and
this lab teaches it on live traffic.

**Where it came from.** The module's first lesson, `basics-primer`, told how separate networks came
to be joined by gateways, and `basics-reading-headers-encapsulation` walks through each header
field by field. The Internet Protocol version 4 (IPv4) header you will open is the one Request for Comments (RFC) 791 defined in
1981. Part 4's path Maximum Transmission Unit (MTU) discovery came later, in 1990 (RFC 1191), and a fold there tells what hosts
did before it.

**Where this lab fits.** This is the module's first lab on the packets themselves. It follows the
reading `basics-reading-headers-encapsulation`, and `basics-reading-addressing-arp` and
`basics-ipv4-addressing` come next.

## Before you start

<!-- only: srl -->
- `basics-linux`: enough Linux to use the terminals: commands, `ip`, `ping`, `tcpdump` and writing an answer into a file. Skip it if you already use a Linux shell.
<!-- /only -->
<!-- only: frr -->
This is the first lab. It assumes only enough Linux to use the terminals: running a command, and
writing an answer into a file.
<!-- /only -->

You'll need two things from the interface:

- **Terminals.** Click a node to open its terminal. On `client` and `web` that's a Linux shell.
- **Capture.** Pick a link and watch the packets crossing it, decoded. Set the decode menu to
  **Every layer** to see each header in full.

Tasks 1, 2 and 4 ask you to find something and write it into a file on `client`, under
`/root/answers/`. Task 3 has you start a small web server on `web`. The checks read those files and
fetch that page.

## Scenario

`client` wants a web page from `web`. Between them are two routers, `r1` and `r2`. Everything is
already configured and working.

Your job is to look inside the traffic: open real packets, follow one across both routers, and
see what changes on the way. No configuration needed. By the end you'll be able to read a capture
and say what every part of a packet is for.

| Node | Role | Addresses |
|---|---|---|
| `client` | a computer on a local area network (LAN) | `192.168.1.10/24`, gateway `192.168.1.1` |
<!-- only: srl -->
| `r1` | router (SR Linux) | e1-1 `192.168.1.1/24` → client; e1-2 `10.0.0.0/31` → r2 |
<!-- /only -->
<!-- only: frr -->
| `r1` | router (FRR) | eth1 `192.168.1.1/24` → client; eth2 `10.0.0.0/31` → r2 |
<!-- /only -->
| `r2` | router (FRR) | eth1 `10.0.0.1/31` → r1; eth2 `198.51.100.1/24` → web |
| `web` | a server on another LAN | `198.51.100.10/24`, gateway `198.51.100.1` |

The `r2`–`web` link has a smaller maximum packet size (1400 bytes) than the others (1500).
Part 4 is about why that matters.

## Concepts for this lab

This lab opens real packets. Before you do, here are the four ideas you'll see on the wire. Each
Part walks through one of them gently, so this section is just the map. For the full background
with worked examples, see `basics-reading-headers-encapsulation`.

### Envelopes inside envelopes: encapsulation

A network moves data by wrapping it in headers, one per layer, like envelopes inside envelopes:

1. The application's data sits in the middle.
2. A Layer 4 **transport** header goes around it. That is either Transmission Control Protocol
   (TCP) or User Datagram Protocol (UDP).
3. A Layer 3 **Internet Protocol version 4 (IPv4)** header goes around that.
4. A Layer 2 **Ethernet II** frame goes around everything.

Each outer header has a field that names what sits directly inside it. That's how the receiver
knows how to open the next layer:

| Header | Field | Values you'll see |
|---|---|---|
| Ethernet | EtherType (2 bytes) | `0x0800` IPv4, `0x0806` Address Resolution Protocol (ARP), `0x86DD` IPv6 |
| IPv4 | Protocol (1 byte) | `1` Internet Control Message Protocol (ICMP), `6` TCP, `17` UDP |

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

An Ethernet II header is always **14 bytes**: a 6-byte destination Media Access Control (MAC)
address, a 6-byte source MAC address and the 2-byte EtherType. Then come 46 to 1,500 bytes of
payload. Last is a 4-byte Frame Check Sequence (FCS), a checksum that the network card verifies
and strips.

### Two kinds of address: MAC for one wire, IP for the whole trip

A **MAC address** is 48 bits, written as 6 hexadecimal bytes like `aa:c1:ab:de:55:90`. It only
works on a single wire.

An **IPv4 address** is 32 bits, written as 4 decimal numbers (octets) like `192.168.1.10`. It names
the sender and the final destination, across any number of routers.

So when `client` sends a packet to `web`, it can't put `web`'s MAC on the frame, because `web` is on
a different wire. It puts the MAC of its gateway router, `r1`, instead. It finds that MAC with ARP.
Part 1 shows this step by step.

### The IPv4 header

Every standard IPv4 header is **20 bytes**. The layout comes from Request for Comments (RFC) 791.
Four fields matter most in this lab:

| Field | Size | What it does |
|---|---|---|
| Total Length | 16 bits | The size of the whole IPv4 packet, header plus payload, in bytes. |
| Flags and Fragment Offset | 3 bits and 13 bits | Bit 1 of Flags is the **Don't Fragment (DF)** bit. When it is set, a router must drop a packet that is too big, not split it into fragments. |
| Time to Live (TTL) | 8 bits | A hop counter. Every router takes 1 off it. |
| Source and Destination Address | 32 bits each | Who sent the packet and who it's finally for. They don't change across `r1` and `r2`. |

The sender picks the starting TTL. Linux starts at `64` by default (ip_default_ttl holds `64` unless changed), and Microsoft's Windows 2000 documentation lists `128` (DefaultTTL). The one-byte field tops out at `255`.

Each router that forwards the packet subtracts 1. Because the header changed, the router
also recomputes the 16-bit **Header Checksum**, which protects only the IPv4 header. If the TTL
hits `0`, the router drops the packet. It sends back an ICMP **Time Exceeded** message (Type 11,
Code 0), as RFC 1812 §5.3.1 requires. Part 2 shows this happening.

```figure
type: header
title: IPv4 header without options
note: "Layout from RFC 791."
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version"}
  - {name: Internet Header Length, short: IHL, bits: 4, value: 5, about: "Header size in 32-bit words: 5 means 20 bytes"}
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic priority marking for Quality of Service"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, about: "Lets routers signal congestion without dropping"}
  - {name: Total Length, bits: 16, about: "Header plus payload, in bytes"}
  - {name: Identification, bits: 16, about: "Shared by all fragments of one original packet"}
  - {name: Reserved, short: Rsv, bits: 1, about: "Must be zero"}
  - {name: Don't Fragment, short: DF, bits: 1, about: "Set: routers must drop rather than fragment", highlight: true}
  - {name: More Fragments, short: MF, bits: 1, about: "Set on every fragment except the last"}
  - {name: Fragment Offset, bits: 13, about: "Where this fragment starts in the original packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Hop counter: each router subtracts 1", highlight: true}
  - {name: Protocol, bits: 8, about: "What is inside: 1 ICMP, 6 TCP, 17 UDP"}
  - {name: Header Checksum, bits: 16, about: "Protects the IPv4 header only"}
  - {name: Source Address, bits: 32, about: "Sender's IPv4 address"}
  - {name: Destination Address, bits: 32, about: "Final destination's IPv4 address"}
```

### Ports, TCP and UDP

An IP address gets a packet to a computer. A Layer 4 **port number**, from 0 to 65535, gets it to
the right program on that computer. The Internet Assigned Numbers Authority (IANA) splits the
numbers into three ranges (RFC 6335 §6):

| Range | Kind | Examples |
|---|---|---|
| `0`–`1023` | system (well-known) | `22` Secure Shell (SSH), `53` Domain Name System (DNS), `80` Hypertext Transfer Protocol (HTTP) |
| `1024`–`49151` | user (registered) | `8080` |
| `49152`–`65535` | dynamic (private or ephemeral) | Linux's client-side default is `32768`–`60999` |

Each conversation is identified by five values, its **5-tuple**: protocol, source IP, source port,
destination IP and destination port.

The two transport protocols behave very differently:

- **TCP** (RFC 9293) has a 20-byte header. It opens a connection with a three-way handshake:
  `SYN`, then `SYN, ACK`, then `ACK`. If nothing listens on the destination port, the answer is
  `RST` (reset).
- **UDP** (RFC 768) has an 8-byte header: source port, destination port, length and checksum. It
  sends single datagrams, with no handshake and no resending.

Part 3 has you watch both.

### How big a packet can be: MTU and Path MTU Discovery

Every link has a **Maximum Transmission Unit (MTU)**: the largest IP packet, header plus payload,
it can carry in one frame. On Ethernet it is normally **1,500 bytes**.

The headers come out of that budget. On a 1,500-byte link:

- ICMP can carry at most 1,472 bytes of payload: 1,500 − 20 (IPv4) − 8 (ICMP).
- TCP can carry at most 1,460 bytes of payload: 1,500 − 20 (IPv4) − 20 (TCP). That limit is the
  **Maximum Segment Size (MSS)**.

What if a router must send a packet onto a narrower link, and the DF bit is set? It drops the
packet. It sends back an ICMP **Destination Unreachable — Fragmentation Needed** message (Type 3,
Code 4) that carries the **Next-Hop MTU** (RFC 1191). The sender caches that limit and shrinks its
later packets to fit. This is **Path MTU Discovery (PMTUD)**, and Part 4 walks through it.

Before PMTUD, a host had no standard way to learn a path's limit, so it fell back on a small size
(a fold in Part 4 tells the story). PMTUD needed only a small change to the way routers generate one type of
ICMP message.

## Part 1 — Envelopes inside envelopes

### The idea

Every computer on a network has two kinds of address, and you need both to read a packet:

| | MAC address | IP address |
|---|---|---|
| Looks like | `aa:c1:ab:de:55:90` | `192.168.1.10` |
| Size | 48 bits, written as 6 bytes in hexadecimal (0–9, a–f) | 32 bits, written as 4 numbers from 0 to 255 |
| Who sets it | normally the manufacturer; software can also set one | configured, by hand or automatically |
| Means | "this card", wherever it is | "this computer, on this network" |
| Reaches | only devices on the **same wire** | anywhere, across any number of routers |

A MAC address is like a person's name: it identifies them but doesn't say where they are. An IP
address is like a postal address: it changes if they move, and it's what lets mail find them from
across the world. To deliver anything, you need the postal address to plan the route and the name
to hand it to the right person at the door.

A packet is data wrapped in several envelopes, one inside the other. Each envelope answers one
question for one job.

Think of posting a letter to a company in another city. The letter is your data. You put it in
an envelope addressed to the company: that address is good for the whole trip. Then the post
office puts it in a sack labeled with the *next* sorting office only. At each office the sack is
thrown away and a new one is labeled for the next leg.

| Layer | Envelope | Question it answers | In this lab |
|---|---|---|---|
| 2, link | **Ethernet** frame | Which box on *this wire* gets it next? | MAC addresses, changed every hop |
| 3, network | **IP** packet | Which computer is it finally for? | `192.168.1.10` → `198.51.100.10`, kept end to end |
| 4, transport | **TCP** or **UDP** segment | Which program on that computer? | port numbers, e.g. 80 for the web server |
| 7, application | the data | What does it say? | `GET /`, or a ping's payload |

Here is the same idea as it sits on the wire, in order. Each bar underneath shows what one
envelope covers:

```mermaid
block-beta
  columns 4
  EH["Ethernet<br/>MACs"] IH["IP<br/>addresses · TTL"] TH["TCP<br/>ports"] D["data<br/>GET /"]
  F["Ethernet frame"]:4
  space I["IP packet"]:3
  space:2 T["TCP segment"]:2
```

The analogy stops in one place. Real headers are fixed-size fields in a strict order, not
handwriting.

```show
title: client wraps one ping in its envelopes
text: Watch the envelopes go on at client, then the finished frame leave for r1.
simplifies: The ping's 56-byte payload is shown as "data"; the FCS is added by the network card and not shown in captures.
tables:
  "client: the ping being built (outermost first)":
    columns: [envelope, layer, says]
    rows: []
simulate:
  - caption: The data is the ping's payload. ICMP adds its 8-byte header saying this is an echo request.
    tables: {"client: the ping being built (outermost first)": {set: [[ICMP, "message", "type 8, echo request"], [data, "-", 56 bytes]]}}
  - caption: "IP adds its 20-byte header: source 192.168.1.10, destination 198.51.100.10, TTL 64 and Protocol 1 (ICMP). This envelope is good for the whole trip."
    tables: {"client: the ping being built (outermost first)": {set: [[IPv4, 3, "192.168.1.10 → 198.51.100.10, TTL 64"]]}}
  - caption: Ethernet adds the outer 14-byte header for this wire only, with EtherType 0x0800 (IPv4). Its destination is the next box on the wire, not web.
    tables: {"client: the ping being built (outermost first)": {set: [[Ethernet, 2, "dst: next box on this wire, 0x0800"]]}}
  - caption: The frame leaves client's eth1 for the first leg of the trip.
    send: [{from: client, to: r1, label: Eth | IP | ICMP | data, color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: the IPv4 header, field by field</summary>

This is the same header as in Concepts above. Every IPv4 packet starts with it, and each row is 32
bits. You'll meet most of these fields in later labs:

- Differentiated Services Code Point (DSCP) and Explicit Congestion Notification (ECN) in the QoS
  labs.
- TTL in Part 2.
- The flags (Don't Fragment) in Part 4.
- The protocol number everywhere.

```figure
type: header
title: IPv4 header without options
note: "Layout from RFC 791."
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version"}
  - {name: Internet Header Length, short: IHL, bits: 4, value: 5, about: "Header size in 32-bit words: 5 means 20 bytes"}
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic priority marking for Quality of Service"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, about: "Lets routers signal congestion without dropping"}
  - {name: Total Length, bits: 16, about: "Header plus payload, in bytes"}
  - {name: Identification, bits: 16, about: "Shared by all fragments of one original packet"}
  - {name: Reserved, short: Rsv, bits: 1, about: "Must be zero"}
  - {name: Don't Fragment, short: DF, bits: 1, about: "Set: routers must drop rather than fragment"}
  - {name: More Fragments, short: MF, bits: 1, about: "Set on every fragment except the last"}
  - {name: Fragment Offset, bits: 13, about: "Where this fragment starts in the original packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Hop counter: each router subtracts 1"}
  - {name: Protocol, bits: 8, about: "What is inside: 1 ICMP, 6 TCP, 17 UDP"}
  - {name: Header Checksum, bits: 16, about: "Protects the IPv4 header only"}
  - {name: Source Address, bits: 32, about: "Sender's IPv4 address"}
  - {name: Destination Address, bits: 32, about: "Final destination's IPv4 address"}
```

</details>

<details class="deeper"><summary>Going deeper: why the layers are numbered 2, 3, 4 and 7</summary>

The numbers come from the Open Systems Interconnection (OSI) model. It's a seven-layer reference
model. Layer 1 is the physical signal on the wire. Layers 5 and 6 (session and
presentation) never became separate headers on the Internet: applications handle those jobs
themselves. The TCP/IP model has four layers: link, internet, transport and
application (RFC 1122 §1.1.3). Engineers still say "layer 2" and "layer 3" from OSI, though.

ICMP, which ping uses, sits inside IP like a transport protocol. But it carries messages *about*
the network (echo, "time exceeded", "too big"), not application data.

</details>

### See it

Open **Capture** on the `client`–`r1` link, pick the **ICMP** preset and **Every layer**. Then ping
`web`, or run **Ping web three times** from the **Tests** panel:

```bash on:client
ping -c3 198.51.100.10
```

Open one *Echo (ping) request*. Here it is, trimmed (your MAC addresses will differ):

<!-- only: srl -->
```text
Ethernet II, Src: aa:c1:ab:de:55:90, Dst: 1a:5d:01:ff:00:01
    Type: IPv4 (0x0800)
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 198.51.100.10
    Total Length: 84
    Time to Live: 64
    Protocol: ICMP (1)
Internet Control Message Protocol
    Type: 8 (Echo (ping) request)
```
<!-- /only -->
<!-- only: frr -->
```text
Ethernet II, Src: aa:c1:ab:bc:92:4e, Dst: aa:c1:ab:15:7d:05
    Type: IPv4 (0x0800)
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 198.51.100.10
    Total Length: 84
    Time to Live: 64
    Protocol: ICMP (1)
Internet Control Message Protocol
    Type: 8 (Echo (ping) request)
```
<!-- /only -->

Each envelope says what's inside the next one: Ethernet's `Type: IPv4`, then IP's
`Protocol: ICMP`. That's how a receiver knows how to open the next layer.

**Predict:** the IP destination is `web`. Whose MAC address is the Ethernet destination? Compare it
with these:

```bash on:client
ip -br link show eth1
ip neigh
```

How to read them:

- `ip -br link show eth1` prints one line. Its columns are the interface name, the link state
  (`UP`), the interface's own MAC address, and the interface flags (`BROADCAST,MULTICAST,UP,LOWER_UP`).
- `ip neigh` prints one line per neighbor. Each maps a neighbor's IPv4 address on `dev eth1` to
  the MAC address learned for it (`lladdr`, the link-layer address) and the cache state
  (`REACHABLE` or `STALE`).

**Task 1.** Write the Ethernet destination address of `client`'s ping into
`/root/answers/dst-mac`:

```bash on:client
echo <the destination MAC> > /root/answers/dst-mac
```

### What happened

The destination MAC is **`r1`'s**, not `web`'s. `web` isn't on `client`'s wire, so `client` can't
hand it anything directly. `client` saw that `198.51.100.10` is outside its own subnet and sent
the frame to its gateway instead.

But `client` was only configured with the gateway's *IP* address, `192.168.1.1`. To fill in the
Ethernet destination it needs the gateway's *MAC* address. It finds it with **ARP**, by shouting a
question to everyone on the wire:

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant C as client
  participant L as whole LAN
  participant R as r1
  C->>L: who has .1.1?
  Note over C,L: to ff:ff:ff:ff:ff:ff
  R->>C: .1.1 is at 1a:5d:…
  C->>R: ping, to r1's MAC
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant C as client
  participant L as whole LAN
  participant R as r1
  C->>L: who has .1.1?
  Note over C,L: to ff:ff:ff:ff:ff:ff
  R->>C: .1.1 is at aa:c1:ab:15:7d:05
  C->>R: ping, to r1's MAC
```
<!-- /only -->

`ff:ff:ff:ff:ff:ff` is the **broadcast** MAC address: every device on the wire accepts it. Only the
owner of `192.168.1.1` answers. `client` stores the answer in its **ARP cache**, which is what
`ip neigh` printed, so it doesn't have to ask before every packet. To watch the exchange, capture
with the **ARP** filter, then run `ip neigh flush dev eth1` on `client` before pinging.

Step through that exchange as it happened before Task 1's ping:

<!-- only: srl -->
```show
title: How client found r1's MAC address
text: Step through what happened before Task 1's ping left client, starting from an empty ARP cache.
simplifies: MAC addresses are shortened. The ARP request is a broadcast; on this two-device wire only r1 hears it.
tables:
  "client: ARP cache (ip neigh)":
    columns: [IP address, MAC address, state]
    rows: []
simulate:
  - caption: "client compares 198.51.100.10 with its own 192.168.1.10/24: the first 24 bits differ, so web is not on its wire. The next hop is the gateway, 192.168.1.1."
    ports: {client:eth1: {text: "next hop .1.1", tone: info}}
  - caption: "client knows the gateway's IP but not its MAC, so it broadcasts an ARP request to ff:ff:ff:ff:ff:ff: who has 192.168.1.1?"
    send: [{from: client, to: r1, label: "ARP: who has .1.1?", color: "#1c7ed6"}]
  - caption: r1 owns 192.168.1.1 on e1-1, so it answers with a unicast ARP reply carrying its MAC. client stores it in its ARP cache.
    send: [{from: r1, to: client, label: ".1.1 is at 1a:5d:…", color: "#1c7ed6"}]
    tables: {"client: ARP cache (ip neigh)": {set: [[192.168.1.1, "1a:5d:…", REACHABLE]]}}
  - caption: Now the ping goes, in a frame whose destination MAC is r1's. The IP destination is still web.
    send: [{from: client, to: r1, label: "MAC r1 · IP web", color: "#e8590c"}]
    ports: {client:eth1: null}
```
<!-- /only -->
<!-- only: frr -->
```show
title: How client found r1's MAC address
text: Step through what happened before Task 1's ping left client, starting from an empty ARP cache.
simplifies: MAC addresses are shortened. The ARP request is a broadcast; on this two-device wire only r1 hears it.
tables:
  "client: ARP cache (ip neigh)":
    columns: [IP address, MAC address, state]
    rows: []
simulate:
  - caption: "client compares 198.51.100.10 with its own 192.168.1.10/24: the first 24 bits differ, so web is not on its wire. The next hop is the gateway, 192.168.1.1."
    ports: {client:eth1: {text: "next hop .1.1", tone: info}}
  - caption: "client knows the gateway's IP but not its MAC, so it broadcasts an ARP request to ff:ff:ff:ff:ff:ff: who has 192.168.1.1?"
    send: [{from: client, to: r1, label: "ARP: who has .1.1?", color: "#1c7ed6"}]
  - caption: r1 owns 192.168.1.1 on eth1, so it answers with a unicast ARP reply carrying its MAC. client stores it in its ARP cache.
    send: [{from: r1, to: client, label: ".1.1 is at aa:c1:ab:15:…", color: "#1c7ed6"}]
    tables: {"client: ARP cache (ip neigh)": {set: [[192.168.1.1, "aa:c1:ab:15:…", REACHABLE]]}}
  - caption: Now the ping goes, in a frame whose destination MAC is r1's. The IP destination is still web.
    send: [{from: client, to: r1, label: "MAC r1 · IP web", color: "#e8590c"}]
    ports: {client:eth1: null}
```
<!-- /only -->

The next lab is about how `client` decided `web` was "not on my wire" in the first place.

<details class="deeper"><summary>Going deeper: every field of the echo request, as Every layer shows it</summary>

The trimmed decode above hides most of the fields. Here is the whole request, outermost first, with
what each value means. Field names are as the **Capture** decoder prints them.

| Layer | Field | Value | Why that value |
|---|---|---|---|
| Ethernet | Destination, Source | `r1`'s MAC, `client`'s MAC | this wire's two ends |
| Ethernet | Type | `0x0800` | IPv4 inside |
| IPv4 | Version, Header Length | `4`, `20 bytes (5)` | no options |
| IPv4 | Differentiated Services Field | `0x00` | ordinary traffic, no priority |
| IPv4 | Total Length | `84` | 20 (IPv4) + 8 (ICMP) + 56 (ping's default data) |
| IPv4 | Identification | any number | used only if the packet is fragmented |
| IPv4 | Flags | `0x2, Don't fragment` | the sender, Linux here, set DF |
| IPv4 | Time to Live | `64` | Linux's default starting value |
| IPv4 | Protocol | `ICMP (1)` | what's inside |
| IPv4 | Header Checksum | a 16-bit value | lets `r1` detect a damaged header |
| ICMP | Type, Code | `8`, `0` | echo request (a reply is Type `0`) |
| ICMP | Identifier | a number per `ping` run | pairs replies with this `ping` process |
| ICMP | Sequence Number | `1`, `2`, `3` | the `icmp_seq` that `ping` prints |
| ICMP | Data | 56 bytes | starts with a timestamp `ping` uses to time the round trip; the rest is filler |

The decoder shows Identifier and Sequence Number twice, once read big-endian and once
little-endian. RFC 792 only says the replier copies them back, so a decoder can't know which byte
order the sending `ping` used. The big-endian value is the one in network order. On the wire the
whole frame is 98 bytes (14 + 84). It needs no padding, because it's above Ethernet's 64-byte
minimum.

<!-- only: srl -->
The MAC addresses in this lab are not manufacturer-assigned ones: containerlab and SR Linux generate them, and
their first byte has the "locally administered" bit set (`aa` and `1a` are both `xxxxxx1x` in
binary), the same kind of address a phone makes up for privacy.
<!-- /only -->
<!-- only: frr -->
The MAC addresses in this lab are not manufacturer-assigned ones: containerlab generates them, and their first
byte has the "locally administered" bit set (`aa` is `10101010` in binary), the same kind of
address a phone makes up for privacy.
<!-- /only -->

</details>

```quiz
question: "client's ping has IP destination 198.51.100.10. Why is its Ethernet destination r1's MAC?"
choices:
  - text: "web is on another subnet, so the frame goes to the gateway r1, the next box on client's wire"
    correct: true
    why: "Ethernet only reaches devices on the same wire. client delivers to r1, and r1 carries the packet on toward web."
  - text: "client couldn't find web's MAC because web's ARP reply was lost"
    why: "client never asks for web's MAC. ARP doesn't cross routers, and web isn't on client's wire."
  - text: "r1 rewrote the destination MAC as the frame passed"
    why: "client itself wrote r1's MAC; you captured it on the client–r1 link before r1 touched the frame."
```

```quiz
question: "You run `ip neigh flush dev eth1` on client, then ping web. What is the first frame on the client–r1 link?"
choices:
  - text: "An ARP request broadcast for 192.168.1.1"
    correct: true
    why: "With an empty cache, client must learn the gateway's MAC before it can build the ping's frame."
  - text: "An ARP request broadcast for 198.51.100.10"
    why: "client ARPs for its next hop, the gateway, never for a far destination."
  - text: "The ping itself, sent to the broadcast MAC"
    why: "IP packets aren't broadcast to find a host; client waits for ARP to give it r1's MAC first."
```

## Part 2 — What a router changes

### The idea

A router opens the outer envelope, reads the IP address, and decides where to send the packet next.
Then it puts the packet in a **new** Ethernet frame for the next wire. The IP packet inside
travels on almost untouched.

The "almost" is the **TTL**. Every router subtracts one from it, and a router that
takes it to zero throws the packet away. It's a safety valve: if a mistake makes routers pass a
packet round in a circle, the TTL kills it instead of letting it loop forever.

**Predict:** what TTL does the request have when it reaches `web`?

**Task 2.** Capture on the `r2`–`web` link, ping again, and write the TTL `web` sees into
`/root/answers/ttl`.

```bash on:client
echo <the TTL> > /root/answers/ttl
```

<!-- only: srl -->
```show
title: One ping, three wires
text: The IP addresses stay the same end to end. The MAC addresses change on every wire, and the TTL drops by one at each router.
live: {link: "client:eth1", filter: "icmp or icmp6", label: "echo", color: "#e8590c"}
simulate:
  - caption: "client sends the echo request out of eth1. web, 198.51.100.10, is on another network, so the frame's destination MAC is r1's, its gateway. The TTL starts at 64."
    send:
      - from: client
        to: r1
        label: "dst MAC r1 · TTL 64"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: client's MAC, Destination MAC: "r1 e1-1 (1a:5d:…)", Source IP: 192.168.1.10, Destination IP: 198.51.100.10, TTL: 64}
        tag: [Destination MAC, TTL]
  - caption: "r1 strips the Ethernet header, takes 1 off the TTL and builds a new frame for the next wire: source MAC its own e1-2, destination MAC r2's eth1. The IP addresses don't change."
    send:
      - from: r1
        to: r2
        label: "dst MAC r2 · TTL 63"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: r1 e1-2, Destination MAC: r2 eth1, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, TTL: 63}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Destination MAC, TTL]
  - caption: "r2 does the same on its egress interface eth2: a new frame addressed to web's MAC, TTL 62. End to end, only the MAC addresses and the TTL changed."
    send:
      - from: r2
        to: web
        label: "dst MAC web · TTL 62"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: r2 eth2, Destination MAC: web eth1, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, TTL: 62}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Destination MAC, TTL]
```
<!-- /only -->
<!-- only: frr -->
```show
title: One ping, three wires
text: The IP addresses stay the same end to end. The MAC addresses change on every wire, and the TTL drops by one at each router.
live: {link: "client:eth1", filter: "icmp or icmp6", label: "echo", color: "#e8590c"}
simulate:
  - caption: "client sends the echo request out of eth1. web, 198.51.100.10, is on another network, so the frame's destination MAC is r1's, its gateway. The TTL starts at 64."
    send:
      - from: client
        to: r1
        label: "dst MAC r1 · TTL 64"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: client's MAC, Destination MAC: "r1 eth1", Source IP: 192.168.1.10, Destination IP: 198.51.100.10, TTL: 64}
        tag: [Destination MAC, TTL]
  - caption: "r1 strips the Ethernet header, takes 1 off the TTL and builds a new frame for the next wire: source MAC its own eth2, destination MAC r2's eth1. The IP addresses don't change."
    send:
      - from: r1
        to: r2
        label: "dst MAC r2 · TTL 63"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: r1 eth2, Destination MAC: r2 eth1, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, TTL: 63}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Destination MAC, TTL]
  - caption: "r2 does the same on its egress interface eth2: a new frame addressed to web's MAC, TTL 62. End to end, only the MAC addresses and the TTL changed."
    send:
      - from: r2
        to: web
        label: "dst MAC web · TTL 62"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: r2 eth2, Destination MAC: web eth1, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, TTL: 62}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Destination MAC, TTL]
```
<!-- /only -->

### What happened

`client` sent the ping with TTL 64. `r1` and `r2` each took one off, so `web` saw **62**. The
replies show `ttl=62` too, for the same reason in the other direction: `web` also starts at 64.

On the `r2`–`web` capture, the MAC addresses are completely different from Part 1's, while the
IP addresses are exactly the same. Each router built a new frame for its own wire.

<details class="deeper"><summary>Going deeper: what a router does with each packet, step by step</summary>

Both routers here run the same forwarding steps for every packet (RFC 1812 §5.2 and §5.3):

1. **Accept the frame.** The destination MAC must be the ingress interface's own (or a broadcast or
   multicast it listens to), and the FCS must check out. Otherwise the frame is dropped silently.
2. **Check the IPv4 header.** Version 4, a sane header length and total length, a valid header
   checksum. A broken header is dropped silently too.
3. **Is it for me?** If the destination is one of the router's own addresses, it's handed up to the
   router's own software (that's how `r1` answers pings to `192.168.1.1`). If not, it's forwarded.
4. **Decrement the TTL.** If it reaches 0, drop the packet and send ICMP Time Exceeded to the
   source. The error carries the dropped packet's IP header and at least the first 8 bytes after
   it. Those bytes hold the ICMP identifier and sequence (or the TCP or UDP ports), so the sender
   can tell which of its packets died. That is how traceroute matches each answer to its probe.
5. **Look up the destination** with longest prefix match. No route: drop and send ICMP Destination
   Unreachable.
6. **Check the size** against the egress interface's MTU (Part 4).
7. **Resolve the next hop's MAC** with ARP, update the checksum for the new TTL, build a new
   Ethernet header and send.

Routers limit how fast they send ICMP errors, so they can't be turned into floods. A router under
load may therefore drop a packet *without* the ICMP message you expect. That's why a traceroute
line sometimes shows `*` for a healthy router.

</details>

### What if the TTL runs out?

Send a ping that can only survive one router:

```bash on:client
ping -c1 -t 1 198.51.100.10
```

```text
From 192.168.1.1 icmp_seq=1 Time to live exceeded
```

`r1` took the TTL to zero and dropped the packet. Then it sent back an ICMP "time exceeded" message
from its own address. That's exactly how **traceroute** works. It sends packets with TTL 1, then 2,
then 3, and lists who complains at each step. Run **Trace the path to web** from the Tests panel
to see it.

```show
title: Traceroute walks the TTL along client → r1 → r2 → web
text: Each probe goes one hop further before its TTL runs out.
simplifies: One probe per TTL; Linux traceroute sends three, by UDP, and times each one.
tables:
  "client: traceroute 198.51.100.10":
    columns: [hop, answered by]
    rows: []
simulate:
  - caption: TTL 1. r1 would take it to 0, so it drops the probe and sends back ICMP time exceeded from 192.168.1.1.
    send:
      - {from: client, to: r1, label: TTL 1, color: "#e8590c", drop: TTL 0}
      - {from: r1, to: client, label: time exceeded, color: "#c92a2a", at: 0.8}
    tables: {"client: traceroute 198.51.100.10": {set: [[1, "192.168.1.1 (r1)"]]}}
  - caption: TTL 2. r1 takes it to 1 and forwards it; r2 takes it to 0 and answers from 10.0.0.1, the address of its ingress interface eth1.
    send:
      - {path: [client, r1, r2], label: TTL 2, color: "#e8590c", drop: TTL 0}
      - {path: [r2, r1, client], label: time exceeded, color: "#c92a2a", at: 1.4}
    tables: {"client: traceroute 198.51.100.10": {set: [[2, "10.0.0.1 (r2)"]]}}
  - caption: TTL 3 survives both routers and reaches web, which answers. The path is mapped.
    send:
      - {path: [client, r1, r2, web], label: TTL 3, color: "#e8590c"}
      - {path: [web, r2, r1, client], label: reply, color: "#c2255c", at: 2}
    tables: {"client: traceroute 198.51.100.10": {set: [[3, "198.51.100.10 (web)"]]}}
```

```quiz
question: "You capture on the r2–web link. Compared with the client–r1 capture, what is different about the ping request?"
choices:
  - text: "The MAC addresses and the TTL; the IP addresses are the same"
    correct: true
    why: "r2 built a new frame for its own wire and each router took 1 off the TTL. The IP envelope travels end to end."
  - text: "The IP destination is now web's, before it was r1's"
    why: "The IP destination was web's all along. Only the MAC destination pointed at r1."
  - text: "Nothing: routers forward packets unchanged"
    why: "Routers rewrite the Ethernet frame on every hop and lower the TTL."
```

```quiz
question: "`ping -t 1 198.51.100.10` prints 'From 192.168.1.1 … Time to live exceeded'. Why from r1?"
choices:
  - text: "r1 is the first router; it took the TTL to 0, dropped the packet and reported it"
    correct: true
    why: "With TTL 1 the packet can't survive a single router. r1 sends the ICMP time exceeded with its own address."
  - text: "web rejected the packet and r1 passed the message on"
    why: "The packet never got past r1, so web never saw it."
  - text: "r1 blocks ping"
    why: "Without -t 1 the same ping crosses r1 and works. It's the TTL that ran out."
```

## Part 3 — Ports: many services, one address

### The idea

An IP address gets a packet to a computer. A **port** gets it to the right program on that
computer. One server can run a web server on port 80, SSH on port 22 and DNS on port 53, all at the
same address.

Think of a block of flats. The street address gets the post to the building, and the flat number
gets it to the person. A flat with nobody living in it sends the post straight back.

A port is a number from 0 to 65535, and every TCP or UDP packet carries two of them. The
**destination port** says which service it wants. Servers listen on agreed numbers, so a browser
knows to ask for port 80 without being told:

| Port | Protocol | Service |
|---|---|---|
| 22 | TCP | SSH, remote login |
| 25 | TCP | Simple Mail Transfer Protocol (SMTP), email between servers |
| 53 | UDP (and TCP) | DNS, names to addresses |
| 67, 68 | UDP | Dynamic Host Configuration Protocol (DHCP), getting an address |
| 80 | TCP | HTTP, the web |
| 443 | TCP (and UDP) | HTTP Secure (HTTPS), the encrypted web |

The **source port** says where the answer should go back to. The client's operating system picks
a random free ephemeral port for each connection. IANA sets `49152`–`65535` aside for dynamic use (RFC 6335
§6, §8.1.2), and Linux uses `32768`–`60999` by default. That's how one laptop can have twenty browser tabs
open to the same server. Every connection has its own source port, so replies never get mixed up.

There are two common transport protocols, and they behave very differently:

| | TCP | UDP |
|---|---|---|
| Before sending | a three-packet handshake: Synchronize (SYN), SYN-ACK, Acknowledgment (ACK) | nothing, it just sends |
| Lost data | noticed and resent | gone |
| Examples | the web, SSH, mail | DNS, voice, video |

Why would anyone want a protocol that loses data? Because resending takes time. On a voice call, a
word that arrives half a second late is worse than a tiny gap, so the app would rather skip it. And
a DNS question fits in one packet. If no answer comes, the app simply asks again. That's quicker
than setting up a TCP connection first.

### See it

Capture on the `r2`–`web` link with no preset. Then run **Fetch web's page (TCP port 80)** and
**Send one UDP message (port 53)** from the Tests panel:

```text
192.168.1.10 → 198.51.100.10 TCP 48628 → 80 [SYN]
198.51.100.10 → 192.168.1.10 TCP 80 → 48628 [SYN, ACK]
192.168.1.10 → 198.51.100.10 TCP 48628 → 80 [ACK]
192.168.1.10 → 198.51.100.10 HTTP GET / HTTP/1.1
198.51.100.10 → 192.168.1.10 HTTP HTTP/1.0 200 OK  (text/html)
192.168.1.10 → 198.51.100.10 DNS [Malformed Packet]
198.51.100.10 → 192.168.1.10 DNS [Malformed Packet]
```

```mermaid
sequenceDiagram
  participant C as client
  participant W as web
  Note over C,W: TCP to port 80
  C->>W: SYN
  W->>C: SYN, ACK
  C->>W: ACK
  C->>W: GET /
  W->>C: 200 OK + page
  Note over C,W: UDP to port 53
  C->>W: one datagram ("hi")
  W->>C: one datagram back
```

TCP shakes hands before a single byte of the page moves. UDP just sends one datagram and gets
one back. `client` picked a random high **source port** (48628) so the reply finds its way back
to the right program on `client`.

The UDP test sent the text `hi` to port 53. The decoder assumed it was DNS because of the port
number, and so it called the message malformed. A port number is a convention, not a guarantee of what's inside.

<details class="deeper"><summary>Going deeper: why the decoder called the UDP test "DNS", and got it wrong</summary>

Nothing in a UDP or TCP header says which application protocol is inside: there is no
"what's next" field above layer 4. A decoder such as the one behind **Capture** therefore guesses
from the port. Port 53 is registered for DNS, so it tried to read `hi` as a DNS message. It
failed, and printed `[Malformed Packet]`.

The same thing happens in reverse. A web server moved to
port 8080 is often shown as plain TCP data until you tell the decoder otherwise (Wireshark's
"Decode As").

That's worth remembering in two situations. First, a firewall that allows "port 53 because it's
DNS" allows *anything* sent to port 53. So data can be tunneled through it. Second, when a
capture shows a protocol you don't expect, check whether it's really that protocol or just that
port.

</details>

**Predict:** `web` runs nothing on port 8080. What do you think happens when `client` tries?

```bash on:client
curl -m 3 http://198.51.100.10:8080/
```

**Task 3.** Make `web` offer a web server on TCP port 8080, so that the `curl` above returns
`hello from web`. On `web`, start Python's built-in server in its web folder:

```bash on:web
cd /srv && python3 -m http.server 8080 &
```

### What happened

Before Task 3, `client`'s SYN got an immediate **RST** (reset): `web`'s operating system answered
"nobody lives here". That's "connection refused". Once a program was listening on port 8080, the
handshake completed.

If a firewall had silently dropped the SYN instead, `curl` would have waited until it timed out.
So a quick refusal and a slow timeout point at different problems.

```show
title: Port 8080 before and after Task 3
text: client's curl to web's TCP port 8080, first with nothing listening, then with Python's server.
simplifies: Sequence numbers, the HTTP request and the closing of the connection are left out.
start:
  ports: {web:eth1: {text: "8080: nobody", tone: muted}}
simulate:
  - caption: Before Task 3, client's SYN for port 8080 reaches web. Nothing listens there, so web's operating system answers at once with a RST, and curl reports connection refused.
    send:
      - {path: [client, r1, r2, web], label: "SYN :8080", color: "#1c7ed6"}
      - {path: [web, r2, r1, client], label: RST, color: "#c92a2a", at: 2}
  - caption: You start python3 -m http.server 8080 on web. Port 8080 now has a program behind it.
    ports: {web:eth1: {text: "8080: http.server", tone: ok}}
  - caption: The SYN gets a SYN-ACK, client completes the handshake with an ACK, and only then does the HTTP request go.
    send:
      - {path: [client, r1, r2, web], label: "SYN :8080", color: "#1c7ed6"}
      - {path: [web, r2, r1, client], label: "SYN, ACK", color: "#1c7ed6", at: 2}
      - {path: [client, r1, r2, web], label: ACK, color: "#1c7ed6", at: 4}
  - caption: The page comes back to client's source port, the one it picked for this connection.
    send:
      - {path: [client, r1, r2, web], label: "GET /", color: "#e8590c"}
      - {path: [web, r2, r1, client], label: hello from web, color: "#c2255c", at: 2}
```

<!-- only: srl -->
```show
title: What curl and ss said about port 8080
text: The same check on the terminals, before and after Task 3.
simplifies: From the lab's own run; curl's progress meter and the other listening ports are left out.
scene:
  - {id: cl, type: terminal, host: "root@client", prompt: "#", from: "basics-packets: curl 8.14.1 on client"}
  - {id: wb, type: terminal, host: "root@web", prompt: "#", from: "basics-packets: ss (iproute2 6.9.0) on web"}
simulate:
  - caption: Nothing listens on 8080, so web's kernel refuses at once. curl gives up after 1 ms with exit code 7, could not connect.
    run:
      cl:
        cmd: 'curl -m 3 http://198.51.100.10:8080/; echo "exit $?"'
        out: |
          curl: (7) Failed to connect to 198.51.100.10 port 8080 after 1 ms: Could not connect to server
          exit 7
        hl: {"after 1 ms": info, "exit 7": bad}
      wb:
        cmd: ss -lnt
        out: |
          State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
          LISTEN 0      5            0.0.0.0:80         0.0.0.0:*
        hl: {"0.0.0.0:80": info}
  - caption: Task 3 starts Python's web server on 8080. ss now lists a socket waiting there (LISTEN).
    run:
      wb:
        cmd: "cd /srv && python3 -m http.server 8080 & sleep 2; ss -lnt"
        out: |
          State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
          LISTEN 0      5            0.0.0.0:8080       0.0.0.0:*
          LISTEN 0      5            0.0.0.0:80         0.0.0.0:*
        hl: {"0.0.0.0:8080": ok}
  - caption: The same curl now completes the handshake and gets the page. Exit code 0.
    run:
      cl:
        cmd: 'curl -m 3 http://198.51.100.10:8080/; echo "exit $?"'
        out: |
          hello from web
          exit 0
        hl: {"hello from web": ok, "exit 0": ok}
```

<!-- /only -->
```quiz
question: "Before Task 3, curl to port 8080 failed in well under a second. What does that tell you?"
choices:
  - text: "The SYN reached web and web's operating system answered with a RST: the path works, the service is missing"
    correct: true
    why: "Only a host that got the SYN can refuse it. A quick refusal points at the service, not the network."
  - text: "A firewall dropped the SYN"
    why: "A silent drop gives no answer; curl would wait the full 3 seconds and time out."
  - text: "r1 has no route to web"
    why: "Then no SYN could reach web and no RST could come back."
```

```quiz
question: "Why does client pick a random high source port for each connection?"
choices:
  - text: "So replies come back to the right program and connection; each conversation has its own source port"
    correct: true
    why: "The reply's destination port is the client's source port. Unique ports keep twenty tabs to one server apart."
  - text: "Because ports below 1024 are blocked by firewalls"
    why: "The low ports are where servers listen. The client side just needs a free number unique to the conversation."
  - text: "So the server knows which service the client wants"
    why: "That's the destination port's job, 80 for the web here."
```

## Part 4 — How big can a packet be?

### The idea

Every link has an **MTU**, the biggest IP packet it can carry. On Ethernet it's usually 1500
bytes. A path is only as roomy as its tightest link, like a lorry route
under a low bridge.

What does a router do with a packet that is too big? It breaks it into fragments, unless the
sender set the **DF** bit. Then it drops the packet instead, and sends back an ICMP "fragmentation
needed" message giving the size that fits. Modern systems set DF and use those messages to find
the path's limit. That's called **path MTU discovery**.

<details class="deeper"><summary>Going deeper: how hosts sized packets before path MTU discovery</summary>

Before PMTUD, the practice RFC 1191 describes was to use the lesser of 576 bytes and the first-hop
MTU for any destination off the host's own subnet. That often produced datagrams smaller than the
path allowed, and some paths were still narrower than 576 ([RFC 1191
§1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

J. Mogul of Digital Equipment Corporation's Western Research Laboratory and S. Deering published the
fix as RFC 1191 in November 1990, from the MTU Discovery Working Group of the Internet Engineering
Task Force (IETF).

</details>

### See it

`ping -s` sets the ICMP payload size. To get the packet size, add 8 bytes of ICMP header and 20
of IP header. So `-s 1472` makes a 1500-byte packet. `-M do` sets DF:

```bash on:client
ping -M do -c1 -s 1472 198.51.100.10
```

```text
From 10.0.0.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)
```

Run it once more. This time `client` doesn't even send it:

```text
ping: local error: message too long, mtu=1400
```

```mermaid
sequenceDiagram
  participant C as client
  participant R2 as r2
  participant W as web
  C->>R2: 1500-byte ping, DF set
  Note over R2: next link: MTU 1400
  R2->>C: ICMP "frag needed, mtu 1400"
  Note over C: remembers 1400
  C->>R2: 1400-byte ping
  R2->>W: 1400-byte ping
  W->>C: reply
```

`r2` (`10.0.0.1`) couldn't fit the packet onto the 1400-byte link. It sent back ICMP Type 3 Code 4
("Fragmentation Needed and DF Set") carrying `Next-Hop MTU: 1400` (RFC 1191). `client` wrote the
limit down in its kernel route cache for that destination. You can see it here:

```bash on:client
ip route get 198.51.100.10
```

Read the output left to right:

| Field | Meaning |
|---|---|
| `198.51.100.10` | the destination IP |
| `via 192.168.1.1` | the gateway |
| `dev eth1` | the outgoing interface |
| `src 192.168.1.10` | the source IP chosen for this destination |
| `cache expires ... mtu 1400` (second line) | the cached path MTU, learned from `r2`'s ICMP error |

The cached value expires after 10 minutes by default (`net.ipv4.route.mtu_expires`, 600 s; the kernel's DEFAULT_MTU_EXPIRES). After that,
the host will find out again whether the path has widened.

```show
title: Path MTU discovery on client → web
text: client pings with DF set and a 1,500-byte packet. The r2–web link (r2's eth2) only takes 1,400.
simplifies: Ping sizes are total IP packet sizes; the reply is shown once. The 10-minute cache timer isn't shown.
start:
  ports: {r2:eth2: {text: MTU 1400, tone: warn}}
tables:
  "client: route cache for 198.51.100.10":
    columns: [field, value]
    rows: [[mtu, "1500 (its own link)"]]
simulate:
  - caption: "client sends a 1,500-byte packet with DF set. It fits client's link and r1's, so it reaches r2."
    send: [{path: [client, r1, r2], label: "1500 bytes, DF", color: "#e8590c"}]
  - caption: r2's egress interface eth2 only takes 1,400. DF forbids fragmenting, so r2 drops the packet and sends ICMP type 3 code 4 with Next-Hop MTU 1400, from 10.0.0.1.
    send:
      - {from: r2, to: web, label: "1500 bytes, DF", color: "#e8590c", drop: MTU 1400}
      - {path: [r2, r1, client], label: "frag needed, mtu 1400", color: "#c92a2a", at: 0.8}
  - caption: client caches MTU 1400 for web. The next big ping fails locally with message too long, before anything is sent.
    tables: {"client: route cache for 198.51.100.10": {set: [[mtu, 1400 (learned)]]}}
    ports: {client:eth1: {text: mtu 1400 cached, tone: info}}
  - caption: A packet that fits 1,400 crosses every link and web replies.
    send:
      - {path: [client, r1, r2, web], label: "≤1400 bytes, DF", color: "#e8590c"}
      - {path: [web, r2, r1, client], label: reply, color: "#c2255c", at: 2.2}
```

**Predict:** `r2`–`web` can carry a 1400-byte IP packet. If the IP header takes 20 bytes and the
ICMP header takes 8, what is the largest `-s` payload size that reaches `web` without fragmenting?

**Task 4.** Find the largest `-s` value that reaches `web` with `-M do`, and write it into
`/root/answers/max-payload`.

```bash on:client
echo <the largest size> > /root/answers/max-payload
```

### What happened

1400 bytes of IP packet, minus 20 for the IP header and 8 for ICMP, leaves **1372** bytes of
payload. TCP does the same sum for its own traffic. In Part 3's capture, `web` offered `MSS=1360`.
That's its 1400-byte MTU minus 40 bytes of IP and TCP headers.

<details class="deeper"><summary>Going deeper: the same packet without DF, and how TCP avoids the problem</summary>

If `client` cleared the DF bit, `r2` would have fragmented the 1,500-byte packet instead of
dropping it. Each fragment's data must be a multiple of 8 bytes. So with a 1,400-byte MTU, the
1,480 bytes of data split like this:

| Fragment | Data | Packet size | More Fragments | Offset (8-byte units) |
|---|---|---|---|---|
| first | 1,376 bytes | 1,396 bytes | set | 0 |
| second | the remaining 104 bytes | 124 bytes | clear | 172 |

Both share one Identification value, and only `web` puts them back together. A capture on
`r2`–`web` would show the two pieces. One on `client`–`r1` would show the one big packet.

TCP mostly never meets the problem, because each side announces its **MSS** in the handshake.
`client` offers 1,460 (its own 1,500-byte link), and `web` offers 1,360 (its 1,400-byte link). Each
side then sends segments no bigger than the *other* side's MSS. So `client` sends at most 1,360
bytes of data to `web`.

The MSS only covers the two ends' own links, though. Suppose the 1,400-byte link had been between
`r1` and `r2` instead. Both ends would have offered 1,460, and only Path MTU Discovery would have
saved the transfer.

</details>

### What if the "too big" message never arrives?

Some firewalls block all ICMP "to be safe". Then the big packet is dropped *and* the message
explaining why is dropped too. Small things like pings and the TCP handshake work, but large
transfers hang.

This failure is called a **PMTU black hole**, and RFC 2923 describes it.
It looks like "the website loads, but the download stalls". A later lab, `tshoot-mtu-blackholes`, has you track down stalled transfers like these
yourself.

<!-- only: srl -->
```show
title: The same path with ICMP blocked
text: Imagine a firewall on r1 that drops every ICMP message. This lab doesn't have one; the card shows what it would do.
simplifies: Simulated only. The firewall is drawn on r1; anywhere on the way back would do the same damage.
start:
  ports: {r2:eth2: {text: MTU 1400, tone: warn}, r1:e1-2: {text: drops ICMP, tone: bad}}
simulate:
  - caption: client sends a big packet with DF set. r2 can't fit it on eth2 and drops it, as before.
    send:
      - {path: [client, r1, r2], label: "1500 bytes, DF", color: "#e8590c"}
      - {from: r2, to: web, label: "1500 bytes, DF", color: "#e8590c", drop: MTU 1400, at: 1.4}
  - caption: r2's frag-needed message heads back, but the firewall on r1 drops it. client never learns the path's limit.
    send: [{from: r2, to: r1, label: "frag needed, mtu 1400", color: "#c92a2a", drop: ICMP blocked}]
  - caption: client resends the same big packet, and it's dropped again. Small packets still work, so the handshake succeeds and the transfer hangs. That's a PMTU black hole.
    send: [{path: [client, r1, r2], label: "1500 bytes, DF (again)", color: "#e8590c", drop: MTU 1400}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The same path with ICMP blocked
text: Imagine a firewall on r1 that drops every ICMP message. This lab doesn't have one; the card shows what it would do.
simplifies: Simulated only. The firewall is drawn on r1; anywhere on the way back would do the same damage.
start:
  ports: {r2:eth2: {text: MTU 1400, tone: warn}, r1:eth2: {text: drops ICMP, tone: bad}}
simulate:
  - caption: client sends a big packet with DF set. r2 can't fit it on eth2 and drops it, as before.
    send:
      - {path: [client, r1, r2], label: "1500 bytes, DF", color: "#e8590c"}
      - {from: r2, to: web, label: "1500 bytes, DF", color: "#e8590c", drop: MTU 1400, at: 1.4}
  - caption: r2's frag-needed message heads back, but the firewall on r1 drops it. client never learns the path's limit.
    send: [{from: r2, to: r1, label: "frag needed, mtu 1400", color: "#c92a2a", drop: ICMP blocked}]
  - caption: client resends the same big packet, and it's dropped again. Small packets still work, so the handshake succeeds and the transfer hangs. That's a PMTU black hole.
    send: [{path: [client, r1, r2], label: "1500 bytes, DF (again)", color: "#e8590c", drop: MTU 1400}]
```
<!-- /only -->

```quiz
question: "The r2–web link has MTU 1400. What is the largest TCP payload that crosses it in one packet, with no options?"
choices:
  - text: "1,360 bytes"
    correct: true
    why: "1,400 − 20 (IP) − 20 (TCP) = 1,360, the MSS web advertised in Part 3's capture."
  - text: "1,372 bytes"
    why: "That's the ICMP payload: ICMP's header is 8 bytes, TCP's is 20."
  - text: "1,460 bytes"
    why: "That's for a 1,500-byte link. The tightest link on the path sets the limit."
```

```quiz
question: "Why did the second oversized ping fail with a local error, with nothing sent at all?"
choices:
  - text: "client cached the Next-Hop MTU 1400 from r2's ICMP message, so it knows the packet can't fit"
    correct: true
    why: "That's path MTU discovery: the sender remembers the limit (ip route get shows it) and refuses to send packets that would be dropped."
  - text: "client's own link MTU changed to 1400"
    why: "client's eth1 is still 1500. The 1400 is cached per destination, in the route cache."
  - text: "r1 refused it"
    why: "Nothing left client: the error is local, printed before sending."
```

## Implementation notes

- containerlab normally gives links a 9500-byte MTU. This lab sets them to 1500, except the
  `r2`–`web` link at 1400, so the numbers match ordinary Ethernet.
<!-- only: srl -->
- `r1` runs SR Linux and `r2` runs FRR on Linux. Both decrement the TTL and send ICMP errors the
  same way, because that behavior is defined by IP itself (RFC 791, RFC 1812).
<!-- /only -->
<!-- only: frr -->
- Both routers run FRRouting (FRR) on Linux. FRR works out the routes and hands them to the Linux
  kernel, and the kernel does the forwarding: it decrements the TTL and sends the ICMP errors. Every
  router does the same, whatever its make, because that behavior is defined by IP itself (RFC 791,
  RFC 1812).
- `r1`'s route to everything beyond it is a default route to `r2` (`ip route 0.0.0.0/0 10.0.0.1`).
  The lab deletes the default route that every node gets on its management interface, `eth0`, so
  that the kernel uses `r1`'s own one.
<!-- /only -->
- `web` answers on TCP 22, 80 and 443 and UDP 53 with simple test listeners, not real SSH or DNS
  servers.

## Summary

- Data travels wrapped in headers, one per layer: a transport header, then an IP header, then an
  Ethernet frame. Each outer header names what sits inside it.
- A MAC address works on one wire; an IP address names the final destination across any number of
  routers.
- You found that the client's ping was addressed to the gateway's MAC address, not the web
  server's, because the server is on another subnet.
- A router builds a new Ethernet frame for the next wire and takes 1 off the TTL. The IP addresses
  stay the same, so your ping arrived with a TTL of 62 after two routers.
- A router that takes the TTL to zero drops the packet and reports it with an ICMP Time Exceeded
  message.
- A port selects the program on a host. When you started a server on a closed port, the immediate
  reset turned into a completed handshake.
- TCP opens a connection and resends lost data; UDP just sends each datagram.
- A path carries only what its smallest MTU allows. Subtracting the headers from 1,400 bytes gave
  you the largest ping payload that fits, 1,372 bytes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Encapsulation | Wrapping data in headers, one per layer, like envelopes inside envelopes | Envelopes inside envelopes: encapsulation |
| EtherType | The Ethernet field that names what the frame carries | Envelopes inside envelopes: encapsulation |
| MAC address | A 48-bit address that works on a single wire | Two kinds of address: MAC for one wire, IP for the whole trip |
| TTL (Time to Live) | A hop counter in the IPv4 header; every router takes 1 off it | The IPv4 header |
| Don't Fragment (DF) | The bit that tells a router to drop a packet that is too big, not split it | The IPv4 header |
| Port | A number from 0 to 65535 that gets a packet to the right program on a computer | Ports, TCP and UDP |
| 5-tuple | The five values that identify a conversation: protocol, both addresses and both ports | Ports, TCP and UDP |
| MTU (Maximum Transmission Unit) | The largest IP packet, header plus payload, that a link carries in one frame | How big a packet can be: MTU and Path MTU Discovery |
| MSS (Maximum Segment Size) | The most TCP payload that fits in one packet: the MTU minus the IP and TCP headers | How big a packet can be: MTU and Path MTU Discovery |
| Path MTU Discovery (PMTUD) | A sender learns a path's limit from ICMP errors and shrinks its packets to fit | How big a packet can be: MTU and Path MTU Discovery |
| PMTU black hole | Large transfers hang because the "too big" ICMP message is blocked | What if the "too big" message never arrives? |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check basics-packets
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check basics-packets-frr
```
<!-- /only -->

## Further consideration

1. The IP addresses stayed the same across both routers here. Name a common device that *does*
   change them on the way, and what problem it solves.
2. Why is it a good design that routers rewrite the Ethernet frame but leave the IP packet almost
   alone? What would break if every router changed the IP addresses?
3. TCP picks its segment size from the MTU at each end, but the tightest link might be in the
   middle. How does path MTU discovery cover that gap, and what does it depend on?
4. A colleague wants to block all ICMP at the edge "for security". Using Parts 2 and 4, what would
   stop working?

## Reference

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): Internet Protocol, September 1981 (Introduction), header fields, TTL, Don't Fragment (Concepts, Parts 1, 2 and 4); §2.3 and §3.2: fragmentation and reassembly (Part 4 fold)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP, echo, time exceeded, destination unreachable (Parts 1, 2 and 4)
- [RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2): §5.2–5.3: the router's forwarding steps, §5.3.1: routers decrement TTL and send time exceeded (Concepts, Part 2); §4.3.2.3: what an ICMP error quotes; §4.3.2.8: ICMP rate limiting (Part 2 fold)
- [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): §3.5: TCP connection setup and reset (Concepts, Part 3); §3.7.1: the MSS option and how each side limits its segments (Part 4 fold)
- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6): IANA port number ranges (well-known, registered, dynamic/ephemeral) (Part 3)
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html): User Datagram Protocol (Part 3)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): path MTU discovery; §1, the earlier practice of the lesser of 576 and the first-hop MTU (Introduction, Concepts, Part 4)
- [RFC 1122 §1.1.3](https://www.rfc-editor.org/rfc/rfc1122.html#section-1.1.3): the four TCP/IP layers (Part 1 fold)
- [Linux net/ipv4/route.c](https://github.com/torvalds/linux/blob/master/net/ipv4/route.c): DEFAULT_MTU_EXPIRES is 10 minutes (Part 4)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html): TCP problems with path MTU discovery, including black holes (Part 4)
- [IANA service name and port number registry](https://www.iana.org/assignments/service-names-port-numbers/): well-known ports (Part 3)
- [Wireshark ICMP dissector, `packet-icmp.c`](https://gitlab.com/wireshark/wireshark/-/blob/master/epan/dissectors/packet-icmp.c): Identifier and Sequence Number shown in both byte orders (Part 1 fold)
- [Linux ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `ip_default_ttl` default 64 (Concepts, Part 1 fold); `ip_local_port_range` default 32768–60999 (Concepts, Part 3)
- [iputils ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): 56 data bytes by default; with 16 or more bytes the data starts with a timestamp used to time the round trip (Part 1 fold)
- J. Mogul and S. Deering, ["Path MTU Discovery"](https://www.rfc-editor.org/rfc/rfc1191.html), RFC 1191, November 1990: the authors, the MTU Discovery Working Group, the small change to one ICMP message (abstract); §1, the earlier practice of 576 bytes or the first-hop MTU (Introduction, Part 4 fold)
