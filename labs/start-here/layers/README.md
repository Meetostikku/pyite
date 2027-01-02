# Network layers

## Introduction

**What layers are.** Engineers say things like "it's a layer 2 problem" or "that switch works at layer 3" all the time.
They're talking about the way every network splits its work into **layers**, each doing one job.
Once you see the layers, a **packet capture** (a recording of every message that crossed a link)
stops being a wall of numbers. You can read it one envelope at a time. Every lab in this course
uses that skill.

**Where this lesson fits.** This is the second lesson of the module "Before the first lab".
`start-what-a-network-is` showed the parts of a network and how a message crosses it. This lesson
shows how the work of sending that message is divided up, and `start-bits-binary-hex` and
`start-subnetting` come next.

**Where it came from.** Layers weren't always how the Internet was built. The first Transmission
Control Protocol (TCP), in the mid-1970s, was one protocol doing two jobs, and in 1977 Jon Postel
argued that it broke the principle of layering. "Where the split came from", in the first section,
tells that story right after it explains what a layer is for. "Two models", later on, tells where
the seven numbered layers engineers talk about came from.

## Before you start

This lesson builds on `start-what-a-network-is`. It assumes that you know:

- **The parts of a network.** A **host** is a device where messages start and end, and a **link**
  joins two network interfaces. "Wire" here means a link, even when it's really fiber or radio.
- **Switches and routers.** A switch joins the hosts of one local network by MAC address. A router
  joins networks and picks the next hop for each packet by IP address.
- **Clients and servers.** The client asks, and the server waits and answers.

Values that start with "0x" are hexadecimal numbers. The next lesson in this module teaches
hexadecimal; here you only need to recognize them as codes.

## Why split the work into layers

```play
zoom: next
say: >-
  Sending one message across the world means solving many separate problems. Which program should get
  the message? Which computer is it for, and which way is it? How do you put the next hop's address on
  it, and turn it into electrical signals or radio waves? One piece of software solving all of that
  would be a nightmare to build and change. So the work is split into layers. Each layer solves one
  problem, and uses the layer below it as a service. Think of sending a parcel abroad. You write the
  letter and the address. The post office handles the route between countries. A van driver handles
  one road. Nobody does the whole job, and the van driver never needs to read your letter.
mark:
  - (none)
  - "Transport: which program gets it"
  - "Internet: which computer, which way"
  - "Link: the next hop on this wire"
  - ["Application: what to say", "Transport: which program gets it", "Internet: which computer, which way", "Link: the next hop on this wire"]
  - ~
  - ~
  - (none)
  - "Application: what to say"
  - (none)
  - ~
  - ~
```

Sending a message across the world involves many separate problems. Which program should get the
message? Which computer is it for, and which way is it? How do you put the next hop's address on
it? How do you turn it into electrical signals or radio waves? One piece of software solving all of
that would be a nightmare to build and change.

So the work is split. Each **layer** solves one problem, and uses the layer below it as a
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

Layering also creates a useful illusion, called **peer-to-peer logical communication**. (It has
nothing to do with the peer-to-peer apps in `start-what-a-network-is`.) Your browser acts as if it
is talking directly to the web server. The transport layer on your laptop acts as if it is talking
directly to the transport layer on the server. In reality, every message travels down through the
layers on the sender. It crosses the links and routers in between, then climbs back up through the
matching layers on the receiver.

