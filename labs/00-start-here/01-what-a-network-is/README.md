# What a network is

You use networks all day: loading a web page, sending a message, streaming a film. Every lab in
this course builds or repairs a small piece of one. This lesson gives you the picture those pieces
fit into: the four kinds of thing every network is made of, how switches and routers actually move
messages, how small networks join into the Internet, and what it really means for two computers to
"talk". There's nothing to run. Just read, and look at the diagrams.

## Hosts, interfaces and links

A **network** is a set of devices connected so they can send each other messages. The devices
that actually *use* the network, where messages start and end, are called **hosts**. Your laptop
is a host. So are your phone, a printer, a smart television and the computer in a data centre that
serves a website.

A host connects through a **network interface**, often called a **Network Interface Card (NIC)**:
the piece of hardware where the network plugs in. It's the Ethernet socket on a laptop (Ethernet is
the standard almost every wired network uses), or the Wi-Fi chip inside a phone. An interface is
like a door in a house. Most hosts have one or two; a laptop with Ethernet and Wi-Fi has two doors,
each with its own hardware address, and can use either or both at the same time.

A **link** is whatever joins two interfaces: a copper cable, a glass fibre, or a Wi-Fi radio
channel. Every link has three practical properties that show up throughout networking:

- **Bandwidth (bit rate):** how many bits per second the link can push onto the wire, measured in
  megabits per second (Mbit/s) or gigabits per second (Gbit/s). Because there are 8 bits in a byte,
  a 100 Mbit/s link carries at most 12.5 megabytes per second (MB/s) — and slightly less once
  headers are counted.
- **Latency (delay):** how long a signal takes to cross the link. Light in glass fibre travels at
  about 200,000 kilometres per second (roughly two-thirds of its speed in a vacuum), so a signal
  from London to New York takes about 28 milliseconds each way, no matter how fast the link's bit
  rate is.
- **Duplex:** whether both ends can transmit at once. Modern wired Ethernet is **full-duplex**: one
  pair of wires (or one fibre) carries traffic out while another carries traffic in simultaneously.
  Wi-Fi shares one radio channel, so devices take turns (**half-duplex**): if two transmit at the
  same instant, their signals collide.

The simplest possible network is two hosts and one link:

```mermaid
flowchart LR
  A[laptop] ---|link| B[printer]
```

That works, but it doesn't grow. Connecting every host directly to every other host requires
n × (n − 1) / 2 cables. With 10 hosts that's 45 cables and 9 interfaces per host; with 100 hosts
it's 4,950 cables. Real networks use two kinds of box in the middle instead: switches and routers.

## Switches: one local network

A **switch** is a box with many sockets, called **ports**. Plug every host in a room into it, and
any host can send to any other through it. Instead of every host needing a cable to every other
host, each host needs just one cable to the switch.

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

The switch keeps a small lookup table — its **MAC address table** — mapping each MAC address to
the port where it was last heard. Whenever a message arrives on a port, the switch does two things:

1. **Learn:** it looks at the *source* MAC address and writes down "that address lives behind this
   port".
2. **Forward or flood:** it looks up the *destination* MAC address in its table. If it finds a
   match, it sends the message out of that one port alone. If it doesn't know where the destination
   lives yet, it **floods** a copy out of every other port so the right host is sure to hear it.

Once the printer replies, the switch learns the printer's port too. From then on, messages between
the laptop and the printer go straight from port 1 to port 3, and the desktop never sees them.

| MAC address (shortened) | Learned on port |
|---|---|
| `aa:…:01` (laptop) | port 1 |
| `aa:…:02` (desktop) | port 2 |
| `aa:…:03` (printer) | port 3 |
| `aa:…:r1` (router) | port 4 |

Sometimes a host genuinely wants to reach *everyone* at once — for example, when it has just joined
the network and is shouting "who is the gateway here?". It sends a **broadcast**, addressed to the
special all-ones MAC address `ff:ff:ff:ff:ff:ff`. A switch always forwards a broadcast out of every
port except the one it arrived on.

Everything joined by switches like this forms one **local area network (LAN)**: the network in one
home, one office floor or one classroom. Hosts on the same LAN can reach each other directly, and
they share one **broadcast domain**: a broadcast sent by any host is heard by all of them. Your
home Wi-Fi is a LAN too: the Wi-Fi box contains a small switch, and the radio is just a link
without a cable.

