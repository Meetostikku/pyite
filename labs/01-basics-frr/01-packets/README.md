# What's inside a packet

## Scenario

`client` wants a web page from `web`. Between them are two routers, `r1` and `r2`. Everything is
already configured and working.

Your job is to look inside the traffic: open real packets, follow one across both routers, and
see what changes on the way. No configuration needed. By the end you'll be able to read a capture
and say what every part of a packet is for.

| Node | Role | Addresses |
|---|---|---|
| `client` | a computer on a local area network (LAN) | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | router (FRR) | eth1 `192.168.1.1/24` → client; eth2 `10.0.0.0/31` → r2 |
| `r2` | router (FRR) | eth1 `10.0.0.1/31` → r1; eth2 `198.51.100.1/24` → web |
| `web` | a server on another LAN | `198.51.100.10/24`, gateway `198.51.100.1` |

The `r2`–`web` link has a smaller maximum packet size (1400 bytes) than the others (1500).
Part 4 is about why that matters.

## Concepts for this lab

Before opening a capture, it helps to know the four building blocks you are about to see on the
wire. For the full background with worked examples, see `basics-reading-headers-encapsulation`.

### Encapsulation and protocol tags

Networks move data by wrapping it in nested headers, one per layer: application data goes inside a
Layer 4 **transport** header (Transmission Control Protocol, TCP, or User Datagram Protocol, UDP),
which goes inside a Layer 3 **Internet Protocol version 4 (IPv4)** header, which goes inside a
Layer 2 **Ethernet II** frame. Each outer header carries a field that names what sits directly
inside it so the receiver knows how to decode the next layer:

- **Ethernet EtherType (2 bytes):** `0x0800` means IPv4; `0x0806` means Address Resolution Protocol
  (ARP); `0x86DD` means IPv6.
- **IPv4 Protocol (1 byte):** `1` means Internet Control Message Protocol (ICMP); `6` means TCP;
  `17` means UDP.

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

An Ethernet II header is always **14 bytes** (6-byte destination Media Access Control, MAC,
address; 6-byte source MAC; 2-byte EtherType), followed by 46–1,500 bytes of payload and a 4-byte
Frame Check Sequence (FCS) checksum that the network card verifies and strips.

### End-to-end IP vs hop-by-hop MAC, and the IPv4 header

A **MAC address** (48 bits, 6 hexadecimal bytes like `aa:c1:ab:de:55:90`) only works on a single
wire. An **IPv4 address** (32 bits, 4 decimal octets like `192.168.1.10`) identifies the sender and
final destination across any number of routers. When `client` sends a packet to `web`, `client`
cannot put `web`'s MAC on the frame because `web` is on a different wire — it puts its gateway
router `r1`'s MAC instead, discovered via **ARP**.

Every standard IPv4 header is **20 bytes** (Request for Comments, RFC, 791). Four fields matter
most in this lab:

- **Total Length (16 bits):** size of the entire IPv4 packet (header plus payload) in bytes.
- **Flags (3 bits) and Fragment Offset (13 bits):** bit 1 of Flags is the **Don't Fragment (DF)**
  bit; when set, routers must drop oversized packets rather than fragmenting them.
- **Time to Live (TTL, 8 bits):** a hop counter (Linux starts at `64`, Windows at `128`, many
  routers at `64` or `255`). Every router subtracts `1`, recomputes the 16-bit **Header Checksum**
  (which protects only the IPv4 header), and drops the packet with an ICMP **Time Exceeded** (Type
  11, Code 0) message if TTL hits `0` (RFC 1812 §5.3.1).
- **Source and Destination IP (32 bits each):** unchanged end to end across `r1` and `r2`.

