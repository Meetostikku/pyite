# Network layers

Engineers say things like "it's a layer 2 problem" or "that switch works at layer 3" all the time.
They're talking about the way every network splits its work into **layers**, each doing one job.
Once you see the layers, a packet capture stops being a wall of numbers: you can read it one
envelope at a time. Every lab in this course uses that skill.

## Why split the work into layers

Sending a message across the world involves many separate problems. Which program should get the
message? Which computer is it for, and which way is it? How do you put the next hop's address on
it? How do you turn it into electrical signals or radio waves? One piece of software solving all of
that would be a nightmare to build and change.

So the work is split, and each **layer** solves one problem, using the layer below it as a
service. Think of sending a parcel abroad. You write the letter and the address. The post office
handles the route between countries. A van driver handles one road. Nobody does the whole job,
and the van driver never needs to read your letter.

```mermaid
flowchart TD
  A["Application: what to say"] --> T["Transport: which program gets it"]
  T --> I["Internet: which computer, which way"]
  I --> L["Link: the next hop on this wire"]
```

The big win is that layers can change independently. Your laptop can move from Wi-Fi to an
Ethernet cable (a different link layer) without the web page you're loading noticing anything.
New applications appear every year, and they all ride on the same layers underneath.

Layering also creates a useful illusion called **peer-to-peer logical communication**. Your browser
acts as if it is talking directly to the web server; the transport layer on your laptop acts as if
it is talking directly to the transport layer on the server. In reality, every message travels down
through the layers on the sender, across the physical links and routers in between, and back up
through the matching layers on the receiver.

## The envelope story: wrapping on the way down

When a program sends data, each layer adds its own small label, called a **header**, to the front
and hands the result down. A header is just a few bytes of agreed fields, such as "sent from",
"going to" and "what's inside", in an order both ends know. This wrapping is called
**encapsulation**. It's like putting a letter in an envelope, putting that envelope in a bigger
one, and then in a sack.

Here's what happens when your browser asks a web server for a page:

1. **Application.** The browser writes the request: "please send me the home page". That's the
   letter.
2. **Transport.** The Transmission Control Protocol (TCP) adds a header saying which program it's
   for, and numbers the pieces so they can be put back in order. One server can run many programs
   at once (a website, email, file sharing), so each program listens on a number called a **port**.
   Encrypted web servers usually use port 443. It's like a flat number in a building: the street
   address gets you to the building, the flat number to the right door.
3. **Internet.** The Internet Protocol (IP) adds a header with the address of the computer it's
   from and the computer it's going to. This envelope stays the same the whole way.
4. **Link.** Ethernet or Wi-Fi adds a header with the hardware address of the *next* device on
   this wire, often your home router. This hardware address is the **Media Access Control (MAC)
   address**, built into every network interface. Ethernet also appends a 4-byte **trailer** at the
   very end, the **Frame Check Sequence (FCS)** (Institute of Electrical and Electronics Engineers,
   IEEE 802.3 §3.2.9): a checksum over the entire frame so the receiver can detect bits corrupted by
   noise on the wire and discard damaged frames.

```figure
type: stack
title: One Ethernet frame carrying a web request, in wire order (outermost first)
layers:
  - {name: Ethernet header, bytes: 14, note: "MAC addresses, EtherType", about: "Addresses the next device on this wire"}
  - {name: IPv4 header, bytes: 20, note: "IP addresses, TTL, Protocol", about: "Addresses the computers at each end (20 bytes without options)"}
  - {name: TCP header, bytes: 20, note: "ports, sequence numbers", about: "Names the programs at each end (20 bytes without options)"}
  - {name: Payload, bytes: "0-1460", note: "application data", about: "The browser's request"}
  - {name: FCS trailer, bytes: 4, note: "Frame Check Sequence", about: "Checksum so the receiver can detect corrupted frames"}
```

```mermaid
block-beta
  columns 5
  E["Ethernet"] I["IP"] T["TCP"] D["data"] C["FCS"]
  space:2 S["segment"]:2 space
  space P["packet"]:3 space
  F["frame"]:5
```