A switch only works *inside* a LAN. It knows nothing about the world outside, and if you kept
chaining switches across an entire city, every broadcast from every device would flood every link.
That's where routers come in.

## Routers: joining networks together

A **router** joins different networks and decides which way each message should go next. It's like
a sorting office at the edge of town. It doesn't deliver to desks; it reads the destination address
on each message and sends it on towards the right town. Routers also stop broadcasts: a broadcast
on your home LAN never crosses your home router onto the Internet.

In the switch diagram above, the router is plugged into port 4 like any other host. Its other
interface connects to a different network. When a host wants to reach something outside its own
LAN, it hands the message to the router, called its **default gateway**: the way out.

```mermaid
flowchart TD
  L[laptop] --- R1[home router]
  R1 --- I((the Internet))
  I --- R2[office router]
  R2 --- S[server]
```

A router makes its decision using a **routing table**: a list of destination networks and the
**next hop** (the next router or outgoing interface) that leads towards each one. Crucially, no
router knows the entire path across the world. Each router only chooses the *next* hop, like a
road sign at a junction that says "North -> M1" without listing every turn to your destination.
Passing a message one router at a time like this is called **hop-by-hop forwarding**.

| Destination network | Next hop | Outgoing interface |
|---|---|---|
| `192.168.1.0/24` (home LAN) | directly connected | inside (LAN) |
| everything else (`0.0.0.0/0`) | provider's router | outside (WAN) |

Links between routers can stretch across a city or an ocean. A network that spans a large area
like that is a **wide area network (WAN)**. A company with offices in three cities joins their LANs
with a WAN.

**The Internet** is what you get when you keep going: tens of thousands of separate networks —
each run by a company, university, cloud provider or government, and called an **Autonomous System
(AS)** — all joined by routers that exchange reachability information and agree to pass each
other's traffic. No one owns it. Your home connects to it through your **Internet service provider
(ISP)**, whose routers connect to other providers' routers, and so on around the world.

| Name | Size | Joined by | Example |
|---|---|---|---|
| LAN | one building or room | switches | your home Wi-Fi |
| WAN | cities, countries | routers and long links | a bank's branch network |
| the Internet | the whole world | routers of many autonomous systems | everything you browse |

## Clients and servers

Most conversations on a network have two roles. A **client** is the host that asks for something.
A **server** is the host that waits to be asked and answers. When you open a web page, your browser
is the client and the computer holding the page is the server. It's like a café: the customer
asks, the waiter serves, and the waiter never walks up and starts the order.

```mermaid
sequenceDiagram
  participant C as client (your laptop)
  participant S as server (the website)
  C->>S: "Please send me the home page"
  S->>C: here's the page
  C->>S: "Now the pictures, please"
  S->>C: here they are
```

"Server" describes a job, not a kind of machine. A big computer in a data centre is usually a
server, handling thousands of clients at once by keeping each conversation separate. But your
laptop becomes a server if it shares a folder with your television, and one computer can act as a
client and a server at the same time — for instance, a web server that acts as a client when it
fetches data from a separate database server.

Not every conversation is strictly client-to-server. In a **peer-to-peer** exchange, such as a
direct video call or local file sync between two laptops, both hosts send and receive on equal
terms. Even then, one side still has to initiate the contact.

## What "talking" means for two computers

People who talk need three things: a way to reach each other, an address so the words go to the
right person, and a shared language. Computers need the same three:

1. **A path.** A chain of links, switches and routers from one host to the other.
2. **Addresses.** Every message carries the address it's going to and the address it came from,
   like the front and back of an envelope. You'll meet two kinds in the labs: a hardware address
   for the next hop on the local link, and an Internet address for the final destination.
3. **Agreed rules.** A **protocol** is a set of rules both sides follow: what a message looks like,
   who speaks first, what to do if a message is lost. Every networking name you'll learn, like
   Ethernet, Wi-Fi or the Internet Protocol (IP), is the name of a protocol.

Those rules are published as open standards so equipment from different companies works together.
The **Internet Engineering Task Force (IETF)** publishes Internet standards in documents called
**Request for Comments (RFC)** — for example, RFC 791 defines Internet Protocol version 4 (IPv4). The **Institute of Electrical
and Electronics Engineers (IEEE)** publishes link standards such as 802.3 (Ethernet) and 802.11
(Wi-Fi). Because everyone follows the same specifications, a phone made by one company talks
smoothly to a router made by another.

