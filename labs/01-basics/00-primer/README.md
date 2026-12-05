# Network basics

The start-here lessons gave you the parts of a network, the layers, binary and subnets. This
module puts them to work: you'll watch real packets leave a host, cross a switch and a router, and
come back. This lesson comes first. It walks through the jobs a host does to send one packet, and
names each idea the labs then show you live. There's nothing to run.

Here is the whole module in one picture. A laptop has just joined a network and wants to load
`www.pyite.lab`. Each box is a job, and each job is a lab.

```mermaid
flowchart TD
  A["get an address,<br/>mask and gateway"] --> B["turn the name<br/>into an address"]
  B --> C{"near or far?"}
  C -- near --> D["find the host's<br/>MAC address"]
  C -- far --> E["find the gateway's<br/>MAC address"]
  D --> F["send the packet"]
  E --> F
```

## Near or far?

Every time a host sends a packet, it first asks one question: is the destination on my own
subnet, or somewhere else? The answer decides everything that follows.

The host compares the network part of its own Internet Protocol (IP) address with the same bits
of the destination. Its
prefix length, or mask, says how many bits that is. If they match, the destination is **near**: on
the same local area network (LAN), reachable directly. If not, it's **far**, and the packet goes to
the **default gateway**, the router that leads off the LAN.

| The host is `192.168.10.11/24` | First 24 bits | Verdict |
|---|---|---|
| to `192.168.10.12` | `192.168.10` matches | near: send it straight there |
| to `192.168.20.10` | `192.168.20` differs | far: hand it to the gateway, `192.168.10.1` |
| to `8.8.8.8` | `8.8.8` differs | far: the gateway again |

Think of an office building. A letter for a colleague on your floor you walk over yourself; a
letter for anywhere else goes in the post room tray. A wrong mask is like a wrong idea of where
your floor ends: you try to walk to a desk that's in another city, or you post a letter to the
person next to you. Both fail in ways you'll see in `basics-ipv4-addressing`.

## Private and public addresses

Some address blocks are set aside for private use by Request for Comments (RFC) 1918, the document
that defines them: `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`. Anyone may use them inside
their own network, so your home and the office next door can both have a `192.168.1.10`. Routers on
the Internet don't carry them.

Every other address is **public**: handed out by registries, unique in the world, and reachable
from anywhere. Your home router has one public address on its outside and shares it among every
device inside. How it shares it is Network Address Translation (NAT), in the IP services module.

## Finding the MAC address: ARP

Knowing "near" or "far" gives the host an IP address to deliver to next: the destination itself,
or the gateway. But an Ethernet frame is addressed to a Media Access Control (MAC) address, not an
IP address. The host needs to find the MAC that goes with that IP.

It asks the whole LAN. The Address Resolution Protocol (ARP) sends a **broadcast**, a frame to the
special address `ff:ff:ff:ff:ff:ff` that every host on the LAN reads: "who has `192.168.10.1`? Tell
`192.168.10.11`." Only the owner answers, with a **unicast** reply sent to the asker alone.

```mermaid
sequenceDiagram
  participant P as pc1 (192.168.10.11)
  participant L as everyone on the LAN
  participant R as r1 (192.168.10.1)
  P->>L: broadcast: who has 192.168.10.1?
  R->>P: unicast: 192.168.10.1 is at aa:c1:ab:00:01:01
  P->>R: the packet, in a frame to aa:c1:ab:00:01:01
```

The host keeps the answer in its **ARP cache** for a few minutes, so it doesn't ask before every
packet. It's like shouting a question across an open-plan office once, then writing the answer on a
sticky note. Notice that a host never ARPs for a far destination: it ARPs for the gateway, and the
gateway does the rest.

## Ports, and two ways to send

IP gets a packet to the right computer. The next layer gets it to the right program, using
**ports**: numbers from 0 to 65535 in the transport header. A server listens on a well-known port;
a client picks a free high one for each conversation.