The top row is what actually goes on the wire, read from left to right: outermost header first,
checksum trailer last. Each layer has its own formal name — its **Protocol Data Unit (PDU)** — for
the bundle it produces:

- **Segment** for TCP's header plus data (or **datagram** when the User Datagram Protocol, UDP, is
  used instead of TCP).
- **Packet** once the IP header is added.
- **Frame** once the link-layer header and FCS trailer are added.

People often say "packet" for all of them, and that's fine in conversation, but knowing the exact
terms helps when reading documentation and captures.

Notice that every header takes space out of the link's capacity. A standard Ethernet link has a
**Maximum Transmission Unit (MTU)** of 1,500 bytes — the largest IP packet it can carry inside one
frame. Subtract a 20-byte Internet Protocol version 4 (IPv4) header and a 20-byte TCP header, and
at most 1,460 bytes remain for application data; add the 14-byte Ethernet header and 4-byte FCS,
and the full frame on the wire is 1,518 bytes.

At the receiving end the process runs backwards: each layer reads its own header, removes it, and
passes what's left up to the layer above. That's **decapsulation**. On the web server it goes like
this:

1. The link layer checks the FCS to confirm the bits weren't corrupted, sees its own MAC address
   in the outer header, and strips the Ethernet header and trailer.
2. The IP layer sees its own IP address as the destination, so the packet has arrived. It strips
   the IP header.
3. TCP reads the destination port, 443, and hands the data to the web server program, in the right
   order.
4. The web server program reads the request and starts building the reply, which goes back down
   through the same layers.

## How each layer knows what is inside

Decapsulation raises an obvious question: when Ethernet strips its header and hands the payload up,
how does it know whether the bytes inside are an IPv4 packet, an Internet Protocol version 6 (IPv6)
packet, or an Address Resolution Protocol (ARP) message? And when IP strips its header, how does it
know whether the payload belongs to TCP or UDP?

Every header includes a **"what's next" field** — a number that identifies the protocol wrapped
inside it. Passing payloads to the right upper-layer protocol using that field is called
**demultiplexing**:

| Layer | Field that names what's inside | Common values |
|---|---|---|
| Link (Ethernet) | **EtherType** (2 bytes) | `0x0800` = IPv4, `0x86dd` = IPv6, `0x0806` = ARP |
| Internet (IPv4 / IPv6) | **Protocol** / **Next Header** (1 byte) | `6` = TCP, `17` = UDP, `1` = Internet Control Message Protocol (ICMP) |
| Transport (TCP / UDP) | **Destination port** (2 bytes, 0–65535) | `443` = HTTPS, `22` = SSH, `53` = DNS |

Port numbers are split into three ranges by Request for Comments (RFC) 6335 §6: **well-known
ports** (`0–1023`) for standard services such as Hypertext Transfer Protocol Secure (HTTPS, 443),
Secure Shell (SSH, 22) and Domain Name System (DNS, 53); **registered ports** (`1024–49151`) for specific applications;
and **ephemeral ports** (`49152–65535`), temporary numbers a client picks for its own side of a
conversation so replies return to the right program or browser tab.

## Each layer reads only its own envelope

Here's the clever part: a device only opens as many envelopes as its job needs.

- A **switch** reads only the link layer: the MAC addresses on the outer frame (plus the FCS). It
  doesn't care what's inside.
- A **router** opens one more: it strips the link header, reads the destination IP address to
  choose the next hop, and wraps the packet in a **new** link header and FCS addressed to the next
  hop.
- Only the **destination computer** opens everything, all the way to the application data.

```mermaid
sequenceDiagram
  participant L as laptop
  participant R as router
  participant S as server
  L->>R: frame for router
  Note over R: reads IP, new frame
  R->>S: frame for server
  Note over S: opens all
```

Like a sorting office, the router reads the address on the envelope and never opens the letter.
In `basics-packets` you'll see this in a capture: the MAC addresses change on every wire, while the
IP addresses stay the same from end to end.