The two kinds of address do different jobs, a bit like a person's name and their postal address:

- The **MAC address** (hardware address) is built into each network interface at the factory. Like
  a name, it says *who* something is, not *where* it is. Because MAC addresses have no geographic
  structure, a router on the far side of the world cannot tell where `aa:c1:ab:d7:f6:9b` lives. MAC
  addresses are only used to hand a message to the next device on the same link or LAN.
- The **IP address**, such as `192.168.1.10`, is given to a host by its network. Like a postal
  address with a postcode and street name, it is hierarchical: the front part names the network and
  the end part names the host. Routers read the network part to steer packets across the world. If
  you take your laptop to a café, it gets a new IP address there, but keeps its MAC address.

### Packets and packet switching

Old telephone networks used **circuit switching**: when you made a call, the network reserved a
dedicated path from end to end for the whole call, even during silences. That wastes capacity for
computer traffic, which arrives in short bursts with long quiet gaps in between.

Computer networks use **packet switching** instead. A host cuts a file into small pieces called
**packets** — typically up to 1,500 bytes each on Ethernet — stamps each one with its own source
and destination addresses, and sends them one at a time. A film you stream arrives as millions of
packets.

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

Packet switching has three big advantages. First, packets from many conversations can interleave on
the same link, so a big download doesn't block everyone else. Second, if a link fails mid-transfer,
routers can send the remaining packets along a different path without restarting the connection.
Third, if a single packet is corrupted or dropped when a router's queue overflows, only that small
piece has to be sent again. (Because packets can take different paths or be dropped, higher layers
number them so the receiver can put them back in order and ask for missing ones.)

## A tour of a home network

Your own home network has every piece from this lesson, mostly hidden inside one box. Here it is
with each part named:

```mermaid
flowchart TD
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
  it an IP address, tells it where the default gateway is, and gives it the address of a directory
  server, so you never have to type any of that by hand. `basics-dhcp` shows how that works.
- **Network Address Translation (NAT):** your ISP normally gives your home just one public IP
  address on the router's outside interface. Your router shares that single public address among
  every device inside by rewriting the source address on outgoing packets and tracking which
  reply belongs to which device.

Now follow one tap on your phone. You open a news app, which wants headlines from `news.example`.
First, the phone cannot address packets to a name — routers only understand IP addresses — so it
sends a quick question to the **Domain Name System (DNS)**, the Internet's directory, to look up
the IP address for `news.example`.

With the IP address in hand, the phone, acting as a client, builds packets asking the news server
for today's headlines. Because the news server's IP address is not on your home LAN, the phone
addresses the outer link frame to the home router's MAC address and sends it over Wi-Fi. The switch
inside the box passes it to the router.

The router translates the phone's private IP address to the home's public IP address and sends the
packets up the line to your ISP. From there, routers belonging to several different autonomous
systems pass them hop by hop until they reach the network where the news server lives, and a switch
there hands them to the server. The server answers, and the answer makes the same trip in reverse.

All of that usually takes less than a tenth of a second. Each lab in this course slows one part of
that journey down so you can watch it happen.

## When things go wrong

Even at this high level, knowing the four parts lets you narrow down a problem fast:

| Symptom | What it points to |
|---|---|
| Laptop can't reach anything, not even the home router's settings page | **Link or interface:** unplugged cable, Wi-Fi disconnected, or a dead switch port |
| Laptop can print to the local printer, but can't load any website | **Router, gateway or ISP:** the LAN works, so the fault is at the default gateway or beyond |
| Websites won't load by name, but reaching a known IP address works | **DNS:** the path and routers work, only name-to-address lookup is broken |

The next lesson, `start-layers`, turns that intuition into a systematic model.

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

   If a packet is lost, only that small piece is sent again; packets from many conversations can
   share the same links without reserving idle capacity; and if a link fails, routers can steer
   later packets around it.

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

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): Internet Protocol (IPv4) architecture, addressing and packet forwarding.
- [RFC 1122](https://www.rfc-editor.org/rfc/rfc1122): Requirements for Internet Hosts — Communication Layers.
- [IEEE 802.3](https://standards.ieee.org/ieee/802.3/10422/): Ethernet wired local area network standard.
- [IEEE 802.11](https://standards.ieee.org/ieee/802.11/7028/): Wireless LAN (Wi-Fi) standard.