```figure
type: header
title: IPv4 header without options (RFC 791)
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

### Ports, TCP handshakes and UDP datagrams

Layer 4 **port numbers** (0–65535) deliver packets to the right program on a host. The Internet
Assigned Numbers Authority (IANA, RFC 6335 §6) defines well-known ports `0`–`1023` (such as `22`
Secure Shell, `53` Domain Name System, `80` Hypertext Transfer Protocol), registered ports
`1024`–`49151` (such as `8080`), and ephemeral client ports `49152`–`65535` (Linux uses
`32768`–`60999` by default). Each conversation is uniquely identified by its 5-tuple: `(protocol,
source IP, source port, destination IP, destination port)`.

**TCP** (RFC 9293, 20-byte header) opens a connection with a three-way handshake (`SYN` → `SYN,
ACK` → `ACK`) and replies with **`RST`** (reset) if nothing listens on the destination port.
**UDP** (RFC 768, 8-byte header: source port, destination port, length, checksum) sends single
datagrams with no handshake and no retransmission.

### Maximum Transmission Unit (MTU) and Path MTU Discovery

Every link has a **Maximum Transmission Unit (MTU)** — the largest IP packet (header plus payload)
it can carry in one frame, normally **1,500 bytes** on Ethernet. Because headers come out of that
budget, a 1,500-byte link carries at most 1,472 bytes of ICMP payload (1,500 − 20 IPv4 − 8 ICMP) or
1,460 bytes of TCP payload (1,500 − 20 IPv4 − 20 TCP, the **Maximum Segment Size, MSS**). When a
router hits a narrower link with the DF bit set, it drops the packet and sends **ICMP Destination
Unreachable — Fragmentation Needed** (Type 3, Code 4) carrying the **Next-Hop MTU** (RFC 1191). The
sender caches that limit (**Path MTU Discovery, PMTUD**) and shrinks future packets to fit.

## Before you start

Nothing. This is the first lab. You'll need two things from the interface:

- **Terminals.** Click a node to open its terminal. On `client` and `web` that's a Linux shell.
- **Capture.** Pick a link and watch the packets crossing it, decoded. Set the decode menu to
  **Every layer** to see each header in full.

The four tasks ask you to find something and write it into a file on `client`, under
`/root/answers/`. The checks read those files.

## Part 1 — Envelopes inside envelopes

### The idea

Every computer on a network has two kinds of address, and you need both to read a packet:

| | Media Access Control (MAC) address | Internet Protocol (IP) address |
|---|---|---|
| Looks like | `aa:c1:ab:de:55:90` | `192.168.1.10` |
| Size | 48 bits, written as 6 bytes in hexadecimal (0–9, a–f) | 32 bits, written as 4 numbers from 0 to 255 |
| Who sets it | built into the network card at the factory | configured, by hand or automatically |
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
office puts it in a sack labelled with the *next* sorting office only. At each office the sack is
thrown away and a new one is labelled for the next leg.

| Layer | Envelope | Question it answers | In this lab |
|---|---|---|---|
| 2, link | **Ethernet** frame | Which box on *this wire* gets it next? | MAC addresses, changed every hop |
| 3, network | **IP** packet | Which computer is it finally for? | `192.168.1.10` → `198.51.100.10`, kept end to end |
| 4, transport | **Transmission Control Protocol (TCP)** or **User Datagram Protocol (UDP)** segment | Which program on that computer? | port numbers, e.g. 80 for the web server |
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
handwriting, so a router can read the address in a few nanoseconds.

<details class="deeper"><summary>Going deeper: the IPv4 header, field by field</summary>

Every IPv4 packet starts with this 20-byte header. Each row is 32 bits. You'll meet most of these
fields in later labs: Differentiated Services Code Point (DSCP) and Explicit Congestion
Notification (ECN) in QoS, Time to Live (TTL) in Part 2, the flags (Don't Fragment) in Part 4, and
the protocol number everywhere.

```figure
type: header
title: IPv4 header without options (RFC 791)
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

The numbers come from the Open Systems Interconnection (OSI) model, a seven-layer reference model from the 1980s. Layer 1 is the
physical signal on the wire. Layers 5 and 6 (session and presentation) never became separate
headers on the Internet: applications handle those jobs themselves. The TCP/IP model used in
practice has four layers (link, internet, transport, application), but engineers still say
"layer 2" and "layer 3" from OSI.

Internet Control Message Protocol (ICMP), which ping uses, sits inside IP like a transport protocol, but it carries messages *about*
the network (echo, "time exceeded", "too big") rather than application data.

</details>

### See it

Open **Capture** on the `client`–`r1` link, pick the **ICMP** preset and **Every layer**. Then ping
`web`, or run **Ping web three times** from the **Tests** panel:

```bash on:client
ping -c3 198.51.100.10
```

Open one *Echo (ping) request*. Here it is, trimmed (your MAC addresses will differ):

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

Each envelope says what's inside the next one: Ethernet's `Type: IPv4`, then IP's
`Protocol: ICMP`. That's how a receiver knows how to open the next layer.

**Predict:** the IP destination is `web`. Whose MAC address is the Ethernet destination? Compare it
with these:

```bash on:client
ip -br link show eth1
ip neigh
```