Two small fields in an IPv4 header *do* change at every router. First, the router subtracts 1 from
a counter called the **Time to Live (TTL)** (RFC 791 §3.1). If a routing mistake ever sends a
packet in a circle, its TTL counts down to 0, at which point the router drops it and sends an
**Internet Control Message Protocol (ICMP)** "Time Exceeded" note back to the sender so the packet
can't loop forever. Second, because changing the TTL changes the header's bytes, the router
recalculates the **IPv4 header checksum** (RFC 1812 §4.2.2.9). (IPv6 dropped the header checksum
in RFC 8200 specifically so routers only have to decrement its equivalent counter, the Hop Limit.)
Otherwise the inner envelopes pass through untouched.

Because layers only care about the header directly outside them, you can even put an entire IP
packet *inside* another IP packet — encapsulation inside encapsulation. That's **tunnelling**, and
it's how Virtual Private Networks (VPNs), Generic Routing Encapsulation (GRE) and Virtual
Extensible LAN (VXLAN) carry private networks across the Internet or across a data centre fabric.

## One request, there and back

Here's one complete trip, so you can see every layer at work. A laptop asks a web server for a
page. Between them are two routers, A and B, and three wires. Each router has one interface on
each wire it connects to, and every interface has its own addresses. They're made up but realistic:

| Device | IP address | MAC address (shortened) |
|---|---|---|
| laptop | `10.1.1.10` | `aa:…:01` |
| router A, facing the laptop | `10.1.1.1` | `aa:…:a1` |
| router A, facing B | `10.9.9.1` | `aa:…:a2` |
| router B, facing A | `10.9.9.2` | `aa:…:b1` |
| router B, facing the server | `10.2.2.1` | `aa:…:b2` |
| server | `10.2.2.80` | `aa:…:02` |

```mermaid
sequenceDiagram
  participant L as laptop
  participant A as router A
  participant B as router B
  participant S as server
  L->>A: request (TTL 64)
  A->>B: request (TTL 63)
  B->>S: request (TTL 62)
  S->>B: reply (TTL 64)
  B->>A: reply (TTL 63)
  A->>L: reply (TTL 62)
```

**On the way there.** The browser hands its request to TCP, which addresses it to port 443 on the
server. TCP also picks an ephemeral port for the laptop's side, such as 51000, so the reply can
find its way back to this browser tab. IP adds "from `10.1.1.10`, to `10.2.2.80`", Protocol `6`
(TCP), and TTL `64`. Then Ethernet adds a frame from `:01` to router A's MAC `:a1` with EtherType
`0x0800` (IPv4) and an FCS trailer.

Here is what the headers say on each of the three wires:

| Wire | Ethernet: from → to | IP: from → to (TTL) | TCP: from → to |
|---|---|---|---|
| laptop → A | `:01` → `:a1` | `10.1.1.10` → `10.2.2.80` (64) | 51000 → 443 |
| A → B | `:a2` → `:b1` | `10.1.1.10` → `10.2.2.80` (63) | 51000 → 443 |
| B → server | `:b2` → `:02` | `10.1.1.10` → `10.2.2.80` (62) | 51000 → 443 |

Read it column by column. The Ethernet addresses are different on every wire, because each router
builds a new frame for the next hop. The IP addresses and TCP ports never change: only the laptop
and the server read those. The TTL drops by 1 at each router (64 → 63 → 62), and each router
updates the IPv4 header checksum to match.

**On the way back.** The server builds the reply the same way, with every "from" and "to" swapped:
IP from `10.2.2.80` to `10.1.1.10` (starting fresh at TTL 64), TCP from port 443 to port 51000.
The routers again replace the Ethernet header at every hop. When the reply reaches the laptop, TCP
sees port 51000 and hands the page to the browser tab that asked for it.

This one table is the whole lesson in miniature: the inner envelopes are written once by the two
ends, and the outer envelope is rewritten at every hop.

## Two models: TCP/IP's four layers and OSI's seven

There are two famous ways of drawing the layers, and you'll hear both.

