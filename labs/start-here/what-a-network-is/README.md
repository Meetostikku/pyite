# What a network is

## Introduction

**Why networks matter.** You use networks all day: loading a web page, sending a message, streaming a film. Every lab in
this course builds or repairs a small piece of one. This lesson gives you the big picture those
pieces fit into. It covers:

- the four parts every network is made of: hosts, links, switches and routers;
- how switches and routers actually move messages;
- how small networks join up into the Internet;
- what it really means for two computers to "talk".

In this lesson a **message** is anything one device sends to another. Later sections give the
precise names engineers use, **frame** and **packet**, once you've seen why there are two. There's
nothing to run. Just read, and look at the diagrams.

**Where it came from.** Every network in this course rests on one idea, **packet switching**: a
message travels as small, separately addressed pieces that share the links ("Packets and packet
switching", later in this lesson, shows how). Packet switching work in the 1960s came from Paul Baran at RAND in the United States and Donald Davies at the National Physical Laboratory in the United Kingdom. The Internet's ancestor, a United States research network,
sent its first host-to-host message in 1969 ([Leiner et al.](https://arxiv.org/html/cs/9901011)).

The three lines of work met in the ARPANET. Leonard Kleinrock at the Massachusetts Institute of
Technology (MIT) published the first paper on packet-switching theory in July 1961. Baran's group at
RAND wrote on packet networks for secure military voice in 1964. And the word "packet" was adopted
from the work of Davies and Roger Scantlebury at the National Physical Laboratory in the
United Kingdom ([Leiner et al.](https://arxiv.org/html/cs/9901011)). The same history, written by
people who built the network, calls false the popular rumor that the ARPANET was built to survive a
nuclear war.

Survivability did lead the list for the next step, though. When the Defense Advanced Research
Projects Agency designed the Internet to join existing networks together, its first goal
was that communication must continue despite the loss of networks or gateways, because the network
was meant for a military context. Packet switching was chosen because the applications, such as
remote login, suited it, and the networks to be joined already used it
([Clark, 1988](https://www.cs.princeton.edu/courses/archive/spring13/cos461/papers/clark88.pdf)).

**Where it's used today.** Networks are no longer a research project. The International
Telecommunication Union (ITU) estimates that in 2025, 74 percent of the world's population, about
6 billion people, were online ([ITU, Facts and Figures 2025](https://www.itu.int/itu-d/reports/statistics/2025/10/15/ff25-internet-use/)).

**Where this lesson fits.** It opens the module "Before the first lab", the start of the course.
The module goes on with `start-layers`, `start-bits-binary-hex` and `start-subnetting`.

## Before you start

This is the first lesson of the module, and it assumes no networking knowledge. If you've used a web
browser, a home Wi-Fi network and a printer, you've met everything its examples are built on. Later
lessons in this module cover the layers, the binary arithmetic and the subnetting that this one only
mentions.

## Hosts, interfaces and links

A **network** is a set of devices connected so they can send each other messages. The devices
that actually *use* the network, where messages start and end, are called **hosts**. Your laptop
is a host. So are your phone, a printer, a smart television and the computer in a data center that
serves a website.

A host connects through a **network interface**, often called a **Network Interface Card (NIC)**:
the piece of hardware where the network plugs in. It's the Ethernet socket on a laptop, or the
Wi-Fi chip inside a phone. (Ethernet is the family of wired standards defined by IEEE 802.3.)

An interface is like a door in a house. Most hosts have one or two. A laptop with Ethernet and Wi-Fi has two
doors, each with its own hardware address, and can use either or both at the same time.

A **link** is whatever joins two interfaces: a copper cable, a glass fiber, or a Wi-Fi radio
channel. Every link has three practical properties that show up throughout networking:

- **Bandwidth (bit rate):** how many bits per second the link can push onto the wire. It is
  measured in megabits per second (Mbit/s) or gigabits per second (Gbit/s). There are 8 bits in a
  byte, so a 100 Mbit/s link carries at most 12.5 megabytes per second (MB/s). It carries slightly
  less once headers (the addressing labels on each message) are counted.
- **Latency (delay):** how long a signal takes to cross the link. Light in glass fiber travels at
  about 200,000 kilometers per second, roughly two-thirds of its speed in a vacuum. So a signal
  from London to New York takes about 28 milliseconds each way, however fast the link's bit rate.
  (A common single-mode fiber has a group index of about 1.468,
  [Corning](https://www.corning.com/media/worldwide/coc/documents/Fiber/SMF-28e%2BLL.pdf).)
- **Duplex:** whether both ends can transmit at once.
  - Modern wired Ethernet is **full-duplex**: both ends send at the same time without waiting for
    each other. On fiber, each direction has its own strand of glass. On copper, 100 Mbit/s Ethernet
    uses one pair of wires each way. Gigabit Ethernet sends both ways on all four pairs at once, with
    echo cancellation circuits
    ([Wikipedia, "Gigabit Ethernet"](https://en.wikipedia.org/wiki/Gigabit_Ethernet)).
  - Wi-Fi is **half-duplex**. Devices contend for a shared radio channel, and a node cannot
    effectively listen while it transmits, so they take turns. If two transmit at the same instant,
    their signals collide
    ([Wikipedia, "CSMA/CA"](https://en.wikipedia.org/wiki/Carrier-sense_multiple_access_with_collision_avoidance)).

```play
zoom: next
say: >-
  A network is a set of devices connected so they can send each other messages. The devices that use it,
  where messages start and end, are called hosts. A laptop is a host, and so is a printer. Each host plugs in
  through a network interface, often called a NIC: the Ethernet socket on a laptop, or the Wi-Fi chip inside a
  phone. A laptop with Ethernet and Wi-Fi has two interfaces, and can use either one or both at once.
  Whatever joins two interfaces is a link: a copper cable, a glass fiber, or a Wi-Fi radio channel. This is
  the simplest network there is: two hosts and one link.
mark: [null, null, [laptop, printer], (none), ~, link, [laptop, printer, link]]
```

The simplest possible network is two hosts and one link:

```mermaid
flowchart LR
  A[laptop] ---|link| B[printer]
```

```play
show: next
say: >-
  Every link has three properties that come up again and again. The first is bandwidth, or bit rate: how
  many bits per second the link can push onto the wire, here one gigabit per second. There are eight bits in
  a byte, so a 100 megabit per second link carries at most twelve and a half megabytes per second. The second
  is latency: how long a signal takes to cross the link. Light in glass fiber covers about 200,000 kilometers
  a second, so London to New York takes about 28 milliseconds each way, however fast the link is. The third
  is duplex: whether both ends can send at once. Wired Ethernet is full-duplex, so the printer can answer
  "page 1 done" while the laptop is still sending page 2. Wi-Fi is half-duplex: every device shares one radio
  channel, so they take turns, and two sending at the same instant collide. And if someone unplugs the
  cable, both interfaces see the link go down, and nothing gets through, however fast the interface is.
card: [0, 1, ~, ~, ~, ~, 2, ~, 3]
mark: [null, 1 Gbit/s, ~, (none), ~, (none), [page 2, page 1 done], (none), link down]
```

Step through that two-host network: one message, both directions at once, then a broken link.

```show
title: Two hosts, one link
text: A laptop and a printer joined by one Ethernet cable. Watch what the link carries, and what happens when it breaks.
simplifies: One cable and three messages, slowed right down. A real print job is thousands of messages, each crossing this cable in a few microseconds.
stage:
  nodes:
    laptop: {at: [80, 120], kind: host, label: host}
    printer: {at: [420, 120], kind: host, label: host}
  links:
    - {a: laptop, b: printer, a_if: nic, b_if: nic, label: 1 Gbit/s}
start:
  ports:
    laptop:nic: {text: NIC, tone: info}
    printer:nic: {text: NIC, tone: info}
simulate:
  - caption: The laptop's network interface card (NIC) turns a print job into bits and puts them on the cable. The bit rate (1 Gbit/s here) sets how fast the bits go onto the wire; the cable's length sets the latency, how long each bit takes to arrive.
    send: [{from: laptop, to: printer, label: print job, color: "#e8590c"}]
  - caption: Wired Ethernet is full-duplex. The printer can answer "page done" while the laptop is still sending the next page, because both ends may transmit at once without taking turns. On half-duplex Wi-Fi, the two would have to take turns.
    send:
      - {from: laptop, to: printer, label: page 2, color: "#e8590c"}
      - {from: printer, to: laptop, label: page 1 done, color: "#c2255c"}
  - caption: Someone unplugs the cable. Both NICs see the link go down, and nothing the laptop sends can reach the printer any more, however fast its interface is.
    links: {laptop:nic: down}
    ports:
      laptop:nic: {text: link down, tone: bad}
      printer:nic: {text: link down, tone: bad}
    send: [{from: laptop, to: printer, label: page 3, color: "#e8590c", drop: link down}]
```

```play
zoom: next
say: >-
  Bit rate and latency are easy to mix up, so engineers split the time a message takes into four delays.
  Serialization: pushing every bit onto the wire, the only one that depends on the bit rate. Propagation: the
  first bit traveling the length of the link, set by distance. Queueing: waiting behind other messages in a
  busy device. And processing: a switch or router reading the header and deciding where the message goes.
  On a short cable, serialization dominates, and a faster link really helps a big transfer. Across an
  ocean, propagation dominates, and no bit rate shortens it.
mark: [null, Serialization, Propagation, Queueing, Processing, Serialization, Propagation]
```

<details class="deeper"><summary>Going deeper: the four delays every message pays</summary>

Bit rate and latency are easy to mix up, so engineers split the time a message takes into four
parts. Only one of them depends on the bit rate.

| Delay | What it is | Depends on | Example |
|---|---|---|---|
| Serialization | pushing every bit of the message onto the wire | message size ÷ bit rate | a 1,500-byte message is 12,000 bits: 120 µs at 100 Mbit/s, 12 µs at 1 Gbit/s |
| Propagation | the first bit traveling the length of the link | distance ÷ signal speed | 2 m of cable: about 10 ns; 5,600 km of fiber: about 28 ms |
| Queueing | waiting behind other messages in a busy device | how busy the link is, and how big the device's buffers are | zero on an idle link; grows with every message ahead in the queue |
| Processing | a switch or router reading the header and deciding | the platform (forwarding hardware or software on a general-purpose processor), and features such as filters add work | see the vendor's data sheet, or measure it |

On a short cable, serialization dominates, and a faster link really does help a big transfer.
Across an ocean, propagation dominates, and no amount of bit rate shortens it. Over about 5,600 km
of fiber between London and New York, propagation alone adds about 56 ms there and back.

Multiply the two, **bit rate × round-trip time**, and you get how much data is "in flight" on the
link at any moment. A 1 Gbit/s link with a 56 ms round trip holds 7 MB in flight. That is why
long-distance transfers need large windows (the Transmission Control Protocol (TCP) labs come back
to this; [RFC 7323](https://www.rfc-editor.org/rfc/rfc7323.html) defines the Window Scale option for larger receive windows).

Half-duplex is older than Wi-Fi. Early Ethernet put every host on one shared coaxial cable. A host
listened before it sent. If two collided, both stopped, waited a random time and tried again.

With a switch port per host and separate transmit and receive paths, there is nothing to collide with, and switched full-duplex Ethernet networks
are collision-free ([Wikipedia, "Ethernet"](https://en.wikipedia.org/wiki/Ethernet)). Wi-Fi still shares the
air, so it avoids collisions instead: listen first, wait a random back-off, expect an
acknowledgment.

**Where Ethernet came from.** The shared coaxial cable was Ethernet's first form. Robert Metcalfe wrote a memo dated May 22, 1973, at the Xerox Palo Alto Research Center, titled "Ether Acquisition"
([Computer History Museum](https://www.computerhistory.org/tdih/May/22/)).
Ethernet is named for the historical "luminiferous ether"
once thought to carry electromagnetic radiation.
Metcalfe and David Boggs published the design in Communications of
the Association for Computing Machinery in July 1976
([Metcalfe and Boggs, 1976](https://www.cs.cornell.edu/courses/cs414/2004fa/papers/ethernet/ethernet.htm)).

Digital Equipment Corporation, Intel and Xerox then published a joint specification, the "Blue Book", on September 30, 1980. IEEE's 802.3 standard, based on it, was approved by the IEEE board on June 23, 1983 and published on December 31, 1985
([IEEE, 802.3-1985](https://standards.ieee.org/standard/802_3-1985.html); the Blue Book date is from the
[Computer History Museum catalog record](https://www.computerhistory.org/collections/catalog/102630389)).

</details>

```quiz
question: "The laptop's link to the printer is 100 Mbit/s and 2 meters long. You replace it with a 1 Gbit/s link of the same length. What changes for one small message?"
choices:
  - text: "It arrives ten times sooner, because the link is ten times faster"
    why: "Bit rate is how many bits per second go onto the wire, not how fast a signal travels. A small message spends almost no time being put on the wire, so it gains very little."
  - text: "Its bits go onto the wire ten times faster, but each bit still takes the same time to cross the cable"
    correct: true
    why: "Bit rate (bandwidth) and latency are separate. The signal's travel time depends on distance and the medium, which haven't changed; only the time to push the bits out shrinks."
  - text: "Nothing at all: bit rate only matters on Wi-Fi"
    why: "Bit rate matters on every link. It decides how long a big file takes to send, even though it doesn't change how fast each signal travels."
```

```quiz
question: "Two laptops on the same Wi-Fi channel start sending at exactly the same instant. Why is that a problem there, but not for two ends of a wired Ethernet cable?"
choices:
  - text: "Wi-Fi is half-duplex: everyone shares one radio channel, so two signals at once collide"
    correct: true
    why: "A radio channel is shared by every device on it, so they must take turns. A full-duplex cable lets both ends transmit together: separate wires or fibers for each direction, or (on gigabit copper) electronics that cancel out the local end's own signal."
  - text: "Wi-Fi has a lower bit rate, so it can't carry two messages"
    why: "Speed isn't the issue: even a fast shared channel can only carry one signal at a time. The difference is shared medium versus separate wires for each direction."
  - text: "Wired Ethernet also collides, it just retries faster"
    why: "Modern full-duplex Ethernet has no collisions at all: each end has the link to itself in both directions, so there is nobody to collide with."
```

That works, but it doesn't grow. Connecting every host directly to every other host takes
n × (n − 1) / 2 cables for n hosts. With 10 hosts that's 45 cables and 9 interfaces per host; with 100 hosts
it's 4,950 cables. Real networks use two kinds of box in the middle instead: switches and routers.

```play
zoom: next
think: 4
wait: 1
say: >-
  Two hosts on one cable works, but it doesn't grow. Wiring every host straight to every other takes n
  times n minus one, over two cables: four hosts need the six shown here. How many would ten hosts need?
mark: [null, [host 1, host 2, host 3, host 4], ~]
```

```mermaid
flowchart LR
  h1[host 1] --- h2[host 2]
  h1 --- h3[host 3]
  h1 --- h4[host 4]
  h2 --- h3
  h2 --- h4
  h3 --- h4
```

```play
zoom: same
say: >-
  Forty-five cables, and nine interfaces on every host. A hundred hosts would need 4,950. So real networks
  put two kinds of box in the middle instead: switches and routers. They're the next two Parts.
```

## Switches: one local network

A **switch** is a box with many sockets, called **ports**. Plug every host in a room into it, and
any host can send to any other through it. Instead of every host needing a cable to every other
host, each host needs just one cable to the switch.

```play
zoom: next
say: >-
  Wiring every host to every other doesn't grow, so networks use a switch: a box with many sockets, called
  ports. Every host plugs one cable into the switch, and can then reach any other host through it. Here a
  laptop, a desktop, a printer and a router each sit on their own port.
mark: [switch, [port 1, port 2, port 3, port 4], [laptop, desktop, printer, router]]
```

```mermaid
flowchart TD
  SW[switch]
  SW ---|port 1| A[laptop]
  SW ---|port 2| B[desktop]
  SW ---|port 3| C[printer]
  SW ---|port 4| D[router]
```

How does the switch know which port leads to the printer? It doesn't start out knowing. Every
network interface has a unique hardware address, called its **Media Access Control (MAC) address**,
and every message carries both the sender's MAC address and the receiver's MAC address.

The switch keeps a small lookup table, its **MAC address table**. It maps each MAC address to the
port where that address was last heard. The port a message arrives on is its **ingress port**.
Whenever a message arrives, the switch does two things:

1. **Learn:** it looks at the *source* MAC address and writes down "that address lives behind this
   port" (the ingress port).
2. **Forward or flood:** it looks up the *destination* MAC address in its table. If it finds a
   match, it sends the message out of that one port alone. If it doesn't know yet where the
   destination lives, it **floods** the message: it sends a copy out of every port except the
   ingress port, so the right host is sure to hear it ([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-6500-series-switches/71079-arp-cam-tableissues.html)).

Once the printer replies, the switch learns the printer's port too. From then on, messages between
the laptop and the printer go straight from port 1 to port 3, and the desktop never sees them.

```play
zoom: next
say: >-
  How does the switch know which port leads to the printer? Every network interface has a unique hardware
  address, its MAC address, and every message carries the sender's MAC address and the receiver's. The switch
  keeps a MAC address table: each address, and the port it was last heard on. Once it has heard all four
  hosts, its table looks like this.
mark: [null, null, [MAC address (shortened), Learned on port], ["aa:…:01 (laptop)", "aa:…:02 (desktop)", "aa:…:03 (printer)", "aa:…:r1 (router)"]]
```

| MAC address (shortened) | Learned on port |
|---|---|
| `aa:…:01` (laptop) | port 1 |
| `aa:…:02` (desktop) | port 2 |
| `aa:…:03` (printer) | port 3 |
| `aa:…:r1` (router) | port 4 |

```play
show: next
think: 4
wait: 1
say: >-
  Watch the switch fill that table, starting empty. The laptop sends a print job to the printer, and it
  arrives on port 1. The table is empty, so where does the switch send it?
card: [0, 1, ~]
```

Watch the switch fill that table, one message at a time:

```show
title: A switch learns, floods, then forwards
text: The laptop prints for the first time. The switch starts with an empty MAC address table.
simplifies: Four hosts and three messages, slowed down. MAC addresses are shortened; a real switch also forgets an entry after about five minutes of silence.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: switch}
    laptop: {at: [40, 40], kind: host}
    desktop: {at: [40, 220], kind: host}
    printer: {at: [460, 40], kind: host}
    router: {at: [460, 220], kind: router}
  links:
    - {a: sw1, b: laptop, a_if: port1, b_if: nic}
    - {a: sw1, b: desktop, a_if: port2, b_if: nic}
    - {a: sw1, b: printer, a_if: port3, b_if: nic}
    - {a: sw1, b: router, a_if: port4, b_if: nic}
tables:
  "sw1: MAC address table":
    columns: [MAC address, port]
    rows: []
simulate:
  - caption: "The laptop sends a print job. Source MAC aa:…:01 (the laptop), destination MAC aa:…:03 (the printer). It arrives on port 1."
    send: [{from: laptop, to: sw1, label: "dst aa:…:03", color: "#e8590c"}]
  - caption: Learn. The switch reads the source MAC and writes down that aa:…:01 lives behind port 1, its ingress port.
    ports: {sw1:port1: {text: learned, tone: ok}}
    tables: {"sw1: MAC address table": {set: [["aa:…:01 (laptop)", port 1]]}}
  - caption: Look up. The destination aa:…:03 isn't in the table yet, so the switch floods a copy out of every port except the ingress port. The desktop and the router see the destination isn't their MAC and throw their copies away.
    send:
      - {from: sw1, to: printer, label: "dst aa:…:03", color: "#e8590c"}
      - {from: sw1, to: desktop, label: "dst aa:…:03", color: "#e8590c", drop: not my MAC}
      - {from: sw1, to: router, label: "dst aa:…:03", color: "#e8590c", drop: not my MAC}
    ports: {sw1:port1: null}
  - caption: The printer answers. Its reply arrives on port 3, so the switch learns aa:…:03 lives behind port 3. The destination aa:…:01 is already known, so the reply goes out port 1 alone.
    send: [{path: [printer, sw1, laptop], label: "dst aa:…:01", color: "#c2255c"}]
    ports: {sw1:port3: {text: learned, tone: ok}}
    tables: {"sw1: MAC address table": {set: [["aa:…:03 (printer)", port 3]]}}
  - caption: Now both ends are known. The next page leaves port 3 only; the desktop and the router never see it.
    send: [{path: [laptop, sw1, printer], label: "dst aa:…:03", color: "#e8590c"}]
    ports: {sw1:port3: null}
```

```play
show: A switch learns, floods, then forwards
say: >-
  First the switch learns: the sender's MAC address, the laptop's, lives behind port 1, the ingress port.
  Then it looks up the destination. The printer isn't in the table yet, so the switch floods a copy out of
  every port except port 1. The desktop and the router see the message isn't for their MAC address, and throw
  their copies away. The printer answers on port 3, so the switch learns the printer's port too, and sends the
  reply out of port 1 alone. From then on, the laptop and the printer talk port to port, and the desktop never
  sees their messages.
card: [2, ~, 3, ~, 4, 5]
mark: ["aa:…:01 (laptop)", (none), ~, ~, "aa:…:03 (printer)", ~]
```

Sometimes a host genuinely wants to reach *everyone* at once. For example, it has just joined the
network and shouts "who is the gateway here?". (The gateway is the router that leads out of the
LAN; the next Part explains it.) The host sends a **broadcast**, addressed to the special
all-ones MAC address `ff:ff:ff:ff:ff:ff`. A broadcast is the one message a switch always floods,
even when its table is full: out of every port except the one it arrived on.

Everything joined by switches like this forms one **local area network (LAN)**: the network in one
home, one office floor or one classroom. Hosts on the same LAN can reach each other directly. They
also share one **broadcast domain**: a broadcast sent by any host is heard by all of them. Your
home Wi-Fi is a LAN too. The Wi-Fi box contains a small switch, and the radio is just a link
without a cable.

```play
show: next
say: >-
  Sometimes a host wants to reach everyone at once, like a desktop that has just joined and asks who the
  gateway is. It sends a broadcast, addressed to the special all-ones MAC address. A broadcast is the one
  message a switch always floods, out of every port but the one it came in on, even with a full table. Only
  the router is the gateway, so only the router answers, and the laptop and the printer ignore it.
card: [0, 1, 2, 3]
```

Watch one broadcast reach the whole LAN:

```show
title: A broadcast reaches the whole LAN
text: The desktop has just joined and asks who the gateway is.
simplifies: One broadcast, slowed down. A real host asks with an Address Resolution Protocol (ARP) request or a Dynamic Host Configuration Protocol (DHCP) message; the basics labs show both.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: switch}
    laptop: {at: [40, 40], kind: host}
    desktop: {at: [40, 220], kind: host}
    printer: {at: [460, 40], kind: host}
    router: {at: [460, 220], kind: router}
  links:
    - {a: sw1, b: laptop, a_if: port1, b_if: nic}
    - {a: sw1, b: desktop, a_if: port2, b_if: nic}
    - {a: sw1, b: printer, a_if: port3, b_if: nic}
    - {a: sw1, b: router, a_if: port4, b_if: nic}
simulate:
  - caption: "The desktop sends a broadcast: destination MAC ff:ff:ff:ff:ff:ff, meaning everyone on this LAN. It arrives on port 2."
    send: [{from: desktop, to: sw1, label: "dst ff:ff:…:ff", color: "#1c7ed6"}]
  - caption: The switch never looks a broadcast up. It copies it out of every port except the ingress port, so every host on the LAN hears it. This LAN is one broadcast domain.
    send:
      - {from: sw1, to: laptop, label: broadcast, color: "#1c7ed6"}
      - {from: sw1, to: printer, label: broadcast, color: "#1c7ed6"}
      - {from: sw1, to: router, label: broadcast, color: "#1c7ed6"}
  - caption: Only the router is the gateway, so only the router answers, with an ordinary message addressed to the desktop's MAC. The laptop and the printer read the broadcast and ignore it.
    send: [{path: [router, sw1, desktop], label: "I'm the gateway", color: "#c2255c"}]
```

```play
show: A broadcast reaches the whole LAN
say: >-
  Everything joined by switches like this is one local area network, a LAN: one home, one office floor, one
  classroom. Every host on it hears every broadcast, so a LAN is also one broadcast domain. Your home Wi-Fi is
  a LAN too: the Wi-Fi box holds a small switch, and the radio is a link without a cable. But a switch only
  works inside a LAN, and knows nothing about the world outside. Chain switches across a whole city, and every
  broadcast from every device would flood every link. That's where routers come in, in the next Part.
card: [{still: 2}]
mark: [[laptop, desktop, printer, router, sw1], ~, (none), sw1, (none), ~]
```

A switch only works *inside* a LAN. It knows nothing about the world outside. And if you kept
chaining switches across an entire city, every broadcast from every device would flood every link.
That's where routers come in.

<details class="deeper"><summary>Going deeper: what a MAC address is made of, and how the table really behaves</summary>

A MAC address is 48 bits, written as six bytes in hexadecimal: `aa:c1:ab:d7:f6:9b`
(`start-bits-binary-hex` explains hexadecimal). The first three bytes are the **Organizationally
Unique Identifier (OUI)**. It's a number the Institute of Electrical and Electronics Engineers
(IEEE), a standards body, assigns to an organization such as a manufacturer. The owner of that prefix assigns the last three bytes
([RFC 9542 §2.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1)).

Two bits of the first byte are special:

- The lowest bit says whether the address names one interface (0, unicast) or a group (1,
  multicast or broadcast). 
- The next bit says whether the address was assigned by the prefix's owner, normally the manufacturer (0, "universally
  administered") or set by software (1, "locally administered").

That second bit matters for privacy. Apple devices, for example, use a different Wi-Fi address for each network, to limit tracking
across networks ([Apple Support](https://support.apple.com/en-us/102509)). The `aa:` in the examples above is such an address: `0xaa` is `10101010` in
binary, with the "locally administered" bit set.

The MAC address table has limits a home network never meets:

- **Aging.** An entry that hasn't been refreshed by a message from that address is deleted. The
  default is 300 seconds, the value the IEEE 802.1D bridge standard recommends. Messages for a host
  that has been silent for longer are flooded until it speaks again.
- **Moves.** If the same source MAC shows up on a different port, the switch simply rewrites the
  entry. That is how a laptop moved to another desk keeps working. It also means a host that sends messages with a copied source MAC can pull the entry to its own port.
- **Size.** A switch has room for a fixed number of entries, set by its model and listed on its
  data sheet. When it is full, new addresses can't be learned, so their traffic is flooded to every
  port and every host sees it. A host that fills the table on purpose can force that flooding.
- **Loops.** Flooding assumes the switches form a tree. Join two switches with two cables, and a
  broadcast goes round the loop forever, copied at every turn, until the network melts down. That
  is a "broadcast storm". The Spanning Tree Protocol (STP) blocks the extra links to prevent it ([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9200-series-switches/221191-troubleshoot-layer-2-loops.html));
  the switching module shows it.

</details>

```quiz
question: "The switch has just been switched on, so its MAC address table is empty. The laptop sends a message whose destination is the printer. Who receives a copy?"
choices:
  - text: "Only the printer: the switch reads the destination and picks the right port"
    why: "The switch can only pick one port once it has learned where that MAC lives. With an empty table it doesn't know yet, so it floods."
  - text: "The desktop, the printer and the router: the switch floods it out every port except the ingress port"
    correct: true
    why: "An unknown destination is flooded so the right host is sure to hear it. The desktop and the router see the destination isn't their MAC and discard their copies."
  - text: "Nobody: the switch drops messages for unknown destinations"
    why: "Dropping would make a new switch useless until somehow told every address. Flooding, then learning from the reply, is how it fills the table on its own."
```

```quiz
question: "What does the switch learn when the printer's reply arrives on port 3?"
choices:
  - text: "That the laptop lives behind port 3"
    why: "The switch learns from the source MAC. The reply's source is the printer, so it learns the printer's port."
  - text: "That the printer's MAC address lives behind port 3"
    correct: true
    why: "Every arriving message teaches the switch where its source lives: the ingress port. From now on, messages for the printer go out port 3 alone."
  - text: "The printer's IP address"
    why: "A switch works with MAC addresses only. IP addresses, which the next section introduces, are what routers read."
```

```quiz
question: "Why does a broadcast reach every host on the LAN, even after the switch has learned every MAC address?"
choices:
  - text: "The all-ones MAC ff:ff:ff:ff:ff:ff never appears as a source, so it's never learned, and a switch always floods it"
    correct: true
    why: "Broadcast means everyone, by definition. A switch copies a broadcast out of every port except the ingress port, which is what makes the LAN one broadcast domain."
  - text: "The switch's table is too small to hold the broadcast address"
    why: "Table size has nothing to do with it. Broadcasts are flooded by rule, whatever the table holds."
  - text: "Broadcasts skip the switch and travel on every cable at once"
    why: "Every message on a switched LAN goes through the switch. It's the switch that makes the copies."
```

## Routers: joining networks together

A **router** joins different networks and decides which way each message should go next. It's like
a sorting office at the edge of town. It doesn't deliver to desks. It reads the destination address
on each message and sends it on towards the right town.

The address a router reads is not the MAC address. Every host also has an **Internet Protocol (IP)
address**, such as `192.168.1.10`, given to it by the network it joins. A MAC address only helps
inside one LAN. An IP address also says which network the host is on, so a router anywhere can
steer towards it. A message labeled with IP addresses is called a **packet**. ("What talking
means", below, compares the two kinds of address side by side.)

Routers also stop broadcasts: a router must not forward a packet it received as a link layer broadcast, so a broadcast on your home
LAN never crosses your home router onto the Internet ([RFC 1812 §5.3.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.4)).

In the switch diagram above, the router is plugged into port 4 like any other host. Its other
interface connects to a different network. When a host wants to reach something outside its own
LAN, it hands the packet to the router, called its **default gateway**: the way out.

```play
zoom: next
say: >-
  A switch joins the hosts inside one LAN. A router joins different networks together, and decides which way
  each message should go next. It's like a sorting office at the edge of town: it doesn't deliver to desks, it
  reads the destination address on each message and sends it on toward the right town. The address a router
  reads is not the MAC address. Every host also has an Internet Protocol address, an IP address, such as
  192.168.1.10, given to it by the network it joins. A MAC address only helps inside one LAN, but an IP address
  also says which network the host is on, so a router anywhere can steer toward it. A message labeled with IP
  addresses is called a packet. When the laptop wants something outside its own LAN, like the office server, it
  hands the packet to its router, called its default gateway: the way out. Routers also stop broadcasts: a
  broadcast on your home LAN never crosses your home router onto the Internet.
mark: [(none), [home router, office router], ~, (none), [laptop, server], [home router, the Internet, office router], (none), [laptop, home router], [home router, the Internet]]
```

```mermaid
flowchart TD
  L[laptop] --- R1[home router]
  R1 --- I((the Internet))
  I --- R2[office router]
  R2 --- S[server]
```

A router makes its decision using a **routing table**. It lists destination networks and, for each
one, the **next hop**: the next router (or the outgoing interface) that leads towards it. No router
knows the entire path across the world. Each router only chooses the *next* hop. It's like a road
sign at a junction that says "North -> M1" without listing every turn to your destination. Passing
a packet on one router at a time like this is called **hop-by-hop forwarding**.

The word "gateway" is an old name for a router.

<details class="deeper"><summary>Going deeper: why a router is also called a gateway</summary>

**The word "gateway".** "Default gateway" keeps the router's old name. The early Internet design assumed that networks
would be joined by a layer of packet switches "which were called gateways", each storing a packet
and forwarding it on
([Clark, 1988](https://www.cs.princeton.edu/courses/archive/spring13/cos461/papers/clark88.pdf)).
The routers of today do the same job; the old word survives in host settings.

</details>

Here is a home router's routing table. The `/24` and `/0` after each network are explained in the
fold below.

```play
zoom: next
say: >-
  A router makes its decision using a routing table. Each line is a destination network and its next hop: the
  next router, or the outgoing interface, that leads toward it. In this home router, the home LAN,
  192.168.1.0/24, is directly connected, on the inside interface. Everything else, written 0.0.0.0/0, goes to
  the provider's router, out of the outside interface. No router knows the entire path across the world; each
  one only chooses the next hop. It's like a road sign at a junction that points the way, without listing every
  turn to your destination. Passing a packet on one router at a time like this is called hop-by-hop forwarding.
  A packet for 192.168.1.10 matches both lines. The router picks the line that describes the destination most
  precisely, the longest prefix match, so the /24 wins. A packet for 203.0.113.5 matches only the /0, the
  default route, so it goes to the provider.
mark: [(none), [Destination network, Next hop, Outgoing interface], ["192.168.1.0/24 (home LAN)", directly connected, inside (LAN)], ["everything else (0.0.0.0/0)", "provider's router", outside (towards the provider)], "provider's router", ~, ~, ["192.168.1.0/24 (home LAN)", "everything else (0.0.0.0/0)"], "192.168.1.0/24 (home LAN)", ["everything else (0.0.0.0/0)", "provider's router"]]
```

| Destination network | Next hop | Outgoing interface |
|---|---|---|
| `192.168.1.0/24` (home LAN) | directly connected | inside (LAN) |
| everything else (`0.0.0.0/0`) | provider's router | outside (towards the provider) |

<details class="deeper"><summary>Going deeper: how a router picks a line, and why packets don't loop forever</summary>

A routing table usually has several lines that match a destination. The rule is **longest prefix
match**: the router picks the line that describes the destination most precisely. The number after
the slash says how many leading bits of the address the line pins down. `192.168.1.0/24` fixes the
first 24 bits (`192.168.1`). `0.0.0.0/0` fixes none, and so matches every address.

A packet for `192.168.1.10` matches both lines, and the /24 wins because it is more specific. A
packet for `203.0.113.5` matches only the /0, the **default route**, so it goes to the provider.
The subnetting lesson (`start-subnetting`) shows how to work out which addresses a prefix covers.

Where do the lines come from? Three places:

- **Connected** routes appear by themselves when an interface gets an address.
- **Static** routes are typed in by an engineer.
- **Dynamic** routes are learned from neighboring routers by a routing protocol. Open Shortest
  Path First (OSPF) is one used inside an organization; the Border Gateway Protocol (BGP) is used
  between organizations.

A router that carries the full Internet table holds over a million lines. The Classless
Inter-Domain Routing (CIDR) Report measures the table daily; it counted about 1.09 million Internet
Protocol version 4 (IPv4) prefixes in December 2026. The router must look one up for every packet, at the rate packets
arrive. Networking chips do the lookup with structures such as tries (trees keyed on the address bits) or ternary content-addressable memory ([APNIC Blog](https://blog.apnic.net/2023/01/10/longest-prefix-matching-in-networking-chips/)).

Hop-by-hop forwarding has one danger. If two routers each think the other is the way to a
destination, they pass a packet back and forth. So every IP packet carries a **Time to Live (TTL)**
counter, set by the sender (Linux starts it at 64). Each router subtracts one. The router that takes it to zero
discards the packet and tells the sender. A loop then wastes a few dozen hops instead of running
forever. `basics-ping-traceroute` uses exactly this to discover every router on a path.

</details>

Follow one packet bound for the office server, and one broadcast that never leaves home:

```play
show: next
think: 4
wait: 1
say: >-
  Now follow one packet from the laptop, at 192.168.1.10, to the office server. The server isn't on the
  laptop's LAN, so the laptop hands the packet to its default gateway, the home router. The destination address
  is still the server's, not the router's. The home router looks it up: it matches no local network, only
  everything else, whose next hop is the provider's router, on the outside interface. The provider's router and
  the office router each make the same one-step decision with their own tables, until the office router finds
  the server on its own LAN and delivers it. Now the laptop sends a broadcast. Will it reach the provider?
card: [0, 1, ~, 2, 3, ~, ~]
mark: [[192.168.1.10, server], home router, ~, ["0.0.0.0/0", "provider's router", outside, next hop], [provider, office router, server], 192.168.1.10, provider]
```

```show
title: Hop-by-hop forwarding, and a router stopping a broadcast
text: Each router only chooses the next hop. Nobody holds the whole path.
simplifies: Three routers stand in for the many a real Internet path crosses, and the switch inside the home is left out. Each router's table is cut down to the line it uses.
stage:
  nodes:
    laptop: {at: [30, 130], kind: host, label: 192.168.1.10}
    home: {at: [200, 130], label: home router}
    isp: {at: [420, 130], label: provider}
    office: {at: [640, 130], label: office router}
    server: {at: [850, 130], kind: host, label: server}
  links:
    - {a: laptop, b: home, a_if: wifi, b_if: inside}
    - {a: home, b: isp, a_if: outside, b_if: cust}
    - isp-office
    - office-server
tables:
  "home router: routing table":
    columns: [destination, next hop, egress]
    rows:
      - [192.168.1.0/24, directly connected, inside]
      - [0.0.0.0/0, provider's router, outside]
simulate:
  - caption: The server isn't on the laptop's LAN, so the laptop hands the packet to its default gateway, the home router. The destination address is the server's, not the router's.
    send: [{from: laptop, to: home, label: "dst: server", color: "#e8590c"}]
  - caption: The home router looks the destination up. It matches no local network, only "everything else", whose next hop is the provider's router on the outside interface.
    ports: {home:outside: {text: next hop, tone: ok}}
  - caption: The provider's router and the office router each make the same one-step decision with their own tables, until the office router finds the server on its own LAN and delivers it.
    send: [{path: [home, isp, office, server], label: "dst: server", color: "#e8590c"}]
    ports: {home:outside: null}
  - caption: Now the laptop sends a broadcast. Every host on the home LAN would hear it, but the home router does not copy broadcasts out of its outside interface. Broadcasts stay inside their own LAN.
    send: [{path: [laptop, home, isp], label: broadcast, color: "#1c7ed6", drop: routers stop broadcasts}]
```

```play
show: Hop-by-hop forwarding, and a router stopping a broadcast
say: >-
  No: every host on the home LAN would hear it, but the home router does not copy broadcasts out of its outside
  interface. Broadcasts stay inside their own LAN, and a router is where a broadcast domain ends.
card: [4, ~]
mark: [home router, ~]
```

Links between routers can stretch across a city or an ocean. A network that spans a large area
like that is a **wide area network (WAN)**. A company with offices in three cities joins their LANs
with a WAN.

**The Internet** is what you get when you keep going. It is tens of thousands of separate networks,
each run by a company, university, cloud provider or government. Each of those networks is called
an **Autonomous System (AS)**. Routers join them all, telling each other which addresses they can
reach and agreeing to pass each other's traffic. No one owns the whole thing.

Your home connects to it through your **Internet service provider (ISP)**. Your ISP's routers connect to other providers'
routers, and so on around the world.

```play
zoom: next
say: >-
  Put together, there are three sizes of network. A LAN is one building or room, joined by switches, like your
  home Wi-Fi. Links between routers can stretch across a city or an ocean. A network that spans a large area
  like that is a wide area network, a WAN: a company with offices in three cities joins its LANs with one, and
  so does a bank's branch network. The Internet is what you get when you keep going: tens of thousands of
  separate networks, each run by a company, university, cloud provider or government. Each of those networks is
  called an autonomous system, an AS. Routers join them all, telling each other which addresses they can reach,
  and agreeing to pass each other's traffic. No one owns the whole thing. Your home connects to it through your
  Internet service provider, your ISP, whose routers connect to other providers' routers, and so on around the
  world.
mark: [[LAN, WAN, the Internet], [LAN, one building or room, switches, your home Wi-Fi], routers and long links, [WAN, "cities, countries", "a bank's branch network"], [the Internet, the whole world], routers of many autonomous systems, ~, ~, [the Internet, everything you browse]]
```

| Name | Size | Joined by | Example |
|---|---|---|---|
| LAN | one building or room | switches | your home Wi-Fi |
| WAN | cities, countries | routers and long links | a bank's branch network |
| the Internet | the whole world | routers of many autonomous systems | everything you browse |

<details class="deeper"><summary>Going deeper: how autonomous systems agree to carry each other's traffic</summary>

Each autonomous system has a number, its AS number. AS numbers are handed out by five regional
registries, each a Regional Internet Registry (RIR) for one world region ([Number Resource Organization](https://www.nro.net/about/rirs/)). About 80,000 AS
numbers appear in the global routing table (CIDR Report, December 2026). More have been handed out,
because some networks get a number and never announce it.

Inside its own network, an AS routes however it likes. Between ASes there is one common language,
BGP. In it, each AS tells its neighbors "these address blocks are reachable through me".

Who carries whose traffic is a business decision, not a technical one. A **transit** provider is
paid to carry a customer's traffic to the whole Internet. Two networks can
**peer** instead: they swap traffic between their own customers for free. They can do it at an
Internet exchange point, where many networks connect through shared switches
([Wikipedia, "Internet exchange point"](https://en.wikipedia.org/wiki/Internet_exchange_point)).

Your home ISP buys transit from bigger providers and peers with others. How many ASes a packet from your phone to a news site
crosses depends on who peers with whom; a public BGP looking
glass (a web page that shows a router's view) shows the AS path for any destination.

BGP by itself does not check that an AS is authorized to announce a prefix (RFC 6811 describes how to validate it). So one AS announcing addresses it doesn't own can pull
other people's traffic towards itself.

In 2008 a Pakistani ISP announced a slice of YouTube's addresses, to block the site at home. The announcement leaked to the world and redirected YouTube traffic to Pakistan
for about two hours ([RIPE NCC](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study)). The internet-edge module shows how route origin validation, designed for cases like that, works.

</details>

```quiz
question: "The laptop sends a packet whose destination is the office server. What does the home router need to know to forward it?"
choices:
  - text: "Every router on the path, so it can plan the whole route"
    why: "No router knows the whole path. Each one only picks the next hop; the routers after it make their own choices."
  - text: "Only the next hop for that destination, which its routing table gives as the provider's router"
    correct: true
    why: "That's hop-by-hop forwarding: the home router matches the destination to the 'everything else' line and hands the packet on. The provider's router then decides the next step."
  - text: "The server's MAC address"
    why: "MAC addresses only matter on one link. The server's MAC is no use to a router on another continent; routers steer by the destination IP address."
```

```quiz
question: "Your laptop sends a broadcast on your home LAN. Does it reach your Internet provider?"
choices:
  - text: "Yes, broadcasts go everywhere"
    why: "A broadcast goes everywhere on its own LAN only. If they crossed routers, every broadcast on the Internet would reach every device in the world."
  - text: "No: the home router stops it, because a router joins networks without passing their broadcasts on"
    correct: true
    why: "A router ends the broadcast domain. The laptop, desktop and printer hear it; the provider never does."
  - text: "Only if the home router has a default route"
    why: "The default route is for packets addressed to a specific destination. A broadcast isn't routed at all, default route or not."
```

## Clients and servers

Most conversations on a network have two roles. A **client** is the host that asks for something.
A **server** is the host that waits to be asked and answers. When you open a web page, your browser
is the client and the computer holding the page is the server. It's like a café: the customer
asks, the waiter serves, and the waiter never walks up and starts the order.

```play
zoom: next
say: >-
  Most conversations on a network have two roles. A client is the host that asks for something, and a server is
  the host that waits to be asked and answers. When you open a web page, your browser is the client, and the
  computer holding the page is the server. The client asks for the home page, and the server sends it. Then the
  client asks for the pictures, and the server sends those too. It's like a cafe: the customer asks, the waiter
  serves, and the waiter never walks up and starts the order.
mark: [(none), ["client (your laptop)", "server (the website)"], ~, ['"Please send me the home page"', "here's the page"], ['"Now the pictures, please"', here they are], ["client (your laptop)", "server (the website)"]]
```

```mermaid
sequenceDiagram
  participant C as client (your laptop)
  participant S as server (the website)
  C->>S: "Please send me the home page"
  S->>C: here's the page
  C->>S: "Now the pictures, please"
  S->>C: here they are
```

"Server" describes a job, not a kind of machine. A big computer in a data center can be a
server. It handles thousands of clients at once by keeping each conversation separate. But your
laptop becomes a server if it shares a folder with your television. And one computer can be a
client and a server at the same time. For instance, a web server acts as a client when it fetches
data from a separate database server.

Watch one laptop swap jobs between two conversations:

```play
show: next
say: >-
  "Server" describes a job, not a kind of machine. A big computer in a data center can be a server that handles
  thousands of clients at once by keeping each conversation separate. But watch one laptop swap jobs. You open a
  web page, so the laptop is the client: it speaks first, and asks the web server for the home page. The web
  server was waiting to be asked, so it answers, and it never starts a conversation on its own. Now the
  television asks the laptop for a song from its shared music folder. In this conversation, the television is
  the client, and the laptop is the server. The laptop answers, so it's a server for the television and a client
  of the web server at the same time. A web server works the same way: when it fetches data from a separate
  database server, it's the client in that conversation.
card: [0, ~, ~, 1, 2, 3, ~, 4, ~]
mark: [(none), web server, laptop, [laptop, web server], web server, [television, laptop], ~, laptop, web server]
```

```show
title: Client and server are jobs, not machines
text: The same laptop is a client in one conversation and a server in the next.
simplifies: Each conversation is shown as one request and one answer; the home switch and router in between are left out.
stage:
  nodes:
    tv: {at: [40, 130], kind: host, label: television}
    laptop: {at: [250, 130], kind: host}
    web: {at: [460, 130], kind: host, label: web server}
  links: [tv-laptop, laptop-web]
simulate:
  - caption: You open a web page. The laptop is the client, so it speaks first and asks the web server for the home page.
    send: [{from: laptop, to: web, label: GET home page, color: "#e8590c"}]
    ports: {laptop:web: {text: client, tone: info}, web:laptop: {text: server, tone: ok}}
  - caption: The web server was waiting to be asked. It answers, and never starts a conversation on its own.
    send: [{from: web, to: laptop, label: the page, color: "#c2255c"}]
  - caption: Now the television asks the laptop for a song from its shared music folder. In this conversation the television is the client and the laptop is the server.
    send: [{from: tv, to: laptop, label: play song.mp3, color: "#e8590c"}]
    ports: {tv:laptop: {text: client, tone: info}, laptop:tv: {text: server, tone: ok}}
  - caption: The laptop answers. It's a server for the television and a client of the web server at the same time, because it keeps each conversation separate.
    send: [{from: laptop, to: tv, label: song.mp3, color: "#c2255c"}]
```

Not every conversation is strictly client-to-server. In a **peer-to-peer** exchange, such as a
direct video call or local file sync between two laptops, both hosts send and receive on equal
terms. Even then, one side still has to initiate the contact.

```play
zoom: next
say: >-
  Not every conversation is strictly client to server. In a peer-to-peer exchange, such as a direct video call
  or local file sync between two laptops, both hosts send and receive on equal terms. Even then, one side still
  has to initiate the contact.
mark: [(none), [sends and receives, sends and receives too], initiates the contact]
```

```mermaid
sequenceDiagram
  participant A as laptop 1
  participant B as laptop 2
  A->>B: initiates the contact
  A->>B: sends and receives
  B->>A: sends and receives too
```

```play
zoom: next
say: >-
  So how does one server keep thousands of conversations apart? Its IP address says which machine to reach, but
  one machine runs many services. A second number, the port, says which program on it should get the message.
  This is not a switch port: it's a number carried in the message, not a place to plug a cable. Well-known
  services sit on fixed ports, so clients know where to knock: web pages on 80, plain, and 443, encrypted. The
  Domain Name System, DNS, which turns names into addresses, is on 53, and mail delivery is on 25. The server
  program listens on its port, and waits.
mark: [(none), (none), [Service, Server port], ~, ["80", "443"], ["53", "25"], [Server port]]
```

<details class="deeper"><summary>Going deeper: how one server keeps thousands of conversations apart</summary>

A server's IP address says which machine to reach, but one machine runs many services. A second
number, the **port**, says which program on it should get the message. (This is not a switch port:
it's a number carried in the message, not a place to plug a cable.) Well-known services sit on fixed ports, so clients
know where to knock:

| Service | Server port |
|---|---|
| web pages (plain) | 80 |
| web pages (encrypted) | 443 |
| the Domain Name System (DNS), which turns names into addresses | 53 |
| mail delivery | 25 |

The server program "listens" on its port and waits.

The client picks a port for its own end too: a temporary **ephemeral port**, chosen fresh for each
conversation from a high range. The standards say 49152–65535; Linux uses 32768–60999 by default.

So every conversation is identified by four numbers: client address, client port, server address,
server port. Two browser tabs on the same laptop, talking to the same web server, differ only in
the client port. That is enough for the server to keep their pages apart. The labs show those four
numbers in every capture, starting with `basics-packets`.

</details>

```play
zoom: next
say: >-
  The client picks a port for its own end too: a temporary ephemeral port, chosen fresh for each conversation
  from a high range. So every conversation is identified by four numbers: client address, client port, server
  address and server port. Two browser tabs on the same laptop, talking to the same web server, differ only in
  the client port. That is enough for the server to keep their pages apart.
mark: [client port, [client address, client port, server address, server port], client port, one conversation]
```

Every conversation is identified by those four numbers:

```mermaid
flowchart LR
  CA[client address] --> C((one conversation))
  CP[client port] --> C
  SA[server address] --> C
  SP[server port] --> C
```

```quiz
question: "A web server fetches a customer's order history from a separate database server before building the page. What role does the web server play in that second conversation?"
choices:
  - text: "Server, because it's a big machine in a data center"
    why: "Client and server are jobs within one conversation, not kinds of machine. What matters is who asks."
  - text: "Client: it asks the database server and waits for the answer"
    correct: true
    why: "It's a server for the browser and a client of the database at the same time, keeping each conversation separate."
  - text: "Peer, because both are servers"
    why: "Peer-to-peer means both sides send and receive on equal terms. Here one side clearly asks and the other answers."
```

## What "talking" means for two computers

People who talk need three things: a way to reach each other, an address so the words go to the
right person, and a shared language. Computers need the same three:

1. **A path.** A chain of links, switches and routers from one host to the other.
2. **Addresses.** Every message carries the address it's going to and the address it came from,
   like the front and back of an envelope. You'll meet two kinds in the labs: a hardware address
   for the next hop on the local link, and an Internet address for the final destination.
3. **Agreed rules.** A **protocol** is a set of rules both sides follow: what a message looks like,
   who speaks first, what to do if a message is lost. Every networking name you'll learn, like
   Ethernet, Wi-Fi or the Internet Protocol, is the name of a protocol.

```play
zoom: next
say: >-
  People who talk need three things: a way to reach each other, an address so the words go to the right person,
  and a shared language. Computers need the same three. First, a path: a chain of links, switches and routers
  from one host to the other. Second, addresses: every message carries the address it's going to and the address
  it came from, like the front and back of an envelope. Third, agreed rules. A protocol is a set of rules both
  sides follow: what a message looks like, who speaks first, and what to do if a message is lost. Every
  networking name you'll learn, like Ethernet, Wi-Fi or the Internet Protocol, is the name of a protocol.
mark: [(none), two computers talking, a path, addresses, agreed rules (a protocol), ~, ~]
```

```mermaid
flowchart LR
  T[two computers talking] --> P[a path]
  T --> A[addresses]
  T --> R["agreed rules (a protocol)"]
```

Those rules are published as open standards, so equipment from different companies works together.
The **Internet Engineering Task Force (IETF)** publishes Internet standards in documents called
**Request for Comments (RFC)**. For example, RFC 791 defines Internet Protocol version 4 (IPv4).
The **Institute of Electrical and Electronics Engineers (IEEE)** publishes link standards such as
802.3 (Ethernet) and 802.11 (Wi-Fi). Because everyone follows the same specifications, a phone made
by one company talks smoothly to a router made by another.

```play
zoom: next
say: >-
  Those rules are published as open standards, so equipment from different companies works together. The
  Internet Engineering Task Force, the IETF, publishes Internet standards in documents called Requests for
  Comments, or RFCs. For example, RFC 791 defines Internet Protocol version 4. The Institute of Electrical and
  Electronics Engineers, the IEEE, publishes link standards, such as 802.3 for Ethernet and 802.11 for Wi-Fi.
  Because everyone follows the same specifications, a phone made by one company talks smoothly to a router made
  by another.
mark: [(none), [IETF, Internet standards (RFCs)], "RFC 791: IPv4", [IEEE, link standards, "802.3 Ethernet, 802.11 Wi-Fi"], [IETF, IEEE]]
```

| Body | Publishes | Example |
|---|---|---|
| IETF | Internet standards (RFCs) | RFC 791: IPv4 |
| IEEE | link standards | 802.3 Ethernet, 802.11 Wi-Fi |

<details class="deeper"><summary>Going deeper: why a standard is called a Request for Comments</summary>

**Requests for Comments.** The modest name "Request for Comments" has a story. The series began in April 1969 with "Host
Software" by Steve Crocker, and the early RFCs really were requests for comments, meant to start
conversations rather than to record a standard
([RFC 8700 §1](https://www.rfc-editor.org/rfc/rfc8700.html#section-1)).

Crocker later recalled fearing that his group's notes would offend whoever the official protocol designers were. So the ground
rules were that anyone could say anything and that nothing was official, and to emphasize the point
he labeled the notes "Request for Comments"
([RFC 1000](https://www.rfc-editor.org/rfc/rfc1000.html)). The name stayed after RFCs became the
Internet's formal standards.

</details>

The two kinds of address do different jobs, a bit like a person's name and their postal address:

- The **MAC address** (hardware address) is assigned to each network interface, normally by its manufacturer. Like
  a name, it says *who* something is, not *where* it is. MAC addresses have no geographic
  structure, so a router on the far side of the world cannot tell where `aa:c1:ab:d7:f6:9b` lives.
  MAC addresses are only used to hand a message to the next device on the same link or LAN.

- The **IP address**, such as `192.168.1.10`, is given to a host by its network. It is like a
  postal address with a postal code and a street: hierarchical. The front part names the network and
  the end part names the host. Routers read the network part to steer packets across the world.
  Take your laptop to a café and it gets a new IP address there, but keeps its MAC address. (The
  exception: a device that makes up a private MAC per network, as modern phones do; see the fold
  in "Switches".)

```play
zoom: next
say: >-
  The two kinds of address do different jobs, a bit like a person's name and their postal address. The MAC
  address, the hardware address, is normally assigned by the manufacturer: the IEEE gives it a prefix, and it
  assigns the rest. Like a name, it says who something is, not where it is. MAC addresses have no geographic
  structure, so a router on the far side of the world can't tell where one lives. They're only used to hand a
  message to the next device on the same link or LAN. The IP address, such as 192.168.1.10, is given to a host
  by its network. It's like a postal address with a postal code and a street: hierarchical. The front part names
  the network and the end part names the host, and routers read the network part to steer packets across the
  world. Take your laptop to a cafe, and it gets a new IP address there, but keeps its MAC address.
mark: [[MAC address, IP address], [MAC address, normally the manufacturer], "a name: who", no geographic structure, the next device on the link, [IP address, the network], a postal address, ["hierarchical: network part, then host part", steering packets across the world], [stays the same, changes]]
```

| | MAC address | IP address |
|---|---|---|
| Like | a name: *who* | a postal address |
| Given by | normally the manufacturer | the network |
| Structure | no geographic structure | hierarchical: network part, then host part |
| Used for | the next device on the link | steering packets across the world |
| At a café | stays the same | changes |

So one message carries both kinds of address, in two envelopes, one inside the other:

- The inner envelope is the **packet**. It carries the IP addresses of the two hosts at the ends,
  and it stays the same the whole way.
- The outer envelope is the **frame**. It carries the MAC addresses for one link only: this device
  to the next one. Each router throws the old frame away and wraps the packet in a new one for the
  next link.

The next lesson, `start-layers`, opens those envelopes one by one. Watch the two addresses on one
packet as it crosses two links:

```play
show: next
say: >-
  So one message carries both kinds of address, in two envelopes, one inside the other. The inner envelope is
  the packet: it carries the IP addresses of the two hosts at the ends, and it stays the same the whole way. The
  outer envelope is the frame: it carries the MAC addresses for one link only, this device to the next one.
  Watch both on one packet. The laptop, at 192.168.1.10, wants the server at 203.0.113.5. On the first link, it
  addresses the frame to the next device on its LAN, the home router, by the router's MAC, while the destination
  IP is the server's. The router strips off the old frame, keeps the IP packet as it was, and wraps it in a new
  frame for the next link, addressed to the server's MAC. The destination IP never changed. The next lesson
  opens those envelopes one by one.
card: [0, ~, ~, ~, ~, 1, 2, ~, ~]
mark: [(none), destination IP, destination MAC, (none), [192.168.1.10, 203.0.113.5], ["link 1 (laptop–router)", "home router's MAC"], ["link 2 (router–server)", "server's MAC"], 203.0.113.5, (none)]
```

```show
title: The IP address stays, the MAC address changes at every hop
text: Read the labels on each hop. The final destination is fixed; the next-device address is rewritten.
simplifies: Two links and one router; real paths cross many. Addresses are shortened, and the reply is not shown.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host, label: 192.168.1.10}
    router: {at: [250, 130], label: home router}
    server: {at: [460, 130], kind: host, label: 203.0.113.5}
  links: [laptop-router, router-server]
tables:
  "the packet's addresses":
    columns: [hop, destination IP, destination MAC]
    rows: []
simulate:
  - caption: "The laptop wants 203.0.113.5. On the first link it addresses the frame to the next device on this LAN, the home router, by the router's MAC. The destination IP is the server's."
    send: [{from: laptop, to: router, label: "IP .5 · MAC router", color: "#e8590c"}]
    tables: {"the packet's addresses": {set: [["link 1 (laptop–router)", 203.0.113.5, home router's MAC]]}}
  - caption: The router strips off the old link header, keeps the IP packet as it was, and wraps it in a new frame for the next link, addressed to the server's MAC. The destination IP never changed.
    send: [{from: router, to: server, label: "IP .5 · MAC server", color: "#e8590c"}]
    tables: {"the packet's addresses": {set: [["link 2 (router–server)", 203.0.113.5, server's MAC]]}}
```

```quiz
question: "In the card above, why does the router hand the server's IP packet a new destination MAC address but keep the same destination IP address?"
choices:
  - text: "The MAC address names the next device on this link; the IP address names the final destination"
    correct: true
    why: "Each link needs its own hand-off, so the frame is rebuilt per hop. The IP address is what every router reads to steer the packet, so it stays the same end to end."
  - text: "The router got the server's IP address wrong and is correcting the MAC address instead"
    why: "Nothing is wrong: rewriting the link header at each router is normal. Only the IP destination says where the packet finally goes."
  - text: "MAC addresses change at random to keep the laptop anonymous"
    why: "Nothing here is random. The destination MAC changes hop by hop only because each link's frame is addressed to the next device on that link."
```

### Packets and packet switching

Old telephone networks used **circuit switching**. When you made a call, the network reserved a
dedicated path from end to end for the whole call, even during silences. Early experimenters found the circuit-switched telephone system totally inadequate for linking computers ([Leiner et al.](https://arxiv.org/html/cs/9901011)).

Computer networks use **packet switching** instead. A host cuts a file into small pieces and sends
each piece as its own packet, typically up to 1,500 bytes each on Ethernet. It stamps every packet
with its own source and destination addresses, and sends them one at a time. A film you stream
arrives as millions of packets.

```play
zoom: next
say: >-
  Old telephone networks used circuit switching. When you made a call, the network reserved a dedicated path
  from end to end for the whole call, even during silences. Early experimenters found that telephone system
  totally inadequate for linking computers. So computer networks use packet switching instead. Nothing is
  reserved: a host cuts a file into small pieces, typically up to 1,500 bytes each on Ethernet, and sends each
  piece as its own packet, stamped with its own source and destination addresses.
mark: [[Circuit switching, old telephone networks], reserved for the whole call, ~, [Packet switching, computer networks], [none reserved, "packets, up to 1,500 bytes each on Ethernet"]]
```

| | Circuit switching | Packet switching |
|---|---|---|
| Used by | old telephone networks | computer networks |
| The path | reserved for the whole call | none reserved |
| Sent as | one call | packets, up to 1,500 bytes each on Ethernet |

```play
zoom: next
say: >-
  So a photo goes out as packets, one at a time, and the far end puts the photo together again. A film you
  stream arrives as millions of packets. Packet switching has three big advantages. The first: packets from
  many conversations can take turns on the same link, so a big download doesn't block everyone else. Packets
  can take different paths, or be dropped, so the hosts at each end number them. The receiver can then put them
  back in order, and ask for the missing ones.
mark: [[a photo, packet 1, packet 2, packet 3], ~, (none), network, [packet 1, packet 2, packet 3], photo again]
```

```mermaid
flowchart TD
  F[a photo] --> P1[packet 1]
  F --> P2[packet 2]
  F --> P3[packet 3]
  P1 --> N((network))
  P2 --> N
  P3 --> N
  N --> G[photo again]
```

Packet switching has three big advantages:

1. Packets from many conversations can take turns on the same link, so a big download doesn't
   block everyone else.
2. If a link fails mid-transfer, routers can send the remaining packets along a different path,
   without restarting the conversation.
3. If a single packet is damaged, or dropped because a router's queue overflowed, only that small
   piece has to be sent again.

Packets can take different paths, or be dropped. So the hosts at each end number them: the
receiver can then put them back in order and ask for the missing ones.

<details class="deeper"><summary>Going deeper: the price of packet switching is the queue</summary>

The central bet of packet switching is **statistical multiplexing**: senders
are rarely all active at once, so a link can be shared by more conversations than it could carry
if all of them sent at once.

The cost of that bet is the queue. When several packets arrive for the same outgoing link at the
same instant, the router can send only one; the rest wait in a buffer. A short burst just adds a
little delay. But if more traffic arrives than the link's bit rate can carry, for long enough, the
buffer fills. Then the router has no choice but to **drop** new arrivals.

Drops are not a fault in packet switching. They are how the network says "slow down": TCP senders
treat loss as the signal of congestion and reduce their rate ([RFC 5681](https://www.rfc-editor.org/rfc/rfc5681.html)). The TCP module shows that
feedback loop. The quality of service (QoS) module shows how routers decide whose packets wait and
whose are dropped.

How big is a packet? On Ethernet, the largest IP packet a link carries in one piece is 1,500 bytes.
That limit is the link's **Maximum Transmission Unit (MTU)**. It is the largest data field the
Ethernet standards allow (RFC 894, from 1984, carries IP over it). Some networks raise
it to several thousand bytes ("jumbo frames", most commonly 9,000) to cut per-packet work ([Wikipedia, "Jumbo frame"](https://en.wikipedia.org/wiki/Jumbo_frame)).

</details>

```play
show: next
say: >-
  Watch the other two advantages. The laptop cuts a photo into numbered packets, and packets 1 and 2 take the
  north path. Then the link between north and r4 fails, just as packet 3 crosses it, and packet 3 is lost.
  Nothing reserved the north path, so r1 simply sends packet 4 along the south path instead, and the
  conversation doesn't restart. That's the second advantage: if a link fails mid-transfer, routers can send the
  remaining packets along a different path. The server sees 1, 2 and 4, and asks again for the missing 3. Only
  that one small piece is sent again, along the working path. That's the third advantage: if a single packet is
  damaged, or dropped because a router's queue overflowed, only that small piece has to be sent again.
card: [0, 1, 2, 3, ~, 4, ~, ~]
mark: [(none), [laptop, north], [north, r4], [r1, south], ~, server, "south (resent)", ~]
```

```show
title: Packets find their way around a failed link
text: A photo goes out as numbered packets. Halfway through, a link breaks.
simplifies: Four packets and two possible paths, slowed down. Real routers take a moment to notice a failure and agree a new path; a later lab shows that convergence.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host}
    r1: {at: [220, 130]}
    r2: {at: [420, 40], label: north}
    r3: {at: [420, 220], label: south}
    r4: {at: [620, 130]}
    server: {at: [800, 130], kind: host}
  links: [laptop-r1, r1-r2, r1-r3, r2-r4, r3-r4, r4-server]
tables:
  "server: packets received":
    columns: [packet, path]
    rows: []
simulate:
  - caption: The laptop cuts the photo into packets, each carrying the source and destination addresses and a number. Packets 1 and 2 take the north path.
    send:
      - {path: [laptop, r1, r2, r4, server], label: packet 1, color: "#e8590c"}
      - {path: [laptop, r1, r2, r4, server], label: packet 2, color: "#e8590c", at: 0.5}
    tables: {"server: packets received": {set: [[1, north], [2, north]]}}
  - caption: The r2–r4 link fails just as packet 3 crosses r2. Packet 3 is lost.
    links: {r2:r4: down}
    send: [{path: [r1, r2, r4], label: packet 3, color: "#e8590c", drop: link down}]
  - caption: Nothing reserved the north path, so r1 simply sends packet 4 along the south path instead. The conversation doesn't restart.
    send: [{path: [r1, r3, r4, server], label: packet 4, color: "#e8590c"}]
    tables: {"server: packets received": {set: [[4, south]]}}
  - caption: The server sees 1, 2 and 4 and asks again for the missing 3. Only that one small piece is resent, along the working path.
    send: [{path: [laptop, r1, r3, r4, server], label: packet 3 again, color: "#e8590c"}]
    tables: {"server: packets received": {set: [[3, south (resent)]]}}
```

```quiz
question: "A link fails halfway through sending a photo as packets. What happens to the transfer?"
choices:
  - text: "The whole photo must be sent again, because the reserved path broke"
    why: "That's circuit switching. Packet switching reserves no path, so only the lost piece is resent."
  - text: "Later packets take another path and only the lost packets are resent"
    correct: true
    why: "Every packet carries its own addresses, so routers can steer later ones around the failure. The receiver uses the packet numbers to spot the gap and ask for just that piece."
  - text: "The transfer stops until the link is repaired"
    why: "Only a network with a single path would have to wait. Routers forward each packet on its own, so they can use any working path."
```

## A tour of a home network

Your own home network has every piece from this lesson, mostly hidden inside one box. Here it is
with each part named:

```play
zoom: next
say: >-
  Your own home network has every piece from this lesson, mostly hidden inside one box. The hosts are your
  phone, laptop, desktop, and anything else that browses, streams or prints; each has at least one network
  interface. The links are the Ethernet cables plugged into the back of the box, and the invisible Wi-Fi radio
  channel between the box and every wireless device. The switch is inside the box: the sockets on the back are
  its ports, and the Wi-Fi radio is joined to it too. Everything connected to it, by cable or by Wi-Fi, is one
  LAN. That's why your laptop can print to a printer in the next room without traffic ever leaving the house.
  The router is also inside the box. Its inside interface faces your LAN, and its outside interface faces the
  line to your ISP. It's the default gateway every device in your home uses to reach anything beyond the LAN.
mark: [the home router box, [phone, laptop, desktop], [Wi-Fi, cable], [switch, Wi-Fi radio], [phone, laptop, desktop, Wi-Fi radio, switch], ~, router, [router, your line, Internet provider], [router, the Internet]]
```

```mermaid
flowchart LR
  P[phone] -.-|Wi-Fi| W
  L[laptop] -.-|Wi-Fi| W
  D[desktop] ---|cable| SW
  subgraph box["the home router box"]
    W[Wi-Fi radio] --- SW[switch]
    SW --- R[router]
  end
  R ---|your line| ISP[Internet provider]
  ISP --- I((the Internet))
```

- **The hosts** are your phone, laptop, desktop, television and anything else that browses,
  streams or prints. Each has at least one network interface: a Wi-Fi chip, an Ethernet socket,
  or both.
- **The links** are the Ethernet cables plugged into the back of the box, and the invisible Wi-Fi
  radio channel between the box and every wireless device.
- **The switch** is inside the box. The three or four sockets on the back are its ports, and the
  Wi-Fi radio is joined to it too. Everything connected to it, by cable or by Wi-Fi, is one LAN.
  That's why your laptop can print to a printer in the next room without traffic ever leaving the
  house.
- **The router** is also inside the box. Its inside interface faces your LAN, and its outside
  interface faces the line to your ISP. It's the default gateway every device in your home uses to
  reach anything beyond the LAN.

The box also runs two small services that you'll meet early in the labs:

- **Dynamic Host Configuration Protocol (DHCP):** when your phone joins your Wi-Fi, the box hands
  it an IP address. It also tells the phone where the default gateway is, and gives it the address
  of a Domain Name System (DNS) server, the directory that turns names into addresses ([RFC 2132](https://www.rfc-editor.org/rfc/rfc2132.html), options 3 and 6). So you never have to type any of
  that by hand. `basics-dhcp` shows how that works.
- **Network Address Translation (NAT):** a home router can share one public IP
  address, on its outside interface, among every device inside ([RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html)). It rewrites the source address on outgoing packets, and tracks which reply
  belongs to which device.

```play
zoom: next
say: >-
  The box also runs two small services. One is network address translation, NAT. Your ISP normally gives your
  home just one public IP address, on the router's outside interface. The addresses inside your home, such as
  192.168.1.23, come from blocks set aside for private use, and Internet providers are expected to filter out
  routes to them. So the router shares its one public address among every device inside: it rewrites the source address on outgoing
  packets, and tracks which reply belongs to which device. But if three phones all appear as the same public
  address, the replies look identical. So a home router rewrites the source port too, and gives each outgoing
  conversation its own public port. A reply to public port 40002 can only belong to the second phone. The side
  effect: nobody outside can start a conversation with a device inside, because there's no table entry until the
  inside device speaks first.
mark: [(none), (none), Outside address and port, ["192.168.1.23:51000", "192.168.1.24:51000", "192.168.1.25:49500"], [Inside address and port, Outside address and port], ["192.168.1.23:51000", "192.168.1.24:51000", "192.168.1.25:49500"], ["public address :40001", "public address :40002", "public address :40003"], ["192.168.1.24:51000", "public address :40002"], Inside address and port]
```

<details class="deeper"><summary>Going deeper: private addresses, and how NAT tells three phones apart</summary>

The addresses inside your home, such as `192.168.1.23`, come from three blocks set aside for
private use by RFC 1918: `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`. Many homes use
the same `192.168.1.x` numbers, which is fine because these addresses have no meaning outside each home, and Internet providers are
expected to filter out routes to them ([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)). They exist to conserve globally unique address space ([RFC 1918 §4](https://www.rfc-editor.org/rfc/rfc1918.html#section-4)): there are only about
4.3 billion IPv4 addresses.

Rewriting the source address alone can't work for more than one device: if three phones all
appear as the same public address, the replies look identical. So a home router rewrites the
**source port** too (this is strictly "port address translation", but everyone calls it NAT).
Each outgoing conversation gets its own public port, and the router remembers the pairing:

| Inside address and port | Outside address and port | Remote server |
|---|---|---|
| `192.168.1.23:51000` | public address `:40001` | news server :443 |
| `192.168.1.24:51000` | public address `:40002` | news server :443 |
| `192.168.1.25:49500` | public address `:40003` | news server :443 |

A reply to public port 40002 can only belong to the second phone. The side effect is that nobody
outside can start a conversation with a device inside: there is no table entry until the inside
device speaks first. That's why hosting a game server at home needs a "port forward", a fixed
entry typed in by hand.

The table is extra state kept in the network, which NAT's authors named as its cost.

**Why NAT was proposed anyway.** NAT began as a stopgap. RFC 1631 (May 1994), by K. Egevang and P. Francis, proposed it as an
easy way to hold down demand for addresses, alongside CIDR, until protocols with larger addresses were
ready. It rested on one observation: only a small share of the hosts in a network talk to the
outside at any one time.

The authors named the cost plainly. NAT takes away the end-to-end
significance of an IP address and makes up for it with extra state in the network. Its big
advantage was that it could be installed incrementally, without changes to hosts or routers
([RFC 1631 §1](https://www.rfc-editor.org/rfc/rfc1631.html#section-1)).

</details>

Now follow one tap on your phone. You open a news app, which wants headlines from `news.example`.
First, the phone cannot address packets to a name: routers only understand IP addresses. So it
sends a quick question to **DNS**, the Internet's directory, to look up
the IP address for `news.example`.

With the IP address in hand, the phone acts as a client. It builds packets asking the news server
for today's headlines. The news server's IP address is not on your home LAN, so the phone wraps
each packet in a frame addressed to the home router's MAC address, and sends it over Wi-Fi. The
switch inside the box passes it to the router.

The router translates the phone's private IP address to the home's public IP address. It sends the
packets up the line to your ISP. From there, routers belonging to several different autonomous
systems pass them on hop by hop. They reach the network where the news server lives, and a switch
there hands them to the server. The server answers, and the answer makes the same trip in reverse.

```play
show: next
say: >-
  Now follow one tap on your phone: you open a news app, which wants headlines from news.example. First the
  phone joins the Wi-Fi, and the box's other service, the Dynamic Host Configuration Protocol, DHCP, hands it an
  IP address. It also tells the phone where the default gateway is, and gives it the address of a DNS server, so
  you never type any of that by hand. Next, a name: the phone can't address packets to news.example, because
  routers only understand IP addresses. So it sends a quick question to DNS, the Internet's directory, and the
  home router rewrites the private source address to the home's public address on the way out. The DNS server
  answers with the news server's IP address, and the router's NAT table hands the reply back to the phone. With
  the address in hand, the phone acts as a client, and asks the news server for today's headlines. The news
  server isn't on the home LAN, so the phone wraps each packet in a frame addressed to the home router's MAC,
  and sends it over Wi-Fi to its default gateway. From the provider, routers pass the packets on hop by hop, to
  the network where the news server lives. The server answers, and the answer makes the same trip in reverse:
  the router's NAT table says which inside device asked, and the phone gets its headlines. How long all of that
  takes depends on the distance, the links and devices on the way, and what is already cached, remembered from
  last time. To a person it usually feels instant. Each lab in this course slows one part of that journey down,
  so you can watch it happen.
card: [0, 1, ~, ~, 2, 3, 4, ~, ~, 5, ~, ~, ~]
mark: [news.example, [192.168.1.23, home router], ~, news.example, [DNS server, public address], [DNS server, 192.168.1.23], news.example, home router, [provider, news.example], [news.example, 192.168.1.23], (none), ~, ~]
```

```show
title: One tap on your phone, start to finish
text: The phone joins the Wi-Fi, looks up a name, and fetches the headlines through the home router.
simplifies: The provider's network and the Internet are drawn as one router each; DNS is shown as one question and one answer. Addresses are shortened.
stage:
  nodes:
    phone: {at: [40, 130], kind: host, label: 192.168.1.23}
    home: {at: [220, 130], label: home router}
    isp: {at: [420, 130], label: provider}
    dns: {at: [620, 40], kind: host, label: DNS server}
    news: {at: [620, 220], kind: host, label: news.example}
  links:
    - {a: phone, b: home, a_if: wifi, b_if: inside}
    - {a: home, b: isp, a_if: outside, b_if: cust}
    - isp-dns
    - isp-news
tables:
  "home router: NAT table":
    columns: [inside address, outside address]
    rows: []
simulate:
  - caption: The phone joins the Wi-Fi and asks for its settings. The home router's DHCP service hands it an IP address, the default gateway and a DNS server's address.
    send:
      - {from: phone, to: home, label: DHCP request, color: "#1c7ed6"}
      - {from: home, to: phone, label: "192.168.1.23, gw, DNS", color: "#1c7ed6", at: 0.8}
    ports: {phone:wifi: {text: 192.168.1.23, tone: ok}}
  - caption: The app wants news.example, but packets need an IP address. The phone asks the DNS server; the home router rewrites the private source address to the home's one public address on its way out.
    send: [{path: [phone, home, isp, dns], label: "where is news.example?", color: "#e8590c"}]
    tables: {"home router: NAT table": {set: [[192.168.1.23, public address]]}}
  - caption: The DNS server answers with the news server's IP address. The home router looks the reply up in its NAT table and hands it on out of its inside interface; the phone has its answer.
    send: [{path: [dns, isp, home, phone], label: "news.example = 198.51.100.7", color: "#c2255c"}]
  - caption: Now the phone, as a client, asks the news server for the headlines. The news server isn't on the home LAN, so the first hop is the default gateway; the provider's routers carry it on hop by hop.
    send: [{path: [phone, home, isp, news], label: GET headlines, color: "#e8590c"}]
  - caption: The server answers. The reply's destination is the home's public address; the router's NAT table says which inside device asked, and it hands the headlines out of its inside interface, where the phone receives them.
    send: [{path: [news, isp, home, phone], label: headlines, color: "#c2255c"}]
```

```quiz
question: "Why does the phone send a DNS question before it asks the news server for anything?"
choices:
  - text: "Routers only understand IP addresses, so the phone must turn the name news.example into one first"
    correct: true
    why: "Every packet carries a destination IP address, and routers steer by it. DNS is the directory that turns a name into that address."
  - text: "DNS gives the phone its own IP address"
    why: "That's DHCP's job. DNS only looks names up; the phone already has its address before it asks."
  - text: "The DNS server forwards the request on to the news server"
    why: "DNS only answers the question. The phone then sends its own request, addressed to the news server's IP address."
```

```quiz
question: "Three phones in your home load the news at once, but your provider gave you only one public address. How do the replies get back to the right phone?"
choices:
  - text: "Each reply is broadcast on the home LAN and the right phone keeps it"
    why: "Replies are addressed, not broadcast. The router knows exactly which phone each one belongs to."
  - text: "The home router's NAT table records which inside device each outgoing conversation came out of, and uses it to deliver each reply"
    correct: true
    why: "Network Address Translation rewrites the private source address on the way out and remembers the mapping, so each reply's destination can be put back to the right private address."
  - text: "The news server sends each reply to the phone's private address directly"
    why: "Private addresses like 192.168.1.23 aren't reachable across the Internet. The server only ever sees and answers the home's public address."
```

How long all of that takes depends on the distance, the links and devices on the way, and what is
already cached (remembered from last time). To a person it usually feels instant. Each lab in this course slows one part of
that journey down so you can watch it happen.

## When things go wrong

Even at this high level, knowing the four parts (hosts, links, switches and routers) lets you
narrow down a problem fast:

```play
zoom: next
say: >-
  Even at this high level, knowing the four parts, hosts, links, switches and routers, lets you narrow down a
  problem fast. If the laptop can't reach anything, not even the home router's settings page, look at the link
  or interface: an unplugged cable, Wi-Fi disconnected, or a dead switch port. If the laptop can print to the
  local printer, but can't load any website, the LAN works, so the fault is at the default gateway or beyond:
  the router, the gateway or the ISP. And if websites won't load by name, but reaching a known IP address works,
  it's DNS: the path and the routers work, and only the name-to-address lookup is broken.
mark: [[Symptom, What it points to], ["Laptop can't reach anything, not even the home router's settings page", "Link or interface: unplugged cable, Wi-Fi disconnected, or a dead switch port"], ["Laptop can print to the local printer, but can't load any website", "Router, gateway or ISP: the LAN works, so the fault is at the default gateway or beyond"], ["Websites won't load by name, but reaching a known IP address works", "DNS: the path and routers work, only name-to-address lookup is broken"]]
```

| Symptom | What it points to |
|---|---|
| Laptop can't reach anything, not even the home router's settings page | **Link or interface:** unplugged cable, Wi-Fi disconnected, or a dead switch port |
| Laptop can print to the local printer, but can't load any website | **Router, gateway or ISP:** the LAN works, so the fault is at the default gateway or beyond |
| Websites won't load by name, but reaching a known IP address works | **DNS:** the path and routers work, only name-to-address lookup is broken |

Here is the second row of that table played out: the LAN works, the way out doesn't.

```play
show: next
think: 4
wait: 1
say: >-
  Here is the second row played out: the laptop tries something close, then something far. First test, the
  local printer. The message stays on the LAN and gets an answer, so the laptop's link and interface are fine.
  Second test, the home router itself. It answers too, so the default gateway is reachable. Third test, a
  website. Where will that one stop?
card: [0, 1, ~, 2, ~, ~, ~]
mark: [(none), printer, [printer, LAN works], home router, [home router, gateway OK], website, ~]
```

```show
title: Narrowing down "the Internet is broken"
text: The laptop tries something close, then something far. Where the test stops failing tells you where the fault is.
simplifies: The checks are shown as single messages; in the labs you'll do them with ping. The fault here is the line between the home router and the provider.
stage:
  nodes:
    laptop: {at: [40, 130], kind: host}
    printer: {at: [200, 30], kind: host}
    home: {at: [250, 220], label: home router}
    isp: {at: [470, 220], label: provider}
    web: {at: [700, 220], kind: host, label: website}
  links:
    - laptop-printer
    - laptop-home
    - {a: home, b: isp, a_if: outside, b_if: cust}
    - isp-web
start:
  links: {home:outside: down}
simulate:
  - caption: First test, the local printer. The message stays on the LAN and gets an answer, so the laptop's link and interface are fine.
    send:
      - {from: laptop, to: printer, label: print test, color: "#e8590c"}
      - {from: printer, to: laptop, label: OK, color: "#c2255c", at: 0.8}
    ports: {laptop:printer: {text: LAN works, tone: ok}}
  - caption: Second test, the home router itself. It answers too, so the default gateway is reachable.
    send:
      - {from: laptop, to: home, label: hello gateway, color: "#e8590c"}
      - {from: home, to: laptop, label: OK, color: "#c2255c", at: 0.8}
    ports: {laptop:home: {text: gateway OK, tone: ok}}
  - caption: Third test, a website. The packet reaches the home router but dies at its outside interface, because the line to the provider is down. The fault is at the gateway's outside link or beyond, not in the house.
    send: [{path: [laptop, home, isp], label: "dst: website", color: "#e8590c", drop: line down}]
    ports: {home:outside: {text: no link, tone: bad}}
```

```play
show: Narrowing down "the Internet is broken"
say: >-
  The packet reaches the home router, but dies at its outside interface, because the line to the provider is
  down. Everything inside the house answers, and everything beyond the gateway fails. So the fault is at the
  gateway's outside link or beyond, not in the house.
card: [3, ~, ~]
mark: [[home router, no link], [LAN works, gateway OK], [no link, provider]]
```

The same method with real commands, from the course's ping and traceroute lab. There, something
near answers and something far doesn't:

```play
show: next
say: >-
  The same method works with real commands, from the course's ping and traceroute lab. Near first: a ping from
  the client to its own gateway, 192.168.1.1. It answers all three pings, so the client's cable, its address and
  the LAN all work. Then far: traceroute lists each router on the way to a server two routers away. The first
  two answer: the gateway, then the next router. From the third line on, nothing answers: each star is a probe
  with no reply. Something past the second router isn't answering. The client's own network is fine, and the
  fault is further out. The next lesson turns that intuition into a systematic model.
card: [0, 1, ~, 2, ~, 3, ~, ~, ~]
mark: [(none), ping -c3 192.168.1.1, "3 received, 0% packet loss", traceroute -n -q1 -w1 -m6 192.168.2.10, ["1.835 ms", "10.0.1.1"], "*", ~, ~, (none)]
```

```show
title: Near first, then far, with ping and traceroute
text: "A client in the basics-ping-traceroute lab. First a ping to its own gateway, then a trace toward a server two routers away."
simplifies: "Output from that lab's own run, as its README prints it; the trace is cut after four of its six lines. You'll run these yourself in that lab."
scene: {type: terminal, host: "root@client", prompt: "#", from: "basics-ping-traceroute: ping and traceroute on client (pyite/host)"}
simulate:
  - caption: "Near: the gateway, 192.168.1.1, answers all three pings. The client's cable, its address and the LAN all work."
    run:
      cmd: ping -c3 192.168.1.1
      out: |
        64 bytes from 192.168.1.1: icmp_seq=1 ttl=64 time=1.83 ms
        64 bytes from 192.168.1.1: icmp_seq=2 ttl=64 time=1.66 ms
        64 bytes from 192.168.1.1: icmp_seq=3 ttl=64 time=1.52 ms
        --- 192.168.1.1 ping statistics ---
        3 packets transmitted, 3 received, 0% packet loss, time 2003ms
      hl: {"3 received, 0% packet loss": ok}
  - caption: "Far: traceroute lists each router on the way. The first two answer: the gateway, then the next router."
    run:
      cmd: traceroute -n -q1 -w1 -m6 192.168.2.10
      out: |
         1  192.168.1.1  1.835 ms
         2  10.0.1.1  1.597 ms
      hl: {"10.0.1.1": ok}
  - caption: "From the third line on, nothing answers (each * is a probe with no reply). Something past the second router isn't answering. The client's own network is fine; the fault is further out."
    run:
      out: |
         3  *
         4  *
      hl: {"*": bad}
```

```quiz
question: "You can open the home router's settings page and print to the printer, but no website loads, not even by IP address. Where should you look first?"
choices:
  - text: "The laptop's Wi-Fi"
    why: "The laptop is clearly on the LAN: it reaches the printer and the router. A broken Wi-Fi link would stop those too."
  - text: "DNS"
    why: "A DNS fault breaks names only. Here even a known IP address fails, so the path itself is broken."
  - text: "The router's outside link or the provider: the LAN works, the way out doesn't"
    correct: true
    why: "Everything inside the house answers, and everything beyond the gateway fails, so the fault sits at the gateway's outside interface or further along."
```

The next lesson, `start-layers`, turns that intuition into a systematic model.

## Summary

- Every network is built from four parts: hosts, where messages start and end; links, which join two interfaces; switches; and routers.
- A link's bit rate says how fast bits go onto the wire, and its latency says how long each bit takes to cross. Raising the bit rate does not shorten the latency.
- A switch learns which port each source MAC address is behind, sends a message for a known address out of that one port, and floods unknown destinations and broadcasts out of every port except the ingress port.
- A router joins networks, stops broadcasts, and uses its routing table to choose only the next hop for each packet. No router knows the whole path.
- Client and server are jobs within one conversation, not kinds of machine: the client asks, and the server waits and answers.
- To talk, two computers need a path, addresses and agreed rules. The packet's IP addresses name the two ends, while the frame's MAC addresses name one link's sender and receiver and are replaced at every router.
- Packet switching reserves no path, so conversations share links, later packets can go around a failed link, and only the lost pieces are sent again.
- Testing something near and then something far narrows a fault down to the link, to the gateway and beyond, or to name lookup.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host | a device that uses the network, where messages start and end | Hosts, interfaces and links |
| Network interface | the hardware where the network plugs into a host, often called a NIC | Hosts, interfaces and links |
| Latency | how long a signal takes to cross a link | Hosts, interfaces and links |
| MAC address | the hardware address of a network interface, used to reach the next device on the same link or LAN | Switches: one local network |
| Flooding | sending a copy of a message out of every port except the one it arrived on | Switches: one local network |
| Broadcast domain | all the hosts that hear a broadcast sent by any one of them | Switches: one local network |
| Default gateway | the router a host hands packets to when the destination is outside its own LAN | Routers: joining networks together |
| Next hop | the next router, or the outgoing interface, that leads towards a destination | Routers: joining networks together |
| Autonomous System | one of the separately run networks that make up the Internet | Routers: joining networks together |
| Protocol | a set of rules both sides of a conversation follow | What "talking" means for two computers |
| Packet | a message labeled with IP addresses, which stay the same from end to end | What "talking" means for two computers |
| Frame | the outer envelope around a packet, with MAC addresses for one link only | What "talking" means for two computers |

## Check your understanding

1. Your phone, your home Wi-Fi box and a website's computer: which of them are hosts?

   <details class="deeper"><summary>Answer</summary>

   The phone and the website's computer are hosts: messages start and end there. The Wi-Fi box
   is a router with a small switch inside, passing other devices' messages along. (It can also be
   a host for some jobs, like its own settings page or its DHCP service.)

   </details>

2. What does a switch do that a router doesn't, and the other way round?

   <details class="deeper"><summary>Answer</summary>

   A switch connects hosts within one LAN, learns which MAC address sits behind each port, and
   delivers frames to the right port (flooding broadcasts to everyone on the LAN). A router joins
   different networks, stops broadcasts, and uses its routing table to choose the next hop towards
   a packet's final IP destination.

   </details>

3. A laptop has an Ethernet socket and Wi-Fi. How many network interfaces does it have?

   <details class="deeper"><summary>Answer</summary>

   Two. Each one connects to a network on its own and has its own MAC address.

   </details>

4. You share your laptop's music folder with your television. Which is the client and which is the server?

   <details class="deeper"><summary>Answer</summary>

   The television asks for the music, so it's the client. Your laptop answers, so it's the server.
   Being a server is a job, not a type of machine.

   </details>

5. Why do computers send data as many small packets instead of one big message or a dedicated circuit?

   <details class="deeper"><summary>Answer</summary>

   If a packet is lost, only that small piece is sent again. Packets from many conversations can
   share the same links, without reserving capacity that sits idle. And if a link fails, routers
   can steer later packets around it.

   </details>

## Where you'll see this

- `basics-packets`: open real packets and follow one across two routers.
- `basics-ipv4-addressing`: how a host decides whether a destination is on its own LAN or needs the gateway.
- `basics-ethernet-arp`: how a switch and the hosts on a LAN deliver each message.
- `basics-ping-traceroute`: find every router on the path between a client and a server.
- `basics-dhcp`: how a host gets its IP address, gateway and DNS server automatically.
- `basics-dns`: how names are turned into IP addresses before the first packet is sent.
- `switching-mac-learning`: how a switch learns which host is behind which port.
- `routing-static`: how routers use their routing tables to decide which way to send packets.

## Reference

- [ITU, Facts and Figures 2025: Internet use](https://www.itu.int/itu-d/reports/statistics/2025/10/15/ff25-internet-use/): 74 percent of the world's population, about 6 billion people, online in 2025 (Introduction).

- [CIDR Report](https://www.cidr-report.org/as2.0/): daily measurement of the size of the global IPv4 routing table

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): Internet Protocol (IPv4) architecture, addressing and packet forwarding.

- [RFC 1122](https://www.rfc-editor.org/rfc/rfc1122.html): Requirements for Internet Hosts — Communication Layers.

- [IEEE 802.3](https://standards.ieee.org/ieee/802.3/10422/): Ethernet wired local area network standard.

- [IEEE 802.11](https://standards.ieee.org/ieee/802.11/7028/): Wireless LAN (Wi-Fi) standard.

- [IEEE 802.1Q](https://standards.ieee.org/ieee/802.1Q/10323/): bridges and MAC learning (switch fold).

- [RFC 4188, `dot1dTpAgingTime`](https://www.rfc-editor.org/rfc/rfc4188.html): "802.1D-1998 recommends a default of 300 seconds" for MAC aging (switch fold).

- [IEEE Registration Authority, MAC addresses](https://standards.ieee.org/products-programs/regauth/): the OUI, and the unicast/multicast and universal/local bits.

- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): a router decrements TTL and discards at zero; [RFC 1812 §5.2.4.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.3): longest prefix match.

- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): the private address blocks; [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html): traditional NAT and port translation (NAT fold).

- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6): port ranges, dynamic ports 49152–65535 (client and server fold).

- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): BGP, the protocol between autonomous systems.

- [RIPE NCC, YouTube hijacking: a case study (2008)](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study): the 2008 YouTube route hijack (24 February 2008, 18:47 to 21:01 UTC).

- [Geoff Huston, AS number report](https://www.potaroo.net/tools/asns/): assigned versus advertised AS numbers (autonomous systems fold).

- [Wikipedia, "Gigabit Ethernet"](https://en.wikipedia.org/wiki/Gigabit_Ethernet): 1000BASE-T uses four pairs for simultaneous transmission in both directions with echo cancellation; 100BASE-TX uses a pair in each direction.

- [Wikipedia, "CSMA/CA"](https://en.wikipedia.org/wiki/Carrier-sense_multiple_access_with_collision_avoidance): listen before transmit, random backoff, acknowledgment (duplex fold).

- [Corning SMF-28e+ LL](https://www.corning.com/media/worldwide/coc/documents/Fiber/SMF-28e%2BLL.pdf): group index about 1.468 (delay fold).

- [Linux ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `ip_default_ttl` (default 64) and `ip_local_port_range` (default 32768–60999) (router and client-server folds).

- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): IP over Ethernet, 1,500-byte maximum data field (packet switching fold).

- David D. Clark, ["The Design Philosophy of the DARPA Internet Protocols"](https://www.cs.princeton.edu/courses/archive/spring13/cos461/papers/clark88.pdf), Proc. SIGCOMM '88, Computer Communication Review 18(4), August 1988, §2 (gateways as the Internet's packet switches; why packet switching), §3 (survivability as the first goal, for a military context) (Introduction; gateway fold).

- Metcalfe and Boggs, ["Ethernet: Distributed Packet Switching for Local Computer Networks"](https://www.cs.cornell.edu/courses/cs414/2004fa/papers/ethernet/ethernet.htm), CACM, July 1976: tapped coaxial cable, carrier sense, random retransmission, the name from the luminiferous ether.

- [Computer History Museum](https://www.computerhistory.org/tdih/May/22/): the May 22, 1973 memo "Ether Acquisition".

- [IEEE, 802.3-1985](https://standards.ieee.org/standard/802_3-1985.html): board approval June 23, 1983, published December 31, 1985.

- [Computer History Museum catalog](https://www.computerhistory.org/collections/catalog/102630389): the Xerox, Intel and DEC Blue Book dated September 30, 1980 (delay fold).

- [Wikipedia, "Ethernet"](https://en.wikipedia.org/wiki/Ethernet): switched full-duplex networks are collision-free (duplex fold).

- [RFC 8700 §1](https://www.rfc-editor.org/rfc/rfc8700.html#section-1): H. Flanagan, Ed., Fifty Years of RFCs, December 2019: the series began in April 1969 with "Host Software" by Steve Crocker, and early RFCs started conversations; [RFC 1000](https://www.rfc-editor.org/rfc/rfc1000.html), J. Reynolds and J. Postel, August 1987, "The Origins of RFCs" by Stephen D. Crocker: why the notes were labeled "Request for Comments" (standards fold).

- Leiner, Cerf, Clark, Kahn, Kleinrock, Lynch, Postel, Roberts and Wolff, ["A Brief History of the Internet"](https://arxiv.org/html/cs/9901011) (arXiv cs/9901011): Kleinrock's 1961 paper, the 1964 RAND paper, "packet" adopted from NPL (Davies and Scantlebury), and the false nuclear-war rumor (Introduction).

- [RFC 1631 §1](https://www.rfc-editor.org/rfc/rfc1631.html#section-1): K. Egevang and P. Francis, The IP Network Address Translator (NAT), May 1994: NAT as an easy way to hold down address demand until long-term solutions, beside CIDR, the small share of hosts talking outside, loss of end-to-end significance and added state, incremental installation (NAT fold).

- [RFC 9542](https://www.rfc-editor.org/rfc/rfc9542.html) §2.1: IEEE-assigned prefix, owner assigns the rest.

- [Apple Support, private Wi-Fi addresses](https://support.apple.com/en-us/102509).

- [Cisco, Catalyst 6500 ARP and CAM table issues](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-6500-series-switches/71079-arp-cam-tableissues.html): learning from the source address, flooding when the destination is unknown.

- [Cisco, Layer 2 loops on Catalyst 9000](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9200-series-switches/221191-troubleshoot-layer-2-loops.html): broadcast storms.

- [RFC 1812 §5.3.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.4): no forwarding of link layer broadcasts.

- [Number Resource Organization, RIRs](https://www.nro.net/about/rirs/).

- [Wikipedia, "Internet exchange point"](https://en.wikipedia.org/wiki/Internet_exchange_point).

- [RFC 6811](https://www.rfc-editor.org/rfc/rfc6811.html): BGP prefix origin validation.

- [RFC 5681](https://www.rfc-editor.org/rfc/rfc5681.html): loss as the signal of congestion.

- [RFC 2132](https://www.rfc-editor.org/rfc/rfc2132.html): DHCP router and DNS options.

- [APNIC Blog](https://blog.apnic.net/2023/01/10/longest-prefix-matching-in-networking-chips/): router lookup structures.

- [Wikipedia, "Jumbo frame"](https://en.wikipedia.org/wiki/Jumbo_frame).

- [IANA, service names and ports](https://www.iana.org/assignments/service-names-port-numbers/): 25, 53, 80, 443.