In `ip -br link show eth1`, the columns are interface name, link state (`UP`), the interface's own
MAC address, and interface flags (`BROADCAST,MULTICAST,UP,LOWER_UP`). In `ip neigh`, each line maps
a neighbour's IPv4 address on `dev eth1` to its learned `lladdr` (link-layer MAC address) and cache
state (`REACHABLE` or `STALE`).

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
Ethernet destination it needs the gateway's *MAC* address. It finds it with **ARP** (Address
Resolution Protocol), by shouting a question to everyone on the wire:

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

`ff:ff:ff:ff:ff:ff` is the **broadcast** MAC address: every device on the wire accepts it. Only the
owner of `192.168.1.1` answers. `client` stores the answer in its **ARP cache**, which is what
`ip neigh` printed, so it doesn't have to ask before every packet. Capture with the **ARP** filter
and run `ip neigh flush dev eth1` on `client` before pinging to watch the exchange.

The next lab is about how `client` decided `web` was "not on my wire" in the first place.

## Part 2 — What a router changes

### The idea

A router opens the outer envelope, reads the IP address, and decides where to send the packet next.
Then it puts the packet in a **new** Ethernet frame for the next wire. The IP packet inside
travels on almost untouched.

The "almost" is the **TTL** (time to live). Every router subtracts one from it, and a router that
takes it to zero throws the packet away. It's a safety valve: if a mistake makes routers pass a
packet round in a circle, the TTL kills it instead of letting it loop forever.

```show
title: One ping, three wires
text: The IP addresses stay the same end to end. The MAC addresses change on every wire, and the TTL drops by one at each router.
live: {link: "client:eth1", filter: "icmp or icmp6", label: "echo", color: "#e8590c"}
simulate:
  - {from: client, to: r1, label: "to r1's MAC · TTL 64", color: "#e8590c"}
  - {from: r1, to: r2, label: "to r2's MAC · TTL 63", at: 0.8, color: "#e8590c"}
  - {from: r2, to: web, label: "to web's MAC · TTL 62", at: 1.6, color: "#e8590c"}
```

**Predict:** what TTL does the request have when it reaches `web`?

**Task 2.** Capture on the `r2`–`web` link, ping again, and write the TTL `web` sees into
`/root/answers/ttl`.

```bash on:client
echo <the TTL> > /root/answers/ttl
```

### What happened

`client` sent the ping with TTL 64. `r1` and `r2` each took one off, so `web` saw **62**. The
replies show `ttl=62` too, for the same reason in the other direction: `web` also starts at 64.

On the `r2`–`web` capture, the MAC addresses are completely different from Part 1's, while the
IP addresses are exactly the same. Each router built a new frame for its own wire.

### What if the TTL runs out?

Send a ping that can only survive one router:

```bash on:client
ping -c1 -t 1 198.51.100.10
```

```text
From 192.168.1.1 icmp_seq=1 Time to live exceeded
```

`r1` took the TTL to zero, dropped the packet, and sent back an ICMP "time exceeded" message with
its own address. That's exactly how **traceroute** works. It sends packets with TTL 1, then 2,
then 3, and lists who complains at each step. Run **Trace the path to web** from the Tests panel
to see it.

## Part 3 — Ports: many services, one address

### The idea

An IP address gets a packet to a computer. A **port** gets it to the right program on that
computer. One server can run a web server on port 80, Secure Shell (SSH) on port 22 and Domain Name System (DNS) on port 53 at the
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
| 80 | TCP | Hypertext Transfer Protocol (HTTP), the web |
| 443 | TCP (and UDP) | HTTP Secure (HTTPS), the encrypted web |

The **source port** says where the answer should go back to. The client's operating system picks
a random free ephemeral port for each connection — IANA reserves `49152`–`65535` (RFC 6335 §6), and
Linux uses `32768`–`60999` by default. That's how one laptop can have twenty browser
tabs open to the same server: every connection has its own source port, so replies never get mixed
up.

There are two common transport protocols, and they behave very differently:

| | TCP | UDP |
|---|---|---|
| Before sending | a three-packet handshake: Synchronise (SYN), SYN-ACK, Acknowledgement (ACK) | nothing, it just sends |
| Lost data | noticed and resent | gone |
| Used by | the web, SSH, mail | DNS, voice, video, games |

Why would anyone want a protocol that loses data? Because resending takes time. On a voice call, a
word that arrives half a second late is worse than a tiny gap, so the app would rather skip it. And
a DNS question fits in one packet: if no answer comes, the app simply asks again, which is quicker
than setting up a TCP connection first.

### See it