The **TCP/IP model** (documented in RFC 1122 §1.1.3) has four layers, the ones used above. It
describes the protocols the Internet actually runs on, and it's named after its two most important
ones.

The **Open Systems Interconnection (OSI) model** (ISO/IEC 7498-1) has seven. It was designed in the
late 1970s and 1980s by the **International Organization for Standardization (ISO)** as the plan
for a complete set of network protocols. Those protocols lost out to TCP/IP and are rarely seen
today. But the model's *numbers* stuck, because they gave everyone a shared way to say which job
they mean.

```mermaid
block-beta
  columns 2
  O7["7 Application"] A["Application"]
  O6["6 Presentation"] space
  O5["5 Session"] space
  O4["4 Transport"] T["Transport"]
  O3["3 Network"] I["Internet"]
  O2["2 Data link"] L["Link"]
  O1["1 Physical"] space
```

The left column is OSI, the right is TCP/IP. The gaps on the right aren't missing work. In TCP/IP,
the jobs of OSI layers 5 and 6 live inside the application or its libraries: **Session (layer 5)**
manages long-lived conversations such as Transport Layer Security (TLS) session resumption or
login state, while **Presentation (layer 6)** handles data formatting, character encoding,
compression and TLS encryption. **Physical (layer 1)** is the cable, fibre or radio itself:
voltages, light pulses, connectors and bit timing. TCP/IP groups it into the link layer.

(Because separating cables from frames is so handy in practice, many textbooks draw a **5-layer
hybrid model**: Physical, Data Link, Network, Transport and Application.)

| OSI number | What it does | Example |
|---|---|---|
| 1 Physical | turns bits into signals on a medium | copper cable, fibre, Wi-Fi radio, transceivers |
| 2 Data link | delivers frames to the next device on one link | Ethernet, Wi-Fi, MAC addresses, Virtual LANs (VLANs) |
| 3 Network | addresses computers and routes between networks | IPv4, IPv6, ICMP, routers |
| 4 Transport | delivers data to the right program, reliably if needed | TCP, UDP, port numbers |
| 5 Session | starts, tracks and ends application conversations | TLS session state, remote procedure sessions |
| 6 Presentation | encodes, compresses and encrypts application data | TLS encryption, text encoding, compression |
| 7 Application | the user-facing protocol and data | web pages (HTTPS), email, DNS |

## What "layer 2" and "layer 3" mean in everyday talk

When engineers use a layer number, they almost always mean the OSI number. A few phrases you'll
hear in the labs:

- **"A layer 2 switch"** forwards frames using MAC addresses only. Everything it joins is one
  local area network (LAN).
- **"A layer 3 device"** or **"layer 3 switch"** can also route: it reads IP addresses and moves
  packets between networks.
- **"It's a layer 1 problem"** means something physical: a loose cable, a dead port, a dirty fibre
  connector or mismatched link speed.
- **"Layer 2 adjacency"** means two devices share a link or a LAN and can send frames straight to
  each other, with no router in between.

Some network boxes deliberately look deeper than layer 3. A **layer 4 firewall or load balancer**
reads TCP and UDP ports to allow or block services (such as permitting port 443 while blocking
port 22) or spread traffic across servers. A **layer 7 load balancer** reads the web request itself
to send `/images` to one server and `/api` to another.

```mermaid
flowchart TD
  P{"reachable?"} -- no --> A{"link up?"}
  A -- no --> L1["layer 1"]
  A -- yes --> B{"MAC address<br/>learned?"}
  B -- no --> L2["layer 2"]
  B -- yes --> C{"IP route &<br/>gateway OK?"}
  C -- no --> L3["layer 3"]
  C -- yes --> L4["layer 4–7:<br/>port or app"]
```

That diagram is the **bottom-up** troubleshooting method: start at layer 1 (the cable) and work up
to layer 7 (the application). If the cable is dead, nothing above it can work. Experienced
engineers also use **top-down** (starting from an application error message) or
**divide-and-conquer** (testing layer 3 with a ping first — if it works, layers 1–3 are healthy
and the fault must be at layer 4 or above).