Layering has a price, and the Internet's own engineers have written it down. RFC 3439 has a section
titled "Layering Considered Harmful"
([RFC 3439 §3](https://www.rfc-editor.org/rfc/rfc3439.html#section-3)). It names three costs:

- Structured layering, as the RFC calls it, means each layer finishes its work before passing the
  data on, so each layer has to be optimized separately.
- Layers can duplicate each other's work, such as error recovery hop by hop and again end to end.
- Multiplexing and segmentation hide information that lower layers may need: layer N may need layer
  N-2 information, such as lower-layer packet sizes.

The authors' conclusion is that more layering frequently brings more complexity, and with it higher
operating costs. Layers are worth having, but each one has to earn its place.

<details class="deeper"><summary>Going deeper: who wrote down the cost of layering</summary>

**The cost of layering.** RFC 3439, which has the section "Layering Considered Harmful", was
published in 2002 and written by R. Bush and D. Meyer.

</details>

```play
zoom: next
say: >-
  Layering also creates a useful illusion, called peer-to-peer logical communication. It has nothing to
  do with the peer-to-peer apps from the last lesson. Your browser acts as if it is talking directly to
  the web server. The transport layer on your laptop acts as if it is talking directly to the transport
  layer on the server. In reality, every message travels down through the layers on the sender. It
  crosses the links and routers in between, then climbs back up through the matching layers on the
  receiver.
mark: [(none), ~, [browser, web server], transport, [laptop, browser], [links and routers, server, web server]]
```

```mermaid
block-beta
  columns 3
  H1["laptop"] space H2["server"]
  LA["browser"] space SA["web server"]
  LT["transport"] space ST["transport"]
  LI["internet"] space SI["internet"]
  LL["link"] M["links and routers"] SL["link"]
  LL --> M
  M --> SL
```

Here is "layers change independently" acted out: the link under a download changes, and nothing above it notices.

```play
show: next
say: >-
  The big win is that layers can change independently. Here a laptop is downloading a file from a web
  server over Wi-Fi. The browser asks for the next piece of the file, every layer adds its header, and
  the Wi-Fi link carries it. Then Wi-Fi drops, so nothing can leave over the radio. The laptop plugs in
  its Ethernet cable, a different link layer. Only the link layer changes: the IP address, the TCP
  connection and the download stay exactly as they were. The next piece arrives over the new link, and
  the browser never notices anything. It only talks to the transport layer below it. New applications
  appear every year, and they all ride on the same layers underneath.
card: [0, ~, 1, 2, 3, ~, 4, ~, ~]
mark: [(none), Wi-Fi radio, ~, no signal, Ethernet cable, ["IP 10.1.1.10", "TCP, port 51000 ↔ 443", browser download], (none), Transport, (none)]
```

```show
title: Swapping the link layer mid-download
text: The laptop has Wi-Fi and a cable to the home router. Halfway through a download, Wi-Fi drops.
simplifies: Two pieces of one download, slowed down. In real life the laptop may need a moment to bring the cable up; any piece lost in the swap is resent by TCP, which the card leaves out.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host}
    home: {at: [280, 130], label: home router}
    server: {at: [520, 130], kind: host, label: web server}
  links:
    - {a: laptop, b: home, a_if: wifi, b_if: radio, label: Wi-Fi}
    - {a: home, b: server, label: Internet}
tables:
  "laptop: what each layer is using":
    columns: [layer, using]
    rows:
      - [Application, browser download]
      - [Transport, "TCP, port 51000 ↔ 443"]
      - [Internet, "IP 10.1.1.10"]
      - [Link, Wi-Fi radio]
simulate:
  - caption: The browser asks for the next piece of the file. Every layer adds its header and the Wi-Fi link carries it.
    send: [{path: [laptop, home, server], label: next piece please, color: "#e8590c"}]
  - caption: Wi-Fi drops. The link layer is now broken, so nothing can leave over the radio.
    links: {laptop:wifi: down}
    ports: {laptop:wifi: {text: no signal, tone: bad}}
  - caption: The laptop plugs in its Ethernet cable. Only the link layer changes; the IP address, the TCP connection and the download stay exactly as they were.
    tables: {"laptop: what each layer is using": {set: [[Link, Ethernet cable]]}}
    ports: {laptop:wifi: {text: cable now, tone: ok}}
    links: {laptop:wifi: up}
  - caption: The next piece arrives over the new link. The browser never noticed, because it only talks to the transport layer below it.
    send: [{path: [server, home, laptop], label: piece 2, color: "#c2255c"}]
```

```quiz
question: "A new video-calling app comes out. Why doesn't every router on the Internet need an update before people can use it?"
choices:
  - text: "Routers only read the link and Internet layers, so a new application rides on them unchanged"
    correct: true
    why: "Each layer uses the one below as a service. A router reads the IP header to choose the next hop and never opens the application's data."
  - text: "Routers update themselves automatically from the app store"
    why: "Nothing needs updating: layering is what lets new applications run over the same routers."
  - text: "Video calls don't use routers"
    why: "They do, like all traffic between networks. The routers just don't need to understand video."
```

### Where the split came from: one protocol doing two jobs

Layers weren't always how the Internet was built. The first Transmission Control Protocol (TCP), in
the mid-1970s, was one protocol doing two jobs. It did the end-to-end work between the two hosts,
such as error control. It also did the internet packaging: its header carried the addresses and
routing information the gateways (the old name for routers) between networks needed, and TCP itself handled fragmentation,
cutting a packet that is too big for the next network into pieces.

In August 1977 Jon Postel wrote a short note to the internet project, Internet Experiment Note 2,
saying the design was violating the principle of layering. He pointed at the ARPANET, the earlier packet network of the same
research program. There, the hosts spoke a host-to-host protocol with each other, while the packet
switches in between spoke a separate hop-by-hop protocol, with a defined interface between the two.
The internet protocols, he argued, should be built the same way.

```play
zoom: next
say: >-
  Layers weren't always how the Internet was built. The first Transmission Control Protocol, TCP, in the
  mid-1970s, was one protocol doing two jobs. It did the end-to-end work between the two hosts, such as
  error control. It also did the internet packaging: its header carried the addresses and routing
  information the gateways between networks needed, and TCP itself cut packets that were too big for the
  next network into pieces. In August 1977, Jon Postel wrote a short note to the internet project, saying
  the design was violating the principle of layering. He pointed at the ARPANET, the earlier packet
  network of the same research program. There, the hosts spoke a host-to-host protocol with each other,
  while the packet switches in between spoke a separate hop-by-hop protocol, with a defined interface
  between the two. The internet protocols, he argued, should be built the same way.
mark:
  - (none)
  - "one TCP, two jobs"
  - "end to end: error control between the hosts"
  - ["one TCP, two jobs", "packaging: addresses, routing, fragmentation"]
  - "1977: this violates layering"
  - "ARPANET: host-to-host and hop-by-hop kept apart"
  - "ARPANET: host-to-host and hop-by-hop kept apart"
  - "ARPANET: host-to-host and hop-by-hop kept apart"
```

```mermaid
flowchart LR
  T["one TCP, two jobs"] --> E["end to end: error control between the hosts"]
  T --> P["packaging: addresses, routing, fragmentation"]
  P --> V["1977: this violates layering"]
  A["ARPANET: host-to-host and hop-by-hop kept apart"] --> V
```

```play
show: next
say: >-
  Here are two hosts and a gateway between their networks. Before the split, one TCP header carries both
  jobs, so the routing and fragmentation information the gateway needs sits inside TCP's own header.
card: [{still: 0}, 1]
mark: [[host A, gateway, host B], [TCP header, hosts and gateways]]
```

```show
title: One protocol split in two
text: Step through TCP before and after it was split into IP and TCP.
simplifies: One gateway stands for every network in between; the 1970s header layouts are reduced to which part each device works with.
stage:
  nodes:
    hosta: {at: [40, 130], label: host A, kind: host}
    gw: {at: [370, 130], label: gateway}
    hostb: {at: [700, 130], label: host B, kind: host}
  links: [hosta-gw, gw-hostb]
tables:
  "who works with which header":
    columns: [job, header, worked on by]
    rows:
      - [error control, TCP header, hosts]
      - ["routing, fragmentation", TCP header, hosts and gateways]
simulate:
  - caption: Before the split, one TCP header carries both jobs. The routing and fragmentation information the gateway needs sits inside it.
    send:
      - {path: [hosta, gw, hostb], label: "TCP (both jobs)", color: "#e8590c"}
  - caption: "After the split: the gateway works only with the IP header, for addressing, routing and fragmentation. Only the two hosts work with the TCP header inside it (RFC 791 and RFC 793, 1981)."
    send:
      - {path: [hosta, gw, hostb], label: "IP | TCP", color: "#e8590c"}
    tables: {"who works with which header": {set: [[error control, TCP header, hosts only], ["routing, fragmentation", IP header, every gateway]]}}
  - caption: "Packet voice showed that some losses are better handled by the application than by TCP. UDP was added beside TCP, on top of the same IP."
    send:
      - {path: [hosta, gw, hostb], label: "IP | UDP (voice)", color: "#c2255c"}
    tables: {"who works with which header": {set: [[voice, UDP header, the two hosts]]}}
```

Postel's proposal was the decision: **split the protocol in two, a hop-by-hop internet protocol that
every gateway works with, for addressing, routing and fragmentation, and a simpler end-to-end TCP
that only the two hosts work with, with a defined interface between them.** They became the Internet
Protocol (IP) and TCP, published as RFC 791 and RFC 793 in September 1981.

The split soon paid off. Experiments with packet voice showed that some packet losses are better handled by the application than by TCP, so
the User Datagram Protocol (UDP) was added beside TCP, on top of the same IP. That is the pattern
the rest of this lesson follows: each layer does one job, as a service to the layer above.

David Clark's 1988 paper on the design philosophy of the Internet protocols also explains where the
conversation's records live
([Clark, 1988](https://www.cs.princeton.edu/courses/archive/spring13/cos461/papers/clark88.pdf)). A reliable transfer needs state: how
many packets were sent, how many acknowledged. The Internet keeps that state in the two hosts at
the ends, not in the gateways in between, an approach he calls fate-sharing: it is acceptable to
lose the state only if the host it belongs to is lost at the same time.

The gateways keep no essential state about connections, so a failed gateway doesn't break the conversation, and the
traffic can take another path. The cost, he notes, is that more trust is placed in the hosts: a
badly written host implementation can hurt the network as well as itself.

```play
show: One protocol split in two
say: >-
  Postel's proposal was the decision. Split the protocol in two: a hop-by-hop internet protocol that every
  gateway works with, for addressing, routing and fragmentation, and a simpler end-to-end TCP that only the
  two hosts work with. They became the Internet Protocol, IP, and TCP, published as RFC 791 and RFC 793 in
  September 1981. The split soon paid off. Experiments with packet voice showed that some packet losses are
  better handled by the application than by TCP, so the User Datagram Protocol, UDP, was added beside TCP,
  on top of the same IP. That is the pattern the rest of this lesson follows: each layer does one job, as a
  service to the layer above.
card: [{still: 1}, 2, ~, ~, 3, ~]
mark: [(none), ["IP header", every gateway, "TCP header", hosts only], ~, ~, ["UDP header", voice, the two hosts], (none)]
```

```quiz
question: "After TCP was split into IP and TCP, why could UDP be added for packet voice without changing how gateways forward packets?"
choices:
  - text: "Gateways work only with the IP header, and the new protocol rode inside IP just as TCP did"
    correct: true
    why: "That is the point of the split: the hop-by-hop layer doesn't care which end-to-end protocol it carries."
  - text: "Packet voice didn't cross any gateways"
    why: "It crossed the same networks as everything else; the gateways simply didn't need to read anything above IP."
  - text: "UDP was built into every gateway at the same time"
    why: "UDP is used by the two hosts only, like TCP; gateways forward the IP packet that carries it."
```

<details class="deeper"><summary>Going deeper: why Clark says TCP and IP were separated</summary>

**Why TCP was split.** David Clark, who took over architectural responsibility for TCP/IP in 1981, later wrote down the
reasoning in a 1988 paper on the design philosophy of the Internet protocols, which the Defense
Advanced Research Projects Agency developed. In his account, the split came
from a goal: the Internet had to support more than one type of service.

The first misfit was a cross-Internet debugger. A debugger is needed most when the network is under stress, and
insisting on reliable delivery then may prevent any communication at all. The second was real-time
speech, where a packet that is resent arrives too late to play. That goal, Clark writes, caused TCP
and IP, which originally had been a single protocol, to be separated into two layers
([Clark, 1988](https://www.cs.princeton.edu/courses/archive/spring13/cos461/papers/clark88.pdf)).

</details>

## The envelope story: wrapping on the way down

When a program sends data, each layer adds its own small label to the front, called a
**header**, and hands the result down. A header is just a few bytes of agreed fields, such as "sent from",
"going to" and "what's inside", in an order both ends know. This wrapping is called
**encapsulation**. It's like putting a letter in an envelope, putting that envelope in a bigger
one, and then in a sack.

Here's what happens when your browser asks a web server for a page:

1. **Application.** The browser writes the request: "please send me the home page". That's the
   letter.
2. **Transport.** The Transmission Control Protocol (TCP) adds a header saying which program it's
   for. It also numbers the pieces, so they can be put back in order.
   - One server can run many programs at once (a website, email, file sharing), so each program
     listens on a number called a **port**. It's like an apartment number: the street address gets
     you to the building, the apartment number to the right door.
   - Encrypted web servers use port 443 by default
     ([RFC 9110 §4.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-4.2.2)).
3. **Internet.** The Internet Protocol (IP) adds a header with the IP address of the host it's from
   and the host it's going to. This envelope stays the same the whole way.
4. **Link.** Ethernet or Wi-Fi adds a header with the hardware address of the *next* device on
   this wire, often your home router. This hardware address is the **Media Access Control (MAC)
   address**, assigned to every network interface. The whole bundle is now called a **frame**.
   - Ethernet also adds a 4-byte **trailer** at the very end, the **Frame Check Sequence (FCS)**.
     It's a checksum over the whole bundle. The receiver uses it to detect bits damaged by noise on
     the wire, and throws damaged frames away.
   - The frame format comes from the Institute of Electrical and Electronics Engineers (IEEE) 802.3
     standard (see [Wikipedia, "Ethernet frame"](https://en.wikipedia.org/wiki/Ethernet_frame)).

Step through the laptop wrapping one request, layer by layer:

```play
show: next
say: >-
  When a program sends data, each layer adds its own small label to the front, called a header, and hands
  the result down. A header is just a few bytes of agreed fields, such as sent from, going to and what's
  inside, in an order both ends know. This wrapping is called encapsulation, like putting a letter in an
  envelope, that envelope in a bigger one, and then in a sack. Watch the laptop wrap one request for a
  web page. First, the application: the browser writes the request, please send me the home page. That's
  the letter. Next, transport: the Transmission Control Protocol, TCP, adds a header saying which program
  it's for, and numbers the pieces so they can be put back in order. One server can run many programs at
  once, like a website, email and file sharing, so each program listens on a number called a port.
  Encrypted web servers use port 443 by default. It's like an apartment number: the street address gets
  you to the building, the apartment number to the right door. Then the Internet layer: the Internet
  Protocol, IP, adds a header with the address of the host it's from and the host it's going to. This
  envelope stays the same the whole way. Last, the link layer: Ethernet or Wi-Fi adds a header with the
  hardware address of the next device on this wire, often your home router. That hardware address is the
  Media Access Control address, or MAC address, of the network interface. Ethernet also adds a 4-byte
  trailer at the very end, the Frame Check Sequence, or FCS: a checksum over the whole bundle, which is
  now called a frame. The receiver uses it to detect bits damaged by noise on the wire, and throws
  damaged frames away. The finished frame goes onto the wire, outermost header first and the FCS last.
card: [0, ~, ~, ~, 1, ~, 2, ~, ~, ~, 3, ~, 4, ~, ~, ~, 5]
mark:
  - (none)
  - ~
  - ~
  - ~
  - GET home page
  - ~
  - "51000 → 443, seq"
  - ~
  - ~
  - ~
  - "10.1.1.10 → 10.2.2.80, TTL 64"
  - ~
  - "MAC of next device, 0x0800"
  - ~
  - FCS trailer
  - ~
  - (none)
```

```show
title: Encapsulation, one envelope at a time
text: Watch the table grow as each layer adds its header, then the finished frame leave.
simplifies: Sizes are for a small request with no options; the home router between the laptop and the server is left out here.
stage:
  nodes:
    laptop: {at: [60, 130], kind: host, label: 10.1.1.10}
    server: {at: [440, 130], kind: host, label: 10.2.2.80}
  links: [{laptop-server: Ethernet}]
tables:
  "laptop: the frame being built (outermost first)":
    columns: [part, added by, says]
    rows: []
simulate:
  - caption: "Application: the browser writes the letter: please send me the home page."
    tables: {"laptop: the frame being built (outermost first)": {set: [[data, browser, GET home page]]}}
  - caption: "Transport: TCP adds a header naming the programs at each end, source port 51000 and destination port 443, and a sequence number. Data plus TCP header is a segment."
    tables: {"laptop: the frame being built (outermost first)": {set: [[TCP header, Transport, "51000 → 443, seq"]]}}
  - caption: "Internet: IP adds the source and destination host addresses and a Time to Live (TTL) hop counter, explained below. Now it's a packet."
    tables: {"laptop: the frame being built (outermost first)": {set: [[IP header, Internet, "10.1.1.10 → 10.2.2.80, TTL 64"]]}}
  - caption: "Link: Ethernet adds the next device's MAC address and EtherType 0x0800 (a code meaning an IPv4 packet is inside) at the front, and the FCS checksum at the end. Now it's a frame."
    tables: {"laptop: the frame being built (outermost first)": {set: [[Ethernet header, Link, "MAC of next device, 0x0800"], [FCS trailer, Link, checksum]]}}
  - caption: The finished frame goes onto the wire, outermost header first and the FCS last.
    send: [{from: laptop, to: server, label: Eth|IP|TCP|data|FCS, color: "#e8590c"}]
```

```play
zoom: next
say: >-
  Here is that frame in wire order, with the size of each part. The Ethernet header is 14 bytes, with the
  MAC addresses and the EtherType. The IPv4 header and the TCP header are 20 bytes each, without options.
  Then comes the payload, the application data, and the 4-byte FCS trailer at the end. Every header takes
  space out of the link's capacity. A standard Ethernet link has a Maximum Transmission Unit, or MTU, of
  1,500 bytes: the largest IP packet it can carry inside one frame. Subtract the 20-byte IPv4 header and
  the 20-byte TCP header, and at most 1,460 bytes remain for application data. Add the 14-byte Ethernet
  header and the 4-byte FCS, and the full frame on the wire is 1,518 bytes.
mark:
  - (none)
  - Ethernet header
  - [IPv4 header, TCP header]
  - [Payload, FCS trailer]
  - [Ethernet header, IPv4 header, TCP header]
  - [IPv4 header, TCP header, Payload]
  - Payload
  - [Ethernet header, IPv4 header, TCP header, Payload, FCS trailer]
```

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

```play
zoom: next
say: >-
  The top row is what actually goes on the wire, read from left to right: outermost header first,
  checksum trailer last. Each layer has its own formal name for the bundle it produces, its Protocol Data
  Unit, or PDU. TCP's header plus the data is a segment. It's called a datagram when the User Datagram
  Protocol, UDP, is used instead of TCP. Once the IP header is added, it's a packet. Once the link-layer
  header and FCS trailer are added, it's a frame. People often say packet for all of them, and that's
  fine in conversation, but the exact terms help when reading documentation and captures.
mark: [[Ethernet, IP, TCP, data, FCS], (none), segment, ~, packet, frame, [segment, packet, frame]]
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
**Maximum Transmission Unit (MTU)** of 1,500 bytes: the largest IP packet it can carry inside one
frame. Subtract a 20-byte Internet Protocol version 4 (IPv4) header and a 20-byte TCP header. At
most 1,460 bytes remain for application data. Add the 14-byte Ethernet header and the 4-byte FCS,
and the full frame on the wire is 1,518 bytes.

<details class="deeper"><summary>Going deeper: the Ethernet frame, byte by byte</summary>

The plain idea: an Ethernet frame is a fixed-format envelope with addresses at the front, a
"what's inside" number, the cargo, and a checksum at the back. Around it, the sending interface adds
a few bytes of signaling that a capture never shows.

| Part | Bytes | What it does |
|---|---|---|
| Preamble + start-of-frame delimiter | 7 + 1 | a pattern of alternating bits the receiver locks its clock onto; not in captures |
| Destination MAC | 6  | the next device on this link |
| Source MAC | 6 | the sending interface |
| (optional 802.1Q tag) | 4 | which Virtual LAN (VLAN), a separate network sharing the same switches, the frame belongs to; the switching module uses it |
| EtherType | 2 | what's inside: `0x0800` IPv4, `0x86dd` IPv6, `0x0806` Address Resolution Protocol (ARP) |
| Payload | 46–1,500 | the IP packet; padded with zeros up to 46 bytes if it's shorter |
| FCS | 4 | a 32-bit cyclic redundancy check over everything from destination MAC to payload |
| Inter-frame gap | 12 | silence the sender must leave before the next frame; not in captures |

Two numbers fall out of that table. The first is the **minimum frame**: 64 bytes
(6 + 6 + 2 + 46 + 4). It's a rule left over from the shared-cable days: the minimum payload follows from the 512-bit slot time used for collision
detection ([Wikipedia, "Ethernet frame"](https://en.wikipedia.org/wiki/Ethernet_frame)). An ARP message is only 28 bytes, so it is
padded with zeros to 46. A capture shows a 42-byte frame (14 bytes of Ethernet header plus 28).
On the wire it leaves as 60 bytes plus the 4-byte FCS.

The second is **efficiency**. A full-sized frame carries 1,460 bytes of application data out of
1,538 byte-times on the wire (1,518 + 8 + 12), about 95%. By that arithmetic alone, a "1 Gbit/s"
link can carry at most about 949 Mbit/s of TCP data (with the usual 20-byte IP and 20-byte TCP
headers). What a real path achieves also depends on the hosts, the devices on the way and the
traffic sharing it.

The EtherType field has a history. The original IEEE 802.3 standard put a *length* in those two
bytes. The older Ethernet from Digital, Intel and Xerox put a *type* there. Both survive, told apart
by value. A value of 1,500 or less is a length, followed by a Logical Link Control (LLC) header that
says what's inside. A value of 1,536 (`0x0600`) or more is an EtherType. IP over Ethernet uses the EtherType form ([RFC 894](https://www.rfc-editor.org/rfc/rfc894.html)).

</details>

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

```play
show: next
say: >-
  At the receiving end the process runs backwards. Each layer reads its own header, removes it, and
  passes what's left up to the layer above. That's decapsulation. Here the frame arrives on the web
  server's interface. The link layer checks the FCS to confirm the bits weren't corrupted, and sees its
  own MAC address in the outer header. So it strips the Ethernet header and trailer. The IP layer sees
  its own IP address, 10.2.2.80, as the destination, so the packet has arrived. It strips the IP header.
  TCP reads the destination port, 443, and hands the data to the web server program, in the right order.
  The web server program reads the request and starts building the reply, which goes back down through
  the same layers. And if one bit of a frame was flipped by noise on the cable, the FCS check fails, and
  the link layer throws the frame away before any higher layer sees it.
card: [0, ~, ~, 1, ~, 2, ~, 3, 4, ~, {still: 1}]
mark:
  - (none)
  - ~
  - ~
  - ~
  - ["bits intact?", "dst MAC = mine?"]
  - (none)
  - "dst IP = mine?"
  - (none)
  - for the web server
  - ~
  - "bits intact?"
```

```show
title: Decapsulation on the web server
text: The frame has arrived. Each layer checks its own header, removes it and passes the rest up.
simplifies: One frame and no damage, so every check passes. A frame with a bad FCS would be thrown away at the first step.
stage:
  nodes:
    laptop: {at: [60, 130], kind: host, label: 10.1.1.10}
    server: {at: [440, 130], kind: host, label: 10.2.2.80}
  links: [{laptop-server: Ethernet}]
tables:
  "server: what is left of the frame":
    columns: [part, check]
    rows:
      - [Ethernet header, "dst MAC = mine?"]
      - [IP header, "dst IP = mine?"]
      - [TCP header, "which port?"]
      - [data, "-"]
      - [FCS trailer, "bits intact?"]
simulate:
  - caption: The frame arrives on the server's interface.
    send: [{from: laptop, to: server, label: Eth|IP|TCP|data|FCS, color: "#e8590c"}]
  - caption: "Link layer: the FCS matches, so no bits were damaged, and the destination MAC is the server's own. It strips the Ethernet header and trailer."
    tables: {"server: what is left of the frame": {del: [Ethernet header, FCS trailer]}}
  - caption: "Internet layer: the destination IP 10.2.2.80 is the server's own, so the packet has arrived. It strips the IP header."
    tables: {"server: what is left of the frame": {del: [IP header]}}
  - caption: "Transport layer: TCP reads destination port 443, puts the data in order, strips its header and hands the request to the web server program."
    tables: {"server: what is left of the frame": {del: [TCP header], set: [[data, "for the web server"]]}}
```

```quiz
question: "A standard Ethernet link has an MTU of 1,500 bytes. A TCP segment travels inside an IPv4 packet with no options. What is the most application data one frame can carry?"
choices:
  - text: "1,500 bytes: that's the MTU"
    why: "The MTU is the largest IP packet, headers included. The IP and TCP headers take 40 of those 1,500 bytes."
  - text: "1,460 bytes: 1,500 minus a 20-byte IP header and a 20-byte TCP header"
    correct: true
    why: "Every header eats capacity. The Ethernet header and FCS sit outside the MTU, making the whole frame 1,518 bytes on the wire."
  - text: "1,482 bytes: 1,500 minus the 14-byte Ethernet header and 4-byte FCS"
    why: "The Ethernet header and trailer are outside the MTU, not inside it. It's the IP and TCP headers that come out of the 1,500."
```

```quiz
question: "A frame arrives at the server, but one bit was flipped by noise on the cable. What happens?"
choices:
  - text: "The link layer's FCS check fails and the frame is discarded before any higher layer sees it"
    correct: true
    why: "The FCS is a checksum over the whole frame. A mismatch means the bits can't be trusted, so the link layer drops it; TCP later notices the gap and the laptop resends."
  - text: "The IP layer fixes the flipped bit"
    why: "Neither layer repairs bits. Ethernet only detects damage and drops the frame."
  - text: "The web server receives the damaged request and shows an error"
    why: "The damaged frame never gets that far: decapsulation stops at the first failed check."
```

## How each layer knows what is inside

Decapsulation raises an obvious question. When Ethernet strips its header and hands the
**payload** (the cargo inside) up, how does it know what the bytes are? They could be an IPv4
packet, an Internet Protocol version 6 (IPv6) packet, or an Address Resolution Protocol (ARP)
message. And when IP strips its header, how does it know whether the payload belongs to TCP or UDP?

Every header includes a **"what's next" field**: a number that names the protocol wrapped inside
it. Handing each payload to the right protocol above, using that field, is called
**demultiplexing**:

```play
zoom: next
say: >-
  Decapsulation raises an obvious question. When Ethernet strips its header and hands the payload up, how
  does it know what the bytes are? They could be an IPv4 packet, an Internet Protocol version 6, or IPv6,
  packet, or an Address Resolution Protocol, or ARP, message. And when IP strips its header, how does it
  know whether the payload belongs to TCP or UDP? The answer is that every header includes a what's-next
  field: a number that names the protocol wrapped inside it. Handing each payload to the right protocol
  above, using that field, is called demultiplexing. In Ethernet the field is the 2-byte EtherType: 0x0800
  means IPv4, 0x86dd means IPv6, and 0x0806 means ARP. In IP it's the 1-byte Protocol field, called Next
  Header in IPv6: 6 means TCP, 17 means UDP, and 1 means the Internet Control Message Protocol, ICMP. In
  TCP and UDP it's the 2-byte destination port: 443 for the secure web, 22 for Secure Shell, and 53 for
  the Domain Name System.
mark:
  - (none)
  - ~
  - "0x0800 = IPv4, 0x86dd = IPv6, 0x0806 = ARP"
  - "6 = TCP, 17 = UDP, 1 = Internet Control Message Protocol (ICMP)"
  - [EtherType (2 bytes), Protocol / Next Header (1 byte), "Destination port (2 bytes, 0–65535)"]
  - ~
  - [EtherType (2 bytes), "0x0800 = IPv4, 0x86dd = IPv6, 0x0806 = ARP"]
  - [Protocol / Next Header (1 byte), "6 = TCP, 17 = UDP, 1 = Internet Control Message Protocol (ICMP)"]
  - ["Destination port (2 bytes, 0–65535)", "443 = Hypertext Transfer Protocol Secure (HTTPS), the secure web; 22 = Secure Shell (SSH); 53 = Domain Name System (DNS)"]
```

| Layer | Field that names what's inside | Common values |
|---|---|---|
| Link (Ethernet) | **EtherType** (2 bytes) | `0x0800` = IPv4, `0x86dd` = IPv6, `0x0806` = ARP |
| Internet (IPv4 / IPv6) | **Protocol** / **Next Header** (1 byte) | `6` = TCP, `17` = UDP, `1` = Internet Control Message Protocol (ICMP) |
| Transport (TCP / UDP) | **Destination port** (2 bytes, 0–65535) | `443` = Hypertext Transfer Protocol Secure (HTTPS), the secure web; `22` = Secure Shell (SSH); `53` = Domain Name System (DNS) |

Watch those three fields at work as three different frames arrive at one server:

```play
show: next
say: >-
  Watch those three fields at work, as three real frames arrive at one web server. The first is a
  question from the router next door: who has 198.51.100.10? Its EtherType, 0x0806, says ARP is inside,
  so it never reaches IP at all: the ARP code answers it. The second is a web request, the first packet
  of a connection. EtherType 0x0800 says IPv4 is inside, the IP Protocol field, 6, says TCP, and
  destination port 80 says the web server program. The third is a short UDP message. Same EtherType, but
  Protocol 17 says UDP, and destination port 53 picks the program listening there, not the web server.
  One header field decides each step. Here, tcpdump guessed DNS from port 53 alone, and called the message
  invalid, because it held only the text hi. A port is a convention, not a guarantee.
card: [0, 1, ~, 2, ~, 3, ~, 4, ~, ~]
mark: [(none), ARP question, "0x0806 (ARP)", web request, ["0x0800 (IPv4)", "6 (TCP)", "80"], UDP message, ["17 (UDP)", "53"], (none), "53", ~]
```

```show
title: Demultiplexing, one "what's next" field at a time
text: Three real frames arriving at a web server, as tcpdump decoded them. Each layer's "what's next" field decides who gets the inside.
simplifies: "From a run of the course's basics-packets lab (tcpdump -e -vv on the server's link), cut down to the one field each step reads."
scene: {type: table, from: "basics-packets: tcpdump 4.99.4 -e -n -vv on web's eth1"}
tables:
  "web: who got each frame":
    columns: [frame, EtherType, Protocol, dst port, handed to]
    rows: []
simulate:
  - caption: "A question from the router next door: who has 198.51.100.10? EtherType 0x0806 says ARP is inside, so it never reaches IP at all: the ARP code answers it."
    tables: {"web: who got each frame": {set: [[ARP question, "0x0806 (ARP)", "-", "-", the ARP code]]}}
  - caption: "A web request, the first packet of a connection (a SYN). EtherType 0x0800 says IPv4 is inside; the IP Protocol field, 6, says TCP; destination port 80 says the web server program."
    tables: {"web: who got each frame": {set: [[web request, "0x0800 (IPv4)", "6 (TCP)", "80", web server]]}}
  - caption: "A short UDP message. Same EtherType, but Protocol 17 says UDP, and destination port 53 picks the program listening there, not the web server."
    tables: {"web: who got each frame": {set: [[UDP message, "0x0800 (IPv4)", "17 (UDP)", "53", program on port 53]]}}
    mark: {"web: who got each frame": {UDP message: {Protocol: info}}}
  - caption: "One header field decides each step. tcpdump guessed DNS from port 53 alone and called the message invalid: it held only the text hi. A port is a convention, not a guarantee."
    mark: {"web: who got each frame": {UDP message: {"dst port": warn}}}
```

```play
zoom: next
say: >-
  Port numbers are split into three ranges, by RFC 6335. Well-known ports, 0 to 1023, are for standard
  services such as HTTPS on 443, SSH on 22 and DNS on 53. Registered ports, 1024 to 49151, are for
  specific applications. Ephemeral ports, 49152 to 65535, are temporary numbers a client picks for its
  own side of a conversation. That's how replies return to the right program or browser tab. Open two
  tabs to the same website, and each tab's connection uses a different ephemeral source port, so each
  reply comes back to the right tab.
mark:
  - (none)
  - ["Well-known: 0–1023", standard services]
  - ["Registered: 1024–49151", specific applications]
  - ["Ephemeral: 49152–65535", "a client's own side"]
  - "Ephemeral: 49152–65535"
  - ~
```

Port numbers are split into three ranges by Request for Comments (RFC) 6335 §6:

- **Well-known ports** (`0–1023`) are for standard services such as HTTPS (443), SSH (22) and
  DNS (53).
- **Registered ports** (`1024–49151`) are for specific applications.
- **Ephemeral ports** (`49152–65535`) are temporary numbers a client picks for its own side of a
  conversation, so replies return to the right program or browser tab.

```mermaid
block-beta
  columns 2
  W["Well-known: 0–1023"] W2["standard services"]
  R["Registered: 1024–49151"] R2["specific applications"]
  E["Ephemeral: 49152–65535"] E2["a client's own side"]
```

<details class="deeper"><summary>Going deeper: demultiplexing really uses four numbers, not one</summary>

The table says "destination port picks the program", which is true for a server waiting for new
conversations. Once a TCP conversation (a **connection**) is running, the receiving computer looks
it up by four numbers together: source address, source port, destination address, destination
port (RFC 9293 §3.4.1). That is how one web server process can hold a great many open connections,
all on port 443: each has a different client address or client port. (Memory and system settings
set the limit, not port numbers.)

So an operating system keeps two kinds of entry. A **listening socket** says "give me any new
connection to port 443". A **connected socket** says "give me segments from `10.1.1.10:51000` to
`10.2.2.80:443`". A new connection request matches the listener, which then creates a connected
socket for it; every later segment matches the connected one.

UDP has no connections, so it usually matches on destination port (and address) alone. If nothing matches at all, the receiver
answers TCP with a reset and UDP with an ICMP "port unreachable". On Linux the client's ephemeral ports come from 32768–60999 by
default, not the 49152–65535 the RFC suggests; Windows follows the RFC.

</details>

```quiz
question: "The server runs a web server on port 443 and SSH on port 22. A TCP segment arrives with destination port 22. Which field told the IP layer to give it to TCP in the first place?"
choices:
  - text: "The destination port, 22"
    why: "The port is read by TCP, one layer up. IP has to choose TCP or UDP before anyone reads a port."
  - text: "The IP header's Protocol field, 6"
    correct: true
    why: "Each layer's what's-next field names the layer above: EtherType picks IPv4, Protocol 6 picks TCP, then the port picks the program."
  - text: "The EtherType, 0x0800"
    why: "EtherType 0x0800 only says IPv4 is inside the frame. It says nothing about TCP versus UDP."
```

```quiz
question: "Your browser opens two tabs to the same website. Both send requests to port 443 on the same server. How does each reply find the right tab?"
choices:
  - text: "Each tab's connection uses a different ephemeral source port, and the reply's destination port is that number"
    correct: true
    why: "The client picks a temporary port for its side of each conversation. The server answers to that port, so TCP on the laptop can hand each reply to the right tab."
  - text: "The server sends each reply to a different IP address"
    why: "Both tabs share the laptop's one IP address. It's the port numbers that tell the two conversations apart."
  - text: "Replies arrive in order, so the first reply goes to the first tab"
    why: "Order isn't reliable across a network, and the tabs' traffic is mixed. Ports, not timing, separate them."
```

## Each layer reads only its own envelope

```play
zoom: next
say: >-
  Here's the clever part: a device only opens as many envelopes as its job needs. The laptop sends a
  frame addressed to the router. A router strips the link header, and reads the destination IP address to
  choose the next hop. Then it wraps the packet in a new link header and FCS, addressed to the next hop.
  Only the destination computer opens everything, all the way to the application data. Like a sorting
  office, the router reads the address on the envelope and never opens the letter.
mark: [(none), frame for router, "reads IP, new frame", ["reads IP, new frame", frame for server], opens all, "reads IP, new frame"]
```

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

```play
show: next
say: >-
  Now put a switch in the path as well, and watch which headers each device reads, and which it
  rewrites. The server is on another network, so the laptop sends the frame with the router's MAC
  address as its destination. A switch reads only the link layer: the MAC addresses on the outer frame,
  plus the FCS. It finds the router's MAC behind one port, and sends the frame on unchanged, without ever
  looking at the IP header. The router opens one more envelope. It strips the frame, reads the
  destination IP to pick the next hop, takes 1 off the TTL, and builds a brand-new frame addressed to the
  server's MAC. So the MAC addresses change on every wire, while the IP addresses stay the same from end
  to end. Only the server opens every envelope, all the way to the request inside.
card: [0, 1, 2, ~, 3, ~, ~, 4]
mark: [(none), ":a1 (router)", "read: MAC only", ~, "read: IP, new frame", ["63", ":02 (server)"], [":a1 (router)", ":02 (server)", "10.2.2.80"], opens all]
```

```show
title: How far each device opens the envelopes
text: One request crosses a switch and a router. Watch which headers each device reads, and which it rewrites.
simplifies: One request with shortened MAC addresses; the reply and the switch's MAC learning are left out.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host, label: 10.1.1.10}
    sw: {at: [220, 130], kind: switch, label: switch}
    router: {at: [420, 130]}
    server: {at: [620, 130], kind: host, label: 10.2.2.80}
  links: [laptop-sw, sw-router, router-server]
tables:
  "headers on the wire":
    columns: [where, dst MAC, dst IP, TTL]
    rows: []
simulate:
  - caption: The laptop sends the frame with the router's MAC as destination, because the server is on another network.
    send: [{from: laptop, to: sw, label: "MAC :a1 | IP .80", color: "#e8590c"}]
    tables: {"headers on the wire": {set: [[laptop's wire, ":a1 (router)", 10.2.2.80, 64]]}}
  - caption: The switch reads only the outer Ethernet header, finds :a1 behind one port, and sends the frame out unchanged. It never looks at the IP header.
    send: [{from: sw, to: router, label: "MAC :a1 | IP .80", color: "#e8590c"}]
    ports: {sw:router: {text: "read: MAC only", tone: info}}
  - caption: The router opens one more envelope. It strips the frame, reads the destination IP to pick the next hop, takes 1 off the TTL, and builds a brand-new frame addressed to the server's MAC.
    send: [{from: router, to: server, label: "MAC :02 | IP .80", color: "#e8590c"}]
    ports: {router:server: {text: "read: IP, new frame", tone: ok}}
    tables: {"headers on the wire": {set: [[server's wire, ":02 (server)", 10.2.2.80, 63]]}}
  - caption: Only the server opens every envelope, all the way to the request inside.
    ports: {server:router: {text: opens all, tone: ok}}
```

Two small fields in an IPv4 header *do* change at every router:

1. **The Time to Live (TTL).** The router subtracts 1 from this counter (RFC 791 §3.1). Suppose a
   routing mistake sends a packet in a circle. Its TTL counts down to 0, and then the router drops
   it. The router sends an ICMP "Time Exceeded" note back to the sender. So the packet can't loop
   forever.
2. **The IPv4 header checksum.** Changing the TTL changes the header's bytes, so the router
   recalculates the checksum to match (RFC 1812 §4.2.2.5, §5.3.1).

Otherwise the inner envelopes pass through untouched. IPv6 ([RFC 8200 §3](https://www.rfc-editor.org/rfc/rfc8200.html#section-3)) has no header checksum field at
all. Its routers only lower the equivalent counter, the Hop Limit. The link layer's FCS and the
upper-layer checksums (RFC 8200 §8.1) remain.

```play
zoom: next
say: >-
  Two small fields in an IPv4 header do change at every router. The first is the Time to Live, or TTL, a
  hop budget: each router subtracts 1 from it. The second is the header checksum, which detects damage to
  the header. Changing the TTL changes the header's bytes, so the router recalculates the checksum to
  match. Otherwise the inner envelopes pass through untouched. IPv6 has no header checksum at all: its
  routers only lower the equivalent counter, the Hop Limit. The link layer's FCS and the transport
  checksum catch damage instead.
mark: [[TTL, Header Checksum], TTL, Header Checksum, [Header Checksum, recomputed per hop], [Source Address, Destination Address], (none), ~]
```

<details class="deeper"><summary>Going deeper: the IPv4 header, field by field</summary>

The plain idea: the IPv4 header is a fixed 20-byte form, with the same boxes in the same places
every time. So a router can find the destination address at byte 16 without parsing anything.
Here are all of its fields (RFC 791 §3.1), in wire order:

| Field | Size | What it does | In the web request above |
|---|---|---|---|
| Version | 4 bits | always 4 for IPv4 | `4` |
| IHL (Internet Header Length) | 4 bits | header length in 4-byte words; 5 means 20 bytes, no options | `5` |
| Differentiated Services Code Point (DSCP) / Explicit Congestion Notification (ECN) | 6 + 2 bits | DSCP, a priority marking; ECN, a congestion signal | `0` |
| Total Length | 16 bits | the whole packet, header plus data, in bytes (max 65,535) | e.g. `60` |
| Identification | 16 bits | labels the pieces if the packet is ever split (fragmented) | any number |
| Flags | 3 bits | Don't Fragment (DF) and More Fragments | DF set |
| Fragment Offset | 13 bits | where this piece fits, in 8-byte units | `0` |
| TTL | 8 bits | hop budget; each router subtracts 1 | `64` |
| Protocol | 8 bits | what's inside: 6 TCP, 17 UDP, 1 ICMP | `6` |
| Header Checksum | 16 bits | detects damage to the header only (not the data) | recomputed per hop |
| Source Address | 32 bits | the sending computer | `10.1.1.10` |
| Destination Address | 32 bits | the final computer | `10.2.2.80` |

The checksum is simple on purpose: add the header up as 16-bit numbers with "end-around carry"
(ones' complement arithmetic) and store the inverse. Lowering the TTL by one changes one 16-bit
word by a known amount, so a router can patch the checksum in a single step instead of re-adding
the whole header (RFC 1624).

The starting TTL is up to the sender: Linux defaults to 64 and older Windows versions to 128, and other systems pick their own. So the TTL on a
reply can hint at the sender's operating system as well as the hop count.

</details>

Step through a routing mistake that sends one packet in a circle, and watch the TTL end it:

```play
show: next
say: >-
  Here's why the TTL matters. Suppose a routing mistake makes r1 and r2 each think the other is the way
  to 10.2.2.80. The sender picks the starting TTL, and Linux uses 64 by default, but this packet starts
  at 4, so the loop ends quickly. Router r1 takes 1 off and sends it on toward r2. Router r2 also takes 1
  off, but its route points back at r1, so the packet goes round again. Router r1 takes it to 1 and sends
  it back again. Router r2 would bring the TTL to 0, so it drops the packet instead of forwarding it. It
  sends an ICMP Time Exceeded message back toward the sender, so the loop can't run forever.
card: [0, ~, ~, 1, 2, 3, 4, ~]
mark: [(none), [r1, r2], "4", r1, r2, r1, "0: dropped", ~]
```

```show
title: TTL stops a routing loop
text: A mistake makes r1 and r2 each think the other is the way to 10.2.2.80. The packet bounces between them.
simplifies: The TTL starts at 4 here so the loop ends quickly; a packet from Linux starts at 64, so it would cross many more hops. Each bounce is a full round of strip, decrement and re-wrap.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host, label: 10.1.1.10}
    r1: {at: [260, 130]}
    r2: {at: [480, 130]}
  links: [laptop-r1, r1-r2]
tables:
  "the looping packet":
    columns: [after, TTL]
    rows: [[laptop, 4]]
simulate:
  - caption: The packet leaves the laptop with TTL 4. r1 takes 1 off and sends it on toward r2, its next hop for 10.2.2.80.
    send: [{path: [laptop, r1, r2], label: TTL 3, color: "#e8590c"}]
    tables: {"the looping packet": {set: [[r1, 3]]}}
  - caption: r2 also takes 1 off, but its route for 10.2.2.80 points back at r1. The packet goes round again.
    send: [{from: r2, to: r1, label: TTL 2, color: "#e8590c"}]
    tables: {"the looping packet": {set: [[r2, 2]]}}
  - caption: r1 takes it to 1 and sends it back again.
    send: [{from: r1, to: r2, label: TTL 1, color: "#e8590c"}]
    tables: {"the looping packet": {set: [["r1 again", 1]]}}
  - caption: r2 would bring the TTL to 0, so it drops the packet instead of forwarding it, and sends an ICMP Time Exceeded message back toward the sender's address. The loop can't run forever.
    send:
      - {from: r2, to: r1, label: TTL 0, color: "#e8590c", drop: TTL expired}
      - {path: [r2, r1, laptop], label: ICMP Time Exceeded, color: "#c92a2a", at: 0.8}
    tables: {"the looping packet": {set: [["r2 again", "0: dropped"]]}}
```

Each layer only cares about the header directly outside it. So you can even put an entire IP
packet *inside* another IP packet: encapsulation inside encapsulation. That's **tunneling**.
Generic Routing Encapsulation (GRE, [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html)), Virtual Extensible LAN (VXLAN,
[RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html)) and IPsec tunnel mode, used by many Virtual Private Networks (VPNs)
([RFC 4301](https://www.rfc-editor.org/rfc/rfc4301.html)), all use it.

```play
zoom: next
say: >-
  Each layer only cares about the header directly outside it. So you can even put an entire IP packet
  inside another IP packet: encapsulation inside encapsulation, called tunneling. Here two office sites
  use private addresses that the Internet can't route. The PC sends an ordinary packet to 10.2.2.80, a
  private address. Site A's edge router wraps the whole packet in a new outer IP header, whose addresses
  are the two edge routers' public addresses. Internet routers read only that outer header. Site B's edge
  strips the outer header, finds the original packet intact, and forwards it on its private network.
  Virtual Private Networks, Generic Routing Encapsulation and Virtual Extensible LANs all work this way,
  carrying private networks across the Internet or across a data center.
mark:
  - (none)
  - outer IP header around the whole packet
  - [PC 10.1.1.10, server 10.2.2.80]
  - "to 10.2.2.80, a private address"
  - ["site A edge: wrap", outer IP header around the whole packet]
  - "Internet: reads only the outer header"
  - ["site B edge: unwrap", "original packet, intact"]
  - (none)
```

```mermaid
flowchart TD
  PC["PC 10.1.1.10"] -- "to 10.2.2.80, a private address" --> A["site A edge: wrap"]
  A -- "outer IP header around the whole packet" --> N["Internet: reads only the outer header"]
  N --> B["site B edge: unwrap"]
  B -- "original packet, intact" --> S["server 10.2.2.80"]
```

```show
title: A tunnel puts a packet inside a packet
text: Two office sites use private addresses the Internet can't route. Their edge routers wrap each packet in a second IP header.
simplifies: The Internet is one router; real tunnels also add their own small header (and usually encryption), which the card leaves out.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: 10.1.1.10}
    edgeA: {at: [220, 130], label: site A edge}
    net: {at: [420, 130], label: Internet}
    edgeB: {at: [620, 130], label: site B edge}
    srv: {at: [800, 130], kind: host, label: 10.2.2.80}
  links: [pc-edgeA, edgeA-net, net-edgeB, edgeB-srv]
simulate:
  - caption: The PC sends an ordinary packet with destination 10.2.2.80, a private address.
    send: [{from: pc, to: edgeA, label: "IP .10 → .80", color: "#e8590c"}]
  - caption: Site A's edge router wraps the whole packet in a new outer IP header whose addresses are the two edge routers' public addresses. Internet routers read only that outer header.
    send: [{path: [edgeA, net, edgeB], label: "outer IP | inner IP | data", color: "#1c7ed6"}]
    ports: {edgeA:net: {text: wrap, tone: info}, edgeB:net: {text: unwrap, tone: ok}}
  - caption: Site B's edge strips the outer header, finds the original packet intact, and forwards it on its private network.
    send: [{from: edgeB, to: srv, label: "IP .10 → .80", color: "#e8590c"}]
```

```quiz
question: "A packet crosses a switch and then a router on its way to a server. Which headers does the router change?"
choices:
  - text: "None: routers forward packets untouched"
    why: "A router builds a new Ethernet frame for every hop, and must lower the TTL and fix the IPv4 header checksum."
  - text: "The Ethernet header (new MAC addresses), plus the TTL and IPv4 header checksum"
    correct: true
    why: "The frame is rebuilt for the next link; the TTL drops by 1 and the checksum is recalculated because the header bytes changed. Source and destination IP and the TCP ports stay the same."
  - text: "The destination IP address, so it points at the next router"
    why: "The destination IP stays the final server's address end to end. Only the MAC address points at the next device."
```

```quiz
question: "A routing mistake makes two routers send a packet back and forth. Why doesn't it circle forever?"
choices:
  - text: "Each router takes 1 off the TTL; at 0 the packet is dropped and an ICMP Time Exceeded goes back toward the sender"
    correct: true
    why: "The TTL is a hop budget written by the sender. A loop burns it down quickly, so a stuck packet always dies."
  - text: "The switch between them spots the loop and drops it"
    why: "A switch reads only MAC addresses and never looks at the TTL. The routers enforce it."
  - text: "The FCS fails after too many hops"
    why: "Each router writes a fresh, correct FCS for each frame. The FCS only catches damaged bits."
```

## One request, there and back

Here's one complete trip, so you can see every layer at work. A laptop asks a web server for a
page. Between them are two routers, A and B, and three wires. Each router has one interface on
each wire it connects to, and every interface has its own addresses. They're made up, but
realistic:

```play
zoom: next
say: >-
  Here's one complete trip, so you can see every layer at work. A laptop asks a web server for a page,
  and between them are two routers, A and B, and three wires. Each router has one interface on each wire
  it connects to, and every interface has its own addresses. The laptop is 10.1.1.10, and the server is
  10.2.2.80. Their MAC addresses are shortened here to the last part, :01 for the laptop and :02 for the
  server. Router A faces the laptop with :a1, and router B faces the server with :b2.
mark:
  - (none)
  - [laptop, server]
  - ["router A, facing the laptop", "router A, facing B", "router B, facing A", "router B, facing the server"]
  - ["10.1.1.10", "10.2.2.80"]
  - ["aa:…:01", "aa:…:02"]
  - ["aa:…:a1", "aa:…:b2"]
```

| Device | IP address | MAC address (shortened) |
|---|---|---|
| laptop | `10.1.1.10` | `aa:…:01` |
| router A, facing the laptop | `10.1.1.1` | `aa:…:a1` |
| router A, facing B | `10.9.9.1` | `aa:…:a2` |
| router B, facing A | `10.9.9.2` | `aa:…:b1` |
| router B, facing the server | `10.2.2.1` | `aa:…:b2` |
| server | `10.2.2.80` | `aa:…:02` |

```play
zoom: next
say: >-
  The request crosses both routers to the server, and the reply comes back the same way. The laptop sends
  the request with a TTL of 64. Router A takes it to 63, and router B to 62. The server's reply starts
  fresh at 64, and arrives at the laptop with 62.
mark:
  - ["request (TTL 64)", "request (TTL 63)", "request (TTL 62)", "reply (TTL 64)", "reply (TTL 63)", "reply (TTL 62)"]
  - "request (TTL 64)"
  - ["request (TTL 63)", "request (TTL 62)"]
  - ["reply (TTL 64)", "reply (TTL 62)"]
```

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

```play
zoom: next
say: >-
  On the way there, the browser hands its request to TCP, which addresses it to port 443 on the server.
  TCP also picks an ephemeral port for the laptop's side, such as 51000, so the reply can find its way
  back to this browser tab. IP adds from 10.1.1.10 to 10.2.2.80, Protocol 6 for TCP, and a TTL of 64.
  Then Ethernet adds a frame from :01 to router A's MAC, :a1, with EtherType 0x0800 for IPv4, and an FCS
  trailer. Now read the table column by column. The Ethernet addresses are different on every wire,
  because each router builds a new frame for the next hop. The IP addresses and TCP ports never change,
  because only the laptop and the server read those. The TTL drops by 1 at each router, 64, 63, 62, and
  each router updates the IPv4 header checksum to match.
mark:
  - "51000 → 443"
  - ~
  - "10.1.1.10 → 10.2.2.80 (64)"
  - ":01 → :a1"
  - (none)
  - [":01 → :a1", ":a2 → :b1", ":b2 → :02"]
  - ["10.1.1.10 → 10.2.2.80 (64)", "10.1.1.10 → 10.2.2.80 (63)", "10.1.1.10 → 10.2.2.80 (62)", "51000 → 443"]
  - ["10.1.1.10 → 10.2.2.80 (64)", "10.1.1.10 → 10.2.2.80 (63)", "10.1.1.10 → 10.2.2.80 (62)"]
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

Step through the same trip with the headers on each wire:

```play
show: next
say: >-
  Step through the same trip, with the headers on the wire the frame has just crossed. The laptop's frame
  is addressed to router A's MAC, :a1, while the IP and TCP headers name the two ends. Router A builds a
  new frame, :a2 to :b1, and takes the TTL to 63. The IP addresses and ports don't change. Router B does
  the same, :b2 to :02, with TTL 62. The server opens everything, and TCP hands the request to the program
  on port 443. On the way back, the server builds the reply with every from and to swapped, starting
  fresh at TTL 64. The routers again replace the Ethernet header at every hop. When the reply reaches the
  laptop, TCP sees port 51000 and hands the page to the browser tab that asked for it.
card: [0, 1, 2, ~, 3, ~, 4, 5, ~]
mark:
  - (none)
  - ":01 → :a1"
  - [":a2 → :b1", "63"]
  - ["10.1.1.10 → 10.2.2.80", "51000 → 443"]
  - [":b2 → :02", "62"]
  - "51000 → 443"
  - ["10.2.2.80 → 10.1.1.10", "443 → 51000", "64"]
  - [router A, router B]
  - "443 → 51000"
```

```show
title: One request, there and back
text: The table shows the headers on the wire the frame has just crossed.
simplifies: One request and one reply, with MAC addresses shortened. The IPv4 header checksum also changes at each router; it isn't shown.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host, label: 10.1.1.10}
    A: {at: [270, 130], label: router A}
    B: {at: [500, 130], label: router B}
    server: {at: [730, 130], kind: host, label: 10.2.2.80}
  links:
    - {a: laptop, b: A, b_if: ":a1"}
    - {a: A, b: B, a_if: ":a2", b_if: ":b1"}
    - {a: B, b: server, a_if: ":b2"}
tables:
  "headers on the last wire":
    columns: [field, value]
    rows:
      - [Ethernet src → dst, "-"]
      - [IP src → dst, "-"]
      - [TTL, "-"]
      - [TCP ports, "-"]
simulate:
  - caption: The laptop sends the request. Its frame is addressed to router A's MAC :a1; the IP and TCP headers name the two ends.
    send: [{from: laptop, to: A, label: request TTL 64, color: "#e8590c"}]
    tables: {"headers on the last wire": {set: [[Ethernet src → dst, ":01 → :a1"], [IP src → dst, 10.1.1.10 → 10.2.2.80], [TTL, 64], [TCP ports, 51000 → 443]]}}
  - caption: Router A builds a new frame, :a2 → :b1, and takes the TTL to 63. The IP addresses and ports don't change.
    send: [{from: A, to: B, label: request TTL 63, color: "#e8590c"}]
    tables: {"headers on the last wire": {set: [[Ethernet src → dst, ":a2 → :b1"], [TTL, 63]]}}
  - caption: Router B does the same, :b2 → :02, TTL 62. The server opens everything and TCP hands the request to the program on port 443.
    send: [{from: B, to: server, label: request TTL 62, color: "#e8590c"}]
    tables: {"headers on the last wire": {set: [[Ethernet src → dst, ":b2 → :02"], [TTL, 62]]}}
  - caption: The server's reply swaps every source and destination and starts fresh at TTL 64. Its first frame is :02 → :b2.
    send: [{from: server, to: B, label: reply TTL 64, color: "#c2255c"}]
    tables: {"headers on the last wire": {set: [[Ethernet src → dst, ":02 → :b2"], [IP src → dst, 10.2.2.80 → 10.1.1.10], [TTL, 64], [TCP ports, 443 → 51000]]}}
  - caption: The routers rewrite the frame at each hop again. On the last wire it is :a1 → :01 with TTL 62, and TCP on the laptop hands it to the tab that owns port 51000.
    send: [{path: [B, A, laptop], label: reply, color: "#c2255c"}]
    tables: {"headers on the last wire": {set: [[Ethernet src → dst, ":a1 → :01"], [TTL, 62]]}}
```

```play
show: One request, there and back
think: 4
wait: 1
say: >-
  The reply reaches the laptop with a TTL of 62. What does that tell you?
card: [{still: 5}, ~]
mark: ["62", ~]
```

```play
say: >-
  It crossed two routers: the server started at 64, and each router takes 1 off. The TTL counts router
  hops, not time, despite its name. This one trip is the whole lesson in miniature: the inner envelopes
  are written once by the two ends, and the outer envelope is rewritten at every hop.
mark: [[router A, router B], (none), [Ethernet src → dst, IP src → dst, TCP ports]]
```

```quiz
question: "On the wire between router A and router B, what is the reply's destination IP address?"
choices:
  - text: "10.9.9.1, router A's address on that wire"
    why: "That's where the frame is headed next, which the destination MAC (:a2) already says. The IP destination is the final host."
  - text: "10.1.1.10, the laptop"
    correct: true
    why: "The IP addresses are written once by the server and stay the same the whole way; only the Ethernet header changes per wire."
  - text: "10.2.2.80, the server"
    why: "That's the reply's source. The server swapped source and destination when it built the reply."
```

```quiz
question: "The reply reaches the laptop with TTL 62. What does that tell you?"
choices:
  - text: "It crossed two routers, starting at 64"
    correct: true
    why: "Each router takes 1 off. The server started at 64, so 62 means two hops of routing."
  - text: "It took 62 milliseconds"
    why: "TTL counts router hops, not time, despite its name."
  - text: "Two packets were lost on the way"
    why: "Lost packets never arrive, so they can't change the TTL of the one that did."
```

## Two models: TCP/IP's four layers and OSI's seven

```play
zoom: next
say: >-
  There are two famous ways of drawing the layers, and you'll hear both. The TCP/IP model, documented in
  RFC 1122, has four layers, the ones used so far. It describes the protocols the Internet actually runs
  on, and it's named after its two most important ones. The Open Systems Interconnection model, OSI, on
  the left, has seven. It was designed in the late 1970s and 1980s by the International Organization for
  Standardization, ISO, as the plan for a complete set of network protocols. Those protocols lost out to
  TCP/IP and are rarely seen today. But the model's numbers stuck, because they gave everyone a shared way
  to say which job they mean. The gaps on the right aren't missing work. In TCP/IP, the jobs of OSI layers
  5 and 6 live inside the application or its libraries. Session, layer 5, manages long-lived
  conversations, such as login state or resuming a Transport Layer Security session. TLS is the encryption
  behind HTTPS. Presentation, layer 6, handles data formatting, character encoding, compression and TLS
  encryption. Physical, layer 1, is the cable, fiber or radio itself: voltages, light pulses, connectors
  and bit timing. TCP/IP groups it into the link layer. A 5-layer hybrid model is also drawn: Physical,
  Data Link, Network, Transport and Application.
mark:
  - (none)
  - [Application, Transport, Internet, Link]
  - [Transport, Internet]
  - [7 Application, 6 Presentation, 5 Session, 4 Transport, 3 Network, 2 Data link, 1 Physical]
  - ~
  - ~
  - ~
  - [6 Presentation, 5 Session, 1 Physical]
  - [6 Presentation, 5 Session, Application]
  - 5 Session
  - ~
  - 6 Presentation
  - 1 Physical
  - [1 Physical, Link]
  - [1 Physical, 2 Data link, 3 Network, 4 Transport, 7 Application]
```

There are two famous ways of drawing the layers, and you'll hear both.

The **TCP/IP model** (documented in RFC 1122 §1.1.3) has four layers, the ones used above. It
describes the protocols the Internet actually runs on, and it's named after its two most important
ones.

The **Open Systems Interconnection (OSI) model** has seven. It was designed in the late 1970s and
1980s by the International Organization for Standardization (ISO), and published as ISO/IEC
7498-1. It was meant as the plan for a complete set of network protocols. Those protocols lost out
to TCP/IP ([Russell, 2013](https://spectrum.ieee.org/osi-the-internet-that-wasnt)). But the model's *numbers* stuck as
everyday vocabulary for which job a device does. (A fold below tells who built it.)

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

The left column is OSI, the right is TCP/IP. The gaps on the right aren't missing work:

- In TCP/IP, the jobs of OSI layers 5 and 6 live inside the application or its libraries.
  **Session (layer 5)** manages long-lived conversations, such as login state or Transport Layer
  Security (TLS) session resumption. (TLS is the encryption behind HTTPS.)
- **Presentation (layer 6)** handles data formatting, character encoding, compression and TLS
  encryption.
- **Physical (layer 1)** is the cable, fiber or radio itself: voltages, light pulses, connectors
  and bit timing. TCP/IP groups it into the link layer.

(A **5-layer hybrid model** is also drawn: Physical, Data Link, Network, Transport and Application. One open textbook adds the
physical layer to the RFC 1122 model "for completeness"; [OpenCSF, §4.2](https://w3.cs.jmu.edu/kirkpams/OpenCSF/Books/csf/html/FiveLayer.html).)

<details class="deeper"><summary>Going deeper: who built the OSI model</summary>

**The OSI committee.** The OSI story has its own people. In 1977, representatives of the British computer industry
proposed a new ISO committee for packet-switching networks, and ISO named the American database
expert Charles Bachman its chairman. Hubert Zimmermann, a veteran of the Cyclades project,
worked with Bachman to bring the telephone-standards engineers into the effort.

The historian Andrew L. Russell argues that openness and modularity, the principles that held the project
together, ended up killing it: its committee procedures could not produce standards quickly, and it
could not reconcile everyone's wishes
([Russell, 2013](https://spectrum.ieee.org/osi-the-internet-that-wasnt)). The reference model
outlived the protocols it was drawn for.

</details>

<details class="deeper"><summary>Going deeper: where the layers bend in real networks</summary>

Layering is a model, and real protocols don't all fit one box. Knowing where it bends saves
confusion later.

- **ARP** sits between layers 2 and 3. It rides directly in Ethernet (EtherType `0x0806`, no IP
  header), but its whole job is to serve IP. RFC 1122 covers ARP among the link layer requirements (§2.3.2).
- **ICMP** is carried inside IP (Protocol 1), so by encapsulation it looks like layer 4, yet it is
  part of IP's own machinery: error reports and ping. RFC 792 calls ICMP "an integral part of IP".
- **Routing protocols** are applications that steer layer 3. Open Shortest Path First (OSPF) runs
  directly on IP (Protocol 89); the Border Gateway Protocol (BGP) runs on TCP port 179.
- **Multiprotocol Label Switching (MPLS)** puts a small label between the Ethernet and IP headers and
  is often called a "layer 2.5" protocol ([RFC 3032 §5](https://www.rfc-editor.org/rfc/rfc3032.html#section-5); [Wikipedia, "MPLS"](https://en.wikipedia.org/wiki/Multiprotocol_Label_Switching)).
- **Tunnels** such as VXLAN carry a whole Ethernet frame (layer 2) inside UDP (layer 4), so one
  packet holds the stack twice.
- **Middleboxes** break the rule that only the ends read layer 4. Network Address Translation (NAT)
  rewrites ports; firewalls and load balancers read them. QUIC, the transport under HTTP/3
  ([RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.html)), is carried in UDP datagrams "to better facilitate deployment in existing
  systems and networks". (RFC 9000 adds that QUIC is a name, not an acronym.)

</details>

```play
zoom: next
say: >-
  Here are all seven, with what each one does. Layer 1, Physical, turns bits into signals on a medium:
  copper cable, fiber, a Wi-Fi radio. Layer 2, Data link, delivers frames to the next device on one link:
  Ethernet, Wi-Fi, MAC addresses and Virtual LANs. Layer 3, Network, addresses computers and routes
  between networks: IPv4, IPv6, ICMP and routers. Layer 4, Transport, delivers data to the right program,
  reliably if needed: TCP, UDP and port numbers. Layer 5, Session, starts, tracks and ends application
  conversations. Layer 6, Presentation, encodes, compresses and encrypts application data. And layer 7,
  Application, is the user-facing protocol and data: web pages, email and DNS.
mark: [(none), 1 Physical, 2 Data link, 3 Network, 4 Transport, 5 Session, 6 Presentation, 7 Application]
```

| OSI number | What it does | Example |
|---|---|---|
| 1 Physical | turns bits into signals on a medium | copper cable, fiber, Wi-Fi radio, transceivers |
| 2 Data link | delivers frames to the next device on one link | Ethernet, Wi-Fi, MAC addresses, Virtual LANs (VLANs) |
| 3 Network | addresses computers and routes between networks | IPv4, IPv6, ICMP, routers |
| 4 Transport | delivers data to the right program, reliably if needed | TCP, UDP, port numbers |
| 5 Session | starts, tracks and ends application conversations | TLS session state, remote procedure sessions |
| 6 Presentation | encodes, compresses and encrypts application data | TLS encryption, text encoding, compression |
| 7 Application | the user-facing protocol and data | web pages (HTTPS), email, DNS |

Each kind of box is named for the highest layer it reads. Watch two requests cross four of them:

```play
zoom: next
say: >-
  Each kind of box is named for the highest layer it reads. Follow a web request across a switch, a
  router, a firewall and a load balancer. The switch reads only the destination MAC, layer 2. The router
  reads the destination IP and builds a new frame, layer 3. The firewall reads the TCP destination port,
  layer 4. Port 443 is allowed, so the request goes on. The load balancer reads the web request itself,
  layer 7. The path, /api, sends it to the api server, not the image server. An SSH attempt to port 22
  crosses the switch and router the same way, but the firewall's port rule blocks it.
mark:
  - (none)
  - ["switch, layer 2: reads the destination MAC", "router, layer 3: reads the destination IP, builds a new frame", "firewall, layer 4: reads the TCP destination port", "load balancer, layer 7: reads the web request"]
  - "switch, layer 2: reads the destination MAC"
  - "router, layer 3: reads the destination IP, builds a new frame"
  - "firewall, layer 4: reads the TCP destination port"
  - port 443 allowed
  - "load balancer, layer 7: reads the web request"
  - [/api, api server]
  - [port 22 blocked, SSH attempt dropped]
```

```mermaid
flowchart TD
  L["laptop"] --> SW["switch, layer 2: reads the destination MAC"]
  SW --> R["router, layer 3: reads the destination IP, builds a new frame"]
  R --> FW["firewall, layer 4: reads the TCP destination port"]
  FW -- "port 443 allowed" --> LB["load balancer, layer 7: reads the web request"]
  FW -. "port 22 blocked" .-> X["SSH attempt dropped"]
  LB -- "/api" --> API["api server"]
  LB -.-> IMG["image server"]
```

```show
title: Layer 2, 3, 4 and 7 boxes on one path
text: A web request and an SSH attempt cross a switch, a router, a firewall and a load balancer.
simplifies: One frame each, slowed down; each box's check is cut down to the one field it reads.
stage:
  nodes:
    laptop: {at: [30, 130], kind: host}
    sw: {at: [190, 130], kind: switch, label: layer 2 switch}
    r: {at: [360, 130], label: router (L3)}
    fw: {at: [530, 130], label: firewall (L4)}
    lb: {at: [700, 130], label: load balancer (L7)}
    api: {at: [880, 40], kind: host, label: api server}
    img: {at: [880, 220], kind: host, label: image server}
  links: [laptop-sw, sw-r, r-fw, fw-lb, lb-api, lb-img]
simulate:
  - caption: The switch reads only the destination MAC (layer 2). The router reads the destination IP and builds a new frame (layer 3).
    send: [{path: [laptop, sw, r, fw], label: "GET /api, port 443", color: "#e8590c"}]
    ports: {sw:r: {text: reads MAC, tone: info}, r:fw: {text: reads IP, tone: info}}
  - caption: The firewall reads the TCP destination port (layer 4). Port 443 is allowed, so the request goes on.
    send: [{from: fw, to: lb, label: "GET /api, port 443", color: "#e8590c"}]
    ports: {fw:lb: {text: "443 allowed", tone: ok}}
  - caption: The load balancer reads the web request itself (layer 7). The path /api sends it out the link to the api server, not the image server.
    send: [{from: lb, to: api, label: GET /api, color: "#e8590c"}]
  - caption: An SSH attempt to port 22 crosses the switch and router the same way, but the firewall's port rule blocks it.
    send: [{path: [laptop, sw, r, fw, lb], label: "SSH, port 22", color: "#e8590c", drop: port 22 blocked}]
```

```quiz
question: "An engineer calls a device a layer 3 switch. What can it do that a plain layer 2 switch can't?"
choices:
  - text: "Read IP addresses and route packets between networks"
    correct: true
    why: "Layer 3 is the network layer: IP addresses and routing. A layer 2 switch only forwards frames by MAC address within one LAN."
  - text: "Read TCP ports and block services"
    why: "That's a layer 4 job, a firewall's. Routing doesn't need to look at ports."
  - text: "Carry frames faster"
    why: "Layer numbers describe which headers a device reads, not its speed."
```

## What "layer 2" and "layer 3" mean in everyday talk

```play
zoom: next
say: >-
  A layer number in everyday talk is an OSI number. A layer 2 switch forwards frames using MAC addresses
  only, and everything it joins is one local area network, a LAN. A layer 3 device, or layer 3 switch,
  can also route: it reads IP addresses and moves packets between networks. A layer 1 problem means
  something physical, like a loose cable or a dead port. Layer 2 adjacency means two devices share a link
  or a LAN and can send frames straight to each other, with no router in between. Some boxes deliberately
  look deeper than layer 3. A layer 4 firewall or load balancer reads TCP and UDP ports, to allow or
  block services, such as permitting port 443 while blocking port 22, or to spread traffic across
  servers. A layer 7 load balancer reads the web request itself, to send /images to one server and /api
  to another.
mark: [(none), a layer 2 switch, a layer 3 device, a layer 1 problem, layer 2 adjacency, [a layer 4 firewall or load balancer, a layer 7 load balancer], a layer 4 firewall or load balancer, a layer 7 load balancer]
```

A layer number in everyday talk is an OSI number. A few phrases you'll
hear in the labs:

- **"A layer 2 switch"** forwards frames using MAC addresses only. Everything it joins is one
  local area network (LAN).
- **"A layer 3 device"** or **"layer 3 switch"** can also route: it reads IP addresses and moves
  packets between networks.
- **"It's a layer 1 problem"** means something physical: a loose cable, a dead port, a dirty fiber
  connector or mismatched link speed.
- **"Layer 2 adjacency"** means two devices share a link or a LAN and can send frames straight to
  each other, with no router in between.

Some network boxes deliberately look deeper than layer 3. A **layer 4 firewall or load balancer**
reads TCP and UDP ports to allow or block services (such as permitting port 443 while blocking
port 22) or spread traffic across servers. A **layer 7 load balancer** reads the web request itself
to send `/images` to one server and `/api` to another.

| Phrase | What it means |
|---|---|
| a layer 2 switch | forwards frames using MAC addresses only; everything it joins is one LAN |
| a layer 3 device | can also route: reads IP addresses and moves packets between networks |
| a layer 1 problem | something physical: a loose cable, a dead port, a dirty fiber connector or mismatched link speed |
| layer 2 adjacency | two devices share a link or a LAN and send frames straight to each other, no router in between |
| a layer 4 firewall or load balancer | reads TCP and UDP ports to allow or block services, or spread traffic across servers |
| a layer 7 load balancer | reads the web request itself: `/images` to one server, `/api` to another |

```play
zoom: next
say: >-
  This diagram is the bottom-up troubleshooting method: start at layer 1, the cable, and work up to layer
  7, the application. If something isn't reachable, first ask: is the link up? If not, it's a layer 1
  problem: something physical, like a loose cable, a dead port, a dirty fiber connector or a mismatched
  link speed. If the link is up, is the MAC address learned? If not, look at layer 2. Next, are the IP
  route and gateway OK? If not, it's layer 3. If all of that works, the fault is at layer 4 to 7: a port
  or the application. If the cable is dead, nothing above it can work, which is why you start at the
  bottom.
mark: ["reachable?", "link up?", layer 1, "MAC addresslearned?", layer 2, "IP route &gateway OK?", layer 3, "layer 4–7:port or app", layer 1]
```

```mermaid
flowchart LR
  P{"reachable?"} -- no --> A{"link up?"}
  A -- no --> L1["layer 1"]
  A -- yes --> B{"MAC address<br/>learned?"}
  B -- no --> L2["layer 2"]
  B -- yes --> C{"IP route &<br/>gateway OK?"}
  C -- no --> L3["layer 3"]
  C -- yes --> L4["layer 4–7:<br/>port or app"]
```

That diagram is the **bottom-up** troubleshooting method: start at layer 1 (the cable) and work up
to layer 7 (the application). If the cable is dead, nothing above it can work. Cisco training material
also describes two other methods ([Ranjbar, InformIT](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2)):

- **Top-down:** start from the application's error message and work down.
- **Divide-and-conquer:** test layer 3 first with a ping (a small ICMP test message that the other
  host answers). If it works, layers 1–3 are healthy, and the fault must be at layer 4 or above.

```play
zoom: next
say: >-
  Here are the typical faults at each layer. At layer 1, an unplugged cable, a bad transceiver or a port
  shut down. At layer 2, a wrong VLAN, a blocked MAC or a spanning-tree loop. At layer 3, a wrong IP
  address, a wrong subnet mask, or a missing route or gateway. At layer 4, a firewall blocking the port,
  or a server program that isn't listening. And at layer 7, a bad web address, an expired TLS certificate
  or a bug in the server software.
mark: [(none), 1 Physical, 2 Data link, 3 Network, 4 Transport, 7 Application]
```

| Layer | Typical fault |
|---|---|
| 1 Physical | unplugged cable, bad transceiver, port shut down |
| 2 Data link | wrong VLAN, MAC blocked, spanning-tree loop |
| 3 Network | wrong IP address, wrong subnet mask, missing route or gateway |
| 4 Transport | firewall blocking the port, server program not listening |
| 7 Application | bad web address, expired TLS certificate, server software bug |

```play
show: next
think: 4
wait: 1
say: >-
  There are two other methods too. Top-down starts from the application's error message and works down.
  Divide-and-conquer tests layer 3 first, with a ping: a small ICMP test message that the other host
  answers. Say a website won't load, so the laptop pings the server. The ping is answered, so cables,
  frames, addresses and routes all work: layers 1 to 3 are healthy. But the web page still won't load.
  Which kind of fault fits best?
card: [0, ~, ~, 1, ~, ~, ~]
mark: [(none), ~, "1–3", ~, healthy, "4–7", ~]
```

```show
title: Divide and conquer with one ping
text: A website won't load. A ping, which is an ICMP message at layer 3, splits the stack in two.
simplifies: The ping and the web request are each one message; the router in between is left out.
stage:
  nodes:
    laptop: {at: [60, 130], kind: host, label: 10.1.1.10}
    server: {at: [440, 130], kind: host, label: 10.2.2.80}
  links: [laptop-server]
tables:
  "what we know":
    columns: [layers, status]
    rows: [["1–3", "?"], ["4–7", "?"]]
simulate:
  - caption: The laptop pings the server. The ping is answered, so cables, frames, addresses and routes all work.
    send:
      - {from: laptop, to: server, label: ICMP echo request, color: "#e8590c"}
      - {from: server, to: laptop, label: ICMP echo reply, color: "#c2255c", at: 0.8}
    tables: {"what we know": {set: [["1–3", healthy]]}}
  - caption: The web request to port 443 gets no answer. Since layers 1–3 are proven, the fault must be at layer 4 or above, such as no program listening on port 443.
    send: [{from: laptop, to: server, label: "TCP port 443", color: "#e8590c", drop: nothing on 443}]
    tables: {"what we know": {set: [["4–7", fault here]]}}
```

```play
show: Divide and conquer with one ping
say: >-
  The web request to port 443 gets no answer. Since layers 1 to 3 are proven, the fault must be at layer 4
  or above, such as no program listening on port 443. An unplugged cable or a missing route would have
  stopped the ping too.
card: [2, ~, ~]
mark: [fault here, ~, healthy]
```

```quiz
question: "Ping to the server works, but the web page still won't load. Which fault fits best?"
choices:
  - text: "An unplugged cable"
    why: "With a dead cable the ping couldn't cross either. A working ping proves layer 1 is fine."
  - text: "A missing route to the server's network"
    why: "The ping reached the server and came back, so routing (layer 3) works both ways."
  - text: "The web server program isn't listening on port 443"
    correct: true
    why: "A ping proves layers 1–3. A port with no program behind it is a layer 4 problem that ping can't see."
```

## Summary

- Networks split their work into layers so that each layer solves one problem, uses the layer below it as a service, and can change without disturbing the others.
- On the way down, each layer adds its own header in front of what it was given (Ethernet also adds a trailer). On the way up, the receiver removes them in reverse order.
- TCP and its data make a segment, the IP header makes it a packet, and the link-layer header and FCS trailer make it a frame.
- Every header has a field that names what is inside it: the EtherType, then the IP Protocol or Next Header field, then the destination port.
- A switch reads only the link layer. A router also reads the IP header and builds a new frame for the next hop. Only the destination computer opens everything.
- From end to end the IP addresses and TCP ports stay the same. The MAC addresses are new on every wire, and each router takes 1 off the TTL and updates the IPv4 header checksum.
- The TCP/IP model has four layers and the OSI model has seven. A layer number in everyday talk is an OSI number: layer 2 is about frames and MAC addresses, layer 3 about IP addresses and routing.
- Working through the layers from the bottom up, from the top down, or starting with a ping at layer 3 turns "it doesn't work" into a short list of possible faults.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Layer | one part of the network's work, which uses the layer below it as a service | Why split the work into layers |
| Header | a few bytes of agreed fields that a layer adds to the front of the data | The envelope story: wrapping on the way down |
| Encapsulation | wrapping the data from the layer above in a layer's own header | The envelope story: wrapping on the way down |
| Decapsulation | reading and removing a layer's header, then passing the rest up | The envelope story: wrapping on the way down |
| Protocol Data Unit (PDU) | the formal name for the bundle a layer produces: segment, packet or frame | The envelope story: wrapping on the way down |
| Frame Check Sequence (FCS) | the 4-byte checksum at the end of an Ethernet frame, used to detect damaged bits | The envelope story: wrapping on the way down |
| Maximum Transmission Unit (MTU) | the largest IP packet a link can carry inside one frame | The envelope story: wrapping on the way down |
| Demultiplexing | handing each payload to the right protocol above, using the field that names what is inside | How each layer knows what is inside |
| Ephemeral port | a temporary port number a client picks for its own side of a conversation | How each layer knows what is inside |
| Time to Live (TTL) | a counter in the IPv4 header that each router lowers by 1; the packet is dropped at 0 | Each layer reads only its own envelope |
| Tunneling | putting an entire packet inside another packet | Each layer reads only its own envelope |
| Layer 2 adjacency | two devices share a link or a LAN and can send frames straight to each other | What "layer 2" and "layer 3" mean in everyday talk |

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

   Ethernet is the outermost envelope — it comes first on the wire. Ethernet's EtherType field (`0x0800`) says IPv4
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

- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): IPv4 header format, Protocol field, TTL and header checksum.

- [RFC 1122 §1.1.3](https://www.rfc-editor.org/rfc/rfc1122.html#section-1.1.3): the four-layer TCP/IP Internet architecture.

- Jon Postel, ["Comments on Internet Protocol and TCP" (IEN 2)](https://history.rfc-editor.org/ien/ien2.txt), August 15, 1977: TCP doing both end-to-end and internet packaging and routing, "violating the principle of layering", the ARPANET host-to-host and hop-by-hop analogy, and the proposed split with a defined interface (Introduction; where the split came from).

- Leiner, Cerf, Clark, Kahn, Kleinrock, Lynch, Postel, Roberts and Wolff, ["A Brief History of the Internet"](https://arxiv.org/html/cs/9901011), Internet Society 1997 (arXiv cs/9901011): the original paper described one protocol, TCP; packet voice work led to the split into IP and TCP and the addition of UDP (Introduction; where the split came from).

- [RFC 793](https://www.rfc-editor.org/rfc/rfc793.html): TCP, September 1981 (where the split came from; RFC 791, IP, is above).

- [RFC 1812 §4.2.2.5](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.2.2.5) and [§5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): routers verify and update the IPv4 header checksum; TTL decrement, discard at zero and ICMP Time Exceeded.

- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): incremental update of the IP header checksum (IPv4 header fold).

- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html) and [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168.html): the DSCP and ECN bits of the old Type of Service byte.

- [Wikipedia, "Ethernet frame"](https://en.wikipedia.org/wiki/Ethernet_frame): frame fields and sizes (7 + 1 byte preamble, 14-byte header, 4-byte 802.1Q tag, 46 to 1,500-byte payload, 4-byte FCS, 12-byte inter-packet gap), the 512-bit slot time behind the minimum payload, and the length/type split at 1,500 and 1,536 (Ethernet frame fold).

- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): IP over Ethernet: type field 0x0800, padding up to the 46-byte minimum data field, 1,500-byte maximum (Ethernet frame fold).

- [RFC 9293 §3.4.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.4.1): "A connection is defined by a pair of sockets" (demultiplexing fold).

- [Linux ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `ip_local_port_range` default 32768–60999, `ip_default_ttl` default 64 (demultiplexing and IPv4 header folds).

- [Microsoft, The default dynamic port range for TCP/IP has changed (KB 929851)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/default-dynamic-port-range-tcpip-chang): Windows uses 49152–65535 (demultiplexing fold).

- [Microsoft, TCP/IP and NBT configuration parameters (KB 314053)](https://learn.microsoft.com/troubleshoot/windows-client/networking/tcpip-and-nbt-configuration-parameters): `DefaultTTL` default 128 (documented for an older Windows version) (IPv4 header fold).

- [RFC 9000 §1](https://www.rfc-editor.org/rfc/rfc9000.html#section-1): QUIC packets are carried in UDP datagrams to better facilitate deployment in existing systems and networks; "QUIC is a name, not an acronym" (layers fold).

- [RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.html): HTTP/3, which runs over QUIC (layers fold).

- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6): TCP and UDP port number ranges (well-known, registered, dynamic/ephemeral).

- [RFC 8200 §3](https://www.rfc-editor.org/rfc/rfc8200.html#section-3): IPv6 header format (Next Header, Hop Limit, removal of header checksum).

- [ISO/IEC 7498-1](https://www.iso.org/standard/20269.html): the seven-layer OSI Basic Reference Model.

- [RFC 2328, Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A.1): OSPF is IP protocol 89; [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP listens on TCP port 179; [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): MPLS labels sit after the link-layer header; [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): VXLAN carries Ethernet frames in UDP (layers fold).

- [RFC 3439 §3](https://www.rfc-editor.org/rfc/rfc3439.html#section-3): R. Bush and D. Meyer, Some Internet Architectural Guidelines and Philosophy, December 2002, "Layering Considered Harmful": per-layer optimization, duplicated functions, hidden lower-layer information, and layering increasing complexity and operating cost (why split into layers; cost-of-layering fold).

- David D. Clark, ["The Design Philosophy of the DARPA Internet Protocols"](https://www.cs.princeton.edu/courses/archive/spring13/cos461/papers/clark88.pdf), Proc. SIGCOMM '88, Computer Communication Review 18(4), August 1988, §5 (types of service: XNET, real-time speech, TCP and IP separated into two layers), §4 and §9 (fate-sharing, stateless gateways, reconstitution after failure, more trust in the host), §7 (poor host implementations hurting the network) and §12 (Clark took over architectural responsibility in 1981) (where the split came from; TCP and IP fold).

- Andrew L. Russell, ["OSI: The Internet That Wasn't"](https://spectrum.ieee.org/osi-the-internet-that-wasnt), IEEE Spectrum, July 29, 2013: the 1977 British proposal for an ISO committee, Charles Bachman as chairman, Hubert Zimmermann, and why OSI failed (two models; OSI fold).

- [RFC 9110 §4.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-4.2.2): https URIs default to TCP port 443.

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP "an integral part of IP".

- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html) GRE, [RFC 4301](https://www.rfc-editor.org/rfc/rfc4301.html) IPsec tunnel mode (tunneling).

- [Wikipedia, "MPLS"](https://en.wikipedia.org/wiki/Multiprotocol_Label_Switching): "layer 2.5".

- [Ranjbar, "Troubleshooting Methods for Cisco IP Networks"](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2), InformIT, 2015: bottom-up, top-down and divide-and-conquer.

- [OpenCSF, §4.2](https://w3.cs.jmu.edu/kirkpams/OpenCSF/Books/csf/html/FiveLayer.html): five-layer model.