Capture on the `r2`–`web` link with no preset, then run **Fetch web's page** and **Send one UDP
message** from the Tests panel:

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
number, and called it malformed. A port number is a convention, not a guarantee of what's inside.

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
handshake completed. If a firewall had silently dropped the SYN instead, `curl` would have waited
until it timed out, so a quick refusal and a slow timeout point at different problems.

## Part 4 — How big can a packet be?

### The idea

Every link has a **maximum transmission unit** (MTU), the biggest IP packet it can carry. On
Ethernet it's usually 1500 bytes. A path is only as roomy as its tightest link, like a lorry route
under a low bridge.

If a packet is too big, a router either breaks it into fragments or, if the sender set the
**Don't Fragment** (DF) bit, drops it and sends back an ICMP "fragmentation needed" message giving
the size that fits. Modern systems set DF and use those messages to find the path's limit. That's
called **path MTU discovery**.

### See it

`ping -s` sets the ICMP payload size. Add 8 bytes of ICMP header and 20 of IP header to get the
packet size, so `-s 1472` makes a 1500-byte packet. `-M do` sets DF:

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

`r2` (`10.0.0.1`) couldn't fit the packet onto the 1400-byte link and sent back ICMP Type 3 Code 4
("Fragmentation Needed and DF Set") carrying `Next-Hop MTU: 1400` (RFC 1191). `client` wrote the
limit down in its kernel route cache for that destination, which you can see here:

```bash on:client
ip route get 198.51.100.10
```

Read the output fields left to right: the destination IP, `via 192.168.1.1` (the gateway), `dev
eth1` (outgoing interface), `src 192.168.1.10` (chosen source IP), and on the second line `cache
expires ... mtu 1400` — the cached Path MTU learned from `r2`'s ICMP error, which expires after
about 10 minutes (`net.ipv4.route.mtu_expires`, 600 s) so the host will eventually probe whether
the path widened again.

**Predict:** `r2`–`web` can carry a 1400-byte IP packet. If the IP header takes 20 bytes and the
ICMP header takes 8, what is the largest `-s` payload size that reaches `web` without fragmenting?

**Task 4.** Find the largest `-s` value that reaches `web` with `-M do`, and write it into
`/root/answers/max-payload`.

```bash on:client
echo <the largest size> > /root/answers/max-payload
```

### What happened

1400 bytes of IP packet, minus 20 for the IP header and 8 for ICMP, leaves **1372** bytes of
payload. TCP does the same sum for its own traffic. In Part 3's capture, `web` offered
`MSS=1360`: its 1400-byte MTU minus 40 bytes of IP and TCP headers.

### What if the "too big" message never arrives?

Some firewalls block all ICMP "to be safe". Then the big packet is dropped *and* the message
explaining why is dropped too. Small things like pings and the TCP handshake work, but large
transfers hang. This is a real, well-documented failure called a **PMTU black hole**: Request for Comments (RFC) 2923
describes it, and it's a classic cause of "the website loads, but the download stalls" over Virtual Private Networks (VPNs).
A later lab, `tshoot-mtu-blackholes`, breaks a network this way on purpose.

## Implementation notes

- containerlab normally gives links a 9500-byte MTU. This lab sets them to 1500, except the
  `r2`–`web` link at 1400, so the numbers match ordinary Ethernet.
- Both routers run FRRouting (FRR) on Linux. FRR works out the routes and hands them to the Linux
  kernel, and the kernel does the forwarding: it decrements the TTL and sends the ICMP errors. Every
  router does the same, whatever its make, because that behaviour is defined by IP itself (RFC 791,
  RFC 1812).
- `r1`'s route to everything beyond it is a default route to `r2` (`ip route 0.0.0.0/0 10.0.0.1`).
  The lab deletes the default route that every node gets on its management interface, `eth0`, so
  that the kernel uses `r1`'s own one.
- `web` answers on TCP 22, 80 and 443 and UDP 53 with simple test listeners, not real SSH or DNS
  servers.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-packets-frr
```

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

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): Internet Protocol, header fields, TTL, Don't Fragment (Parts 1, 2 and 4)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792): ICMP, echo, time exceeded, destination unreachable (Parts 1, 2 and 4)
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812#section-5.3.1): routers decrement TTL and send time exceeded (Part 2)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293#section-3.5): TCP connection setup and reset (Part 3)
- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335#section-6): IANA port number ranges (well-known, registered, dynamic/ephemeral) (Part 3)
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768): User Datagram Protocol (Part 3)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191): path MTU discovery (Part 4)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923): TCP problems with path MTU discovery, including black holes (Part 4)
- [IANA service name and port number registry](https://www.iana.org/assignments/service-names-port-numbers/): well-known ports (Part 3)