There are two transport protocols you'll meet everywhere. The Transmission Control Protocol (TCP)
sets up a connection first and makes sure every byte arrives, in order. The User Datagram Protocol
(UDP) just sends each message on its own, with no setup and no resending. UDP suits short questions
and answers, where asking again is cheaper than keeping a connection.

| Service | Transport | Port |
|---|---|---|
| web pages, encrypted | TCP | 443 |
| Secure Shell (SSH), remote login | TCP | 22 |
| name lookups | UDP, TCP for big answers | 53 |
| getting an address | UDP | 67 (server), 68 (client) |

TCP gets its own module later. For now, a phone call and a postcard: TCP calls first and checks the
other side heard every word; UDP posts a card and hopes.

## How big can a packet be? The MTU

Every link has a largest packet it can carry in one frame, its **Maximum Transmission Unit (MTU)**.
On Ethernet it's 1,500 bytes, and that counts the IP header and everything inside it. Headers take
their share first, so the room left for data is smaller.

```mermaid
block-beta
  columns 4
  IP["IP header<br/>20 bytes"] TCP["TCP header<br/>20 bytes"] D["data: up to 1,460 bytes"]:2
```

A packet too big for the next link has to be cut into pieces or dropped. Like a lorry and a low
bridge, it's often the bridge in the middle of the journey that's lowest, not the one at either end.
You'll measure this in `basics-packets`, and the routing module comes back to it.

## The network's messages: ICMP, ping and the TTL

When something goes wrong on the way, a router needs a way to say so. The Internet Control Message
Protocol (ICMP) carries those notes back to the sender: "destination unreachable", "no route",
"packet too big". It also carries the two messages behind `ping`: an **echo request** and its
**echo reply**. If the reply comes back, the path works in both directions.

Every IP packet also carries a **Time to Live (TTL)**, a counter set by the sender, often to 64.
Each router takes one off. A router that brings it to zero drops the packet and sends back an ICMP
**time exceeded**. That stops a packet caught in a loop from circling forever.

Traceroute turns that into a map. It sends packets with a TTL of 1, then 2, then 3, and each router
along the way gives itself away with a time exceeded:

```mermaid
sequenceDiagram
  participant P as pc1
  participant R1 as r1
  participant R2 as r2
  participant S as server
  P->>R1: TTL 1
  R1->>P: time exceeded (from r1)
  P->>R2: TTL 2
  R2->>P: time exceeded (from r2)
  P->>S: TTL 3
  S->>P: reply (from the server)
```

## Getting an address

A host needs four settings before it can do any of the above: an address, a mask, a gateway and a
name server. Typing them into every laptop and phone would be slow and error-prone. The Dynamic
Host Configuration Protocol (DHCP) hands them out automatically.

A new host has no address yet, so it can only shout. It broadcasts a **Discover**; a DHCP server
answers with an **Offer**; the host **Requests** that offer; the server **Acknowledges**. Engineers
remember it as DORA (Discover, Offer, Request, Acknowledge).

```mermaid
sequenceDiagram
  participant H as new laptop
  participant D as DHCP server
  H->>D: Discover (broadcast)
  D->>H: Offer 192.168.10.50
  H->>D: Request 192.168.10.50
  D->>H: Acknowledge, lease 1 day, gateway, DNS
```

The address is a **lease**: lent for a while, and renewed halfway through if the host is still
there. Broadcasts don't cross routers, so a network with one central DHCP server needs a **relay**
on each router: it hears the broadcast on the LAN and forwards it to the server, like a receptionist
who takes your request and phones head office.

## Names to addresses

People remember names; packets need addresses. The Domain Name System (DNS) is the Internet's
phone book: give it `www.pyite.lab`, and it gives you `192.168.20.10`.