| Layer | Typical fault |
|---|---|
| 1 Physical | unplugged cable, bad transceiver, port shut down |
| 2 Data link | wrong VLAN, MAC blocked, spanning-tree loop |
| 3 Network | wrong IP address, wrong subnet mask, missing route or gateway |
| 4 Transport | firewall blocking the port, server program not listening |
| 7 Application | bad web address, expired TLS certificate, server software bug |

## Check your understanding

1. Your laptop moves from Wi-Fi to an Ethernet cable in the middle of a download. Which layer
   changed, and why doesn't the browser care?

   <details class="deeper"><summary>Answer</summary>

   The link layer (OSI layer 2, and physical layer 1) changed. The layers above it — IP, TCP and
   the browser — only use the link layer as a service, so as long as packets still get delivered
   they don't notice. (If the laptop also gets a new IP address, the download may need to restart:
   that's a layer 3 change.)

   </details>

2. A packet crosses three routers. Which header is replaced at every hop, and what changes inside
   the IPv4 header?

   <details class="deeper"><summary>Answer</summary>

   The link-layer header (Ethernet) and its FCS trailer are replaced on every wire, because they
   address the next device on that link. The IPv4 header keeps the same source and destination
   addresses end to end; only its TTL decreases by 1 at each router, and the IPv4 header checksum
   is recalculated to match.

   </details>

3. In the wire order "Ethernet, IP, TCP, data, FCS", which header is the outermost envelope, and
   what tells the receiver that IPv4 is inside Ethernet and TCP is inside IPv4?

   <details class="deeper"><summary>Answer</summary>

   Ethernet is the outermost envelope — it comes first on the wire so a switch can decide what to
   do after reading only the start of the frame. Ethernet's EtherType field (`0x0800`) says IPv4
   is inside, and IPv4's Protocol field (`6`) says TCP is inside.

   </details>

4. A colleague says "the switch is fine, it's a layer 3 problem". Where should you look?

   <details class="deeper"><summary>Answer</summary>

   At IP: addresses, subnet masks, gateways and routes. Layer 3 is the OSI network layer, the one
   routers work at.

   </details>

5. Why does anyone still talk about OSI if the Internet runs on TCP/IP?

   <details class="deeper"><summary>Answer</summary>

   Its numbering became the shared vocabulary. "Layer 2" and "layer 3" are quicker than "the
   link layer" and "the internet layer", and everyone knows what they mean.

   </details>

## Where you'll see this

- `basics-packets`: open each envelope in a real capture and watch a router replace the outer one.
- `basics-ethernet-arp`: the layer 2 envelope in detail, and how a host finds the next hop's MAC address.
- `basics-ipv4-addressing`: the layer 3 envelope: IP addresses, subnets and the gateway.
- `basics-ping-traceroute`: messages that IP itself sends back, and the TTL.
- `switching-mac-learning`: a layer 2 switch at work.
- `routing-static`: a layer 3 router at work.

## Reference

- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791#section-3.1): IPv4 header format, Protocol field, TTL and header checksum.
- [RFC 1122 §1.1.3](https://www.rfc-editor.org/rfc/rfc1122#section-1.1.3): the four-layer TCP/IP Internet architecture.
- [RFC 1812 §4.2.2.9](https://www.rfc-editor.org/rfc/rfc1812#section-4.2.2.9): router requirements for TTL decrement and IPv4 header checksum update.
- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335#section-6): TCP and UDP port number ranges (well-known, registered, dynamic/ephemeral).
- [RFC 8200 §3](https://www.rfc-editor.org/rfc/rfc8200#section-3): IPv6 header format (Next Header, Hop Limit, removal of header checksum).
- [IEEE 802.3 §3.2.9](https://standards.ieee.org/ieee/802.3/10422/): Ethernet Frame Check Sequence (FCS).
- [ISO/IEC 7498-1](https://www.iso.org/standard/20269.html): the seven-layer OSI Basic Reference Model.