Three kinds of program share the work. The **stub resolver** in your laptop asks one question and
waits. A **recursive resolver**, usually run by your network or provider, does the legwork: it asks
around until it finds the answer. An **authoritative server** is the one that actually holds the
records for a domain, and has the final say.

```mermaid
flowchart TD
  L["laptop's stub resolver"] -->|"www.pyite.lab?"| R["recursive resolver"]
  R -->|"who holds .lab?"| T["servers for .lab"]
  R -->|"www.pyite.lab?"| A["authoritative server<br/>for pyite.lab"]
  A -->|"192.168.20.10"| R
  R -->|"192.168.20.10"| L
```

A domain's answers are kept as **records**, one line each:

| Record | Answers | Example |
|---|---|---|
| A | a name's IPv4 address | `www.pyite.lab` → `192.168.20.10` |
| AAAA (IPv6 address) | a name's IPv6 address | `www.pyite.lab` → `2001:db8::10` |
| CNAME (Canonical Name) | "this name is another name" | `intranet` → `www` |
| MX (Mail Exchanger) | where a domain's mail goes | `pyite.lab` → `mail.pyite.lab` |
| PTR (Pointer) | an address back into a name | `192.168.20.10` → `www.pyite.lab` |

Every answer comes with its own TTL, here in seconds: how long a resolver may keep it in its cache
before asking again. Caching is why the second lookup of a name is so much faster than the first,
and why a changed record can take a while to be seen everywhere.

## When it breaks

Put the jobs in order and you have a checklist for "it doesn't work". No address? Look at DHCP.
Address but nothing beyond the LAN? The mask or the gateway. Addresses work but names don't? DNS.
The module ends with `basics-troubleshooting`, four tickets with one hidden fault each, and you'll
solve them by walking down this list.

## Check your understanding

1. A host is `10.1.1.20/24`. Is `10.1.2.5` near or far, and whose MAC address does the host ARP
   for?

   <details class="deeper"><summary>Answer</summary>

   Far: the first 24 bits are `10.1.1` against `10.1.2`. So the host sends it to its gateway, and
   ARPs for the gateway's MAC address, never for `10.1.2.5`'s.

   </details>

2. Why does a DHCP Discover have to be a broadcast?

   <details class="deeper"><summary>Answer</summary>

   The host has no address yet and doesn't know where any DHCP server is. A broadcast reaches
   everyone on the LAN, including the server or a relay that forwards it.

   </details>

3. Traceroute shows three lines and then the destination. How many routers are on the path?

   <details class="deeper"><summary>Answer</summary>

   Three: each line is a router that dropped a packet when its TTL reached zero and sent back a
   time exceeded. The destination answers last.

   </details>

4. You change a web server's address in DNS, and half your users still reach the old one for an
   hour. Why?

   <details class="deeper"><summary>Answer</summary>

   Their resolvers cached the old answer, and keep it until its TTL runs out. Lowering the TTL a
   day before a move shortens that wait.

   </details>

## Where you'll see this

- `basics-reading-headers-encapsulation`: Ethernet, IPv4, TCP and UDP headers field by field, hop-by-hop forwarding, ports and Path MTU Discovery.
- `basics-packets`: layers in a real capture, ports, what a router changes, and the MTU.
- `basics-reading-addressing-arp`: Classless Inter-Domain Routing (CIDR) subnetting by hand, host routing, MAC anatomy, ARP message format and the neighbour state machine.
- `basics-ipv4-addressing`: prefixes, near or far, the gateway, private addresses and a wrong mask.
- `basics-ethernet-arp`: MAC addresses, broadcast and unicast, the ARP cache and a duplicate address.
- `basics-ping-traceroute`: ICMP echo, the TTL and traceroute line by line.
- `basics-reading-dhcp-dns`: DHCP DORA, leases and relays, plus DNS hierarchy, records, reverse lookups and caching.
- `basics-dhcp`: DORA, leases and a relay across a router.
- `basics-dns`: resolvers, records, caching and reverse lookups.
- `basics-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
