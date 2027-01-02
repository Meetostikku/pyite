# Source address validation and DDoS mitigation

## Introduction

**What goes wrong.** Normal Internet Protocol (IP) forwarding looks only at a packet's **destination** address. A
router never asks whether the **source** address really belongs to the link the packet arrived on.
That gap opens the door to two of the Internet's nastiest problems:

- **source address spoofing**: forging someone else's return address;
- **Distributed Denial of Service (DDoS)** floods, which fill a victim's link before the packets
  ever reach its firewall.

This lesson explains how edge networks check source addresses, and how they ask upstream providers
to drop floods before they cross a congested link.

**Where it came from.** `inet-primer` told why the Border Gateway Protocol (BGP) believes the routes it
hears. The gap in this lesson is older, in IP itself.

Why would anyone design it that way? IP's 1981 specification says nothing about whether the source
is true. The only check in the header is a checksum, and it catches damage, not lies: every router
that changes a field recomputes it
([Request for Comments (RFC) 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1)).

By 1995 the rules for routers did describe a source check. A router should be able to drop a packet
that arrives on an interface it wouldn't use to reach the packet's source. The same rule says the
check must be off by default, because it can discard valid packets where the two directions take
different paths ([RFC 1812 §5.3.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.8)). That
tension between catching forgeries and breaking honest traffic runs through the rest of this lesson.

**What IP's designers put first.** For a sense of the priorities behind an unchecked source address,
David Clark, who took over architectural responsibility for TCP/IP in 1981, later ranked the
project's design goals. Keeping communication going when networks failed came first, and
accountability came last, because the network was built for military use
([Clark, 1988](https://www.cs.princeton.edu/courses/archive/spr13/cos461/papers/clark88.pdf)). He
meant accounting for the resources used, not forged addresses, but both ask the network to keep
track of who sent what.

**Where this lesson fits.** This is the deep-dive reading for the last part of the Internet edge
module, after `inet-ixp-route-servers`. The labs that build each defense follow it:
`inet-anti-spoofing` for Best Current Practice (BCP) 38 and the modes of unicast reverse path
forwarding, and
`inet-ddos-rtbh` for blackholing and FlowSpec.

## Before you start

This lesson assumes that you know:

- how a router forwards a packet: a routing table, a next hop, and the rule that the most specific
  matching route wins;
- how the User Datagram Protocol (UDP) differs from the Transmission Control Protocol (TCP), and that
  TCP opens a connection with a three-way handshake;
- how networks exchange routes with the Border Gateway Protocol (BGP): Autonomous System (AS) numbers,
  sessions between and within networks, the AS path, and communities, which are tags carried with a
  route.

## Source spoofing, reflection and amplification

Think of an IP packet's source address as the return address written on a paper envelope. The
postal service delivers the letter using the destination address and never checks whether the
sender really lives at the return address. Any host allowed to write its own packet headers (raw
socket privileges) can stamp a victim's IP address into the source field.

A spoofed packet cannot complete a TCP three-way handshake, because the server's reply goes to the victim instead of the attacker. Attackers turn that
behavior into a weapon called a **reflection attack**:

1. The attacker sends thousands of small requests that need no handshake. Typically these are UDP
   queries to open **Domain Name System (DNS)** resolvers or **Network Time
   Protocol (NTP)** servers. Each carries the **victim's IP** as its source address.
2. Every innocent server answers the request by sending its reply straight to the victim.
3. A small DNS query can trigger a reply 28 to 54 times its size. (That figure is published by the
   United States Cybersecurity and Infrastructure Security Agency (CISA); see the table below.) So
   reflection becomes **amplification**: a modest attacker link turns into a massive flood aimed at
   the victim. The attacker's real IP address never appears in the victim's logs.

<details class="deeper"><summary>Going deeper: which protocols amplify, and by how much</summary>

An amplifier needs three things: it answers over UDP (no handshake to prove the source), its reply
is much bigger than the request, and many copies of it are reachable on the Internet. The
bandwidth amplification factors published by CISA give a sense of scale:

| Protocol | UDP port | Typical amplification | Why the reply is big |
|---|---|---|---|
| DNS | 53 | 28 to 54 times | `ANY` queries, which return everything known about a zone |
| NTP | 123 | about 557 times | the old `monlist` command returned the last 600 clients |
| Simple Service Discovery Protocol (SSDP) | 1900 | about 31 times | home routers and printers answering discovery |
| Connectionless Lightweight Directory Access Protocol (CLDAP) | 389 | 56 to 70 times | directory servers answering anonymous searches |
| Memcached | 11211 | 10,000 to 51,000 times | a cache server returning a stored blob |

In February 2018, attackers used exposed Memcached servers to send about 1.35 terabits per second at
GitHub. GitHub was fully down for about five minutes, from 17:21 to 17:26 Coordinated Universal Time
(UTC), and on and off for four more. At 17:26 it moved its traffic to its DDoS mitigation provider,
Akamai, which absorbed the flood.

Every one of these attacks depends on spoofed queries. So every network that applies Best Current
Practice (BCP) 38 takes away some of the attackers' ability to start them.

</details>

```mermaid
sequenceDiagram
  participant A as Attacker (198.51.100.10)
  participant R as Public Reflector (192.0.2.10)
  participant V as Victim (203.0.113.10)
  A->>R: Small UDP query (spoofed src = 203.0.113.10)
  R->>V: Large UDP reply (dst = 203.0.113.10)
  Note over V: Flooded by replies it never asked for
```

```show
title: Reflection and amplification
text: Step through one spoofed query and the reply it triggers, then many at once.
simplifies: One reflector stands for thousands of open resolvers; the byte counts are an illustration (50 times, inside the 28 to 54 times that CISA publishes for DNS), not measured here.
stage:
  nodes:
    att: {at: [40, 40], kind: host, label: "attacker 198.51.100.10"}
    net: {at: [250, 150], label: Internet}
    refl: {at: [460, 40], kind: host, label: "resolver 192.0.2.10"}
    vic: {at: [460, 260], kind: host, label: "victim 203.0.113.10"}
  links: [att-net, net-refl, net-vic]
simulate:
  - caption: The attacker writes the victim's address in the source field of a 60-byte DNS query. No router checks it.
    send: [{path: [att, net, refl], label: "query, forged source", color: "#c92a2a", pdu: {proto: UDP DNS query, Source: 203.0.113.10 (forged), Destination: "192.0.2.10:53", Size: 60 bytes}, tag: [Source, Size]}]
  - caption: The resolver answers the source address. A 3,000-byte reply lands on the victim, which never asked.
    send: [{path: [refl, net, vic], label: "large reply", color: "#c2255c", pdu: {proto: UDP DNS reply, Source: "192.0.2.10:53", Destination: 203.0.113.10, Size: "3,000 bytes"}, tag: [Size]}]
  - caption: Repeated across thousands of resolvers, a 50 times amplification turns a modest attacker link into a flood. The victim's logs show only the resolvers.
    send:
      - {path: [att, net, refl], label: "queries ×1000", color: "#c92a2a"}
      - {path: [refl, net, vic], label: "replies ×1000", color: "#c2255c", at: 0.5}
    ports: {vic:net: {text: "link full", tone: bad}}
```

```quiz
question: "In a reflection attack, whose address appears as the source of the packets that flood the victim?"
choices:
  - text: "The reflectors', such as the DNS resolvers, because they're answering queries"
    correct: true
    why: "The attacker's real address never reaches the victim; it only appears on the queries the reflectors received."
  - text: "The attacker's real address"
    why: "The attacker put the victim's address on its queries, so its own address is never in the replies."
  - text: "The victim's own address"
    why: "That's the forged source on the queries; the replies are addressed to the victim."
```

## Stopping spoofing at the source: BCP 38

Once a spoofed packet enters the core of the Internet, telling a forged source from a real one is
nearly impossible. The only router that knows for certain which source addresses a customer owns
is the **edge router directly connected to that customer**.

**Best Current Practice (BCP) 38** (RFC 2827 §3) defines **network ingress
filtering**. On every customer-facing interface, accept only packets whose source IP falls inside
the prefixes assigned to that customer, and drop everything else.

The attack its authors had in mind was the TCP SYN flood: a stream of connection requests
(synchronize, or SYN, segments), each with a different forged source. The target sets aside resources for every request and
waits for answers that never come
([RFC 2827 §2](https://www.rfc-editor.org/rfc/rfc2827.html#section-2)). Filtering on the victim's side is a poor answer, because the sources are random or belong to
innocent networks. Block an innocent one, the authors warn, and you cut off its real users too.

<details class="deeper"><summary>Going deeper: who wrote BCP 38</summary>

**Who wrote BCP 38.** Paul Ferguson of Cisco and Daniel Senie first published the idea as RFC 2267 in
January 1998. It became BCP 38 in May 2000. The document's references include a September 1996
security advisory on SYN flooding and a Wall Street Journal story from 12 September 1996 on an attack
on the Panix web site.

</details>

Be clear about what the filter buys. It does "absolutely nothing" against floods from valid
addresses ([RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1)), and a customer can
still borrow a neighbor's address from the same prefix. What it adds, besides stopping the rest, is
**traceability**: a flood's source address now points at the network it really came from.

The cost
lands on the network that filters, while most of the benefit goes to everyone else. There is one
direct return. If you also drop packets from outside that claim *your* addresses, nobody can use
them to slip past the rules guarding your own routers
([RFC 3704 §3.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-3.2)).

Take a **single-homed** customer link, where the customer has only one provider, such as a broadband Local Area Network (LAN) assigned
`198.51.100.0/24`. There, ingress filtering is a two-line **Access Control List (ACL)**:

1. Permit source `198.51.100.0/24`.
2. Drop all other sources.

On a customer link that runs BGP, there is one more detail. The filter
must also permit the **point-to-point link subnet** (for example `10.0.1.0/31`). The customer router
uses that address for its BGP session and for Internet Control Message Protocol (ICMP) replies
toward your router.

```show
title: BCP 38 on a customer link
text: Step through the provider's ingress filter on a single-homed customer that owns 198.51.100.0/24.
simplifies: One customer router and one provider edge; the filter is the two-line ACL plus the link subnet.
stage:
  nodes:
    host: {at: [40, 150], kind: host, label: "customer host"}
    cr: {at: [200, 150], label: "customer router"}
    pe: {at: [360, 150], label: "provider edge"}
    net: {at: [500, 150], label: Internet}
  links: [host-cr, cr-pe, pe-net]
simulate:
  - caption: A packet sourced from the customer's own 198.51.100.0/24 matches the permit and goes on.
    send: [{path: [host, cr, pe, net], label: "src 198.51.100.20", color: "#2b8a3e", pdu: {proto: IPv4, Source: 198.51.100.20, Destination: 192.0.2.10}, tag: [Source]}]
    ports: {pe:cr: {text: "BCP 38 ACL", tone: ok}}
  - caption: A packet with a forged source 203.0.113.10 isn't in the customer's prefix. Dropped on ingress, before it can reach the Internet.
    send: [{path: [host, cr, pe, net], label: "src 203.0.113.10", color: "#c92a2a", drop: "source not customer's", pdu: {proto: IPv4, Source: 203.0.113.10 (forged), Destination: 192.0.2.10}, tag: [Source]}]
  - caption: The customer router's BGP keepalives come from the link address 10.0.1.1. The ACL must permit 10.0.1.0/31 too, or the session dies when the hold timer runs out.
    send: [{from: cr, to: pe, label: "BGP KEEPALIVE", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source: 10.0.1.1, Destination port: 179}, tag: [Source]}]
```

```quiz
question: "Why is the customer-facing edge router the best place for BCP 38 filtering?"
choices:
  - text: "It's the only router that knows for certain which source addresses that customer owns"
    correct: true
    why: "Deeper in the Internet, traffic from many customers mixes, and a forged source looks like any other."
  - text: "Core routers can't run ACLs"
    why: "They can; they just don't know which sources are legitimate on each link."
  - text: "The victim's router can filter spoofed packets just as well"
    why: "The victim receives replies from real reflectors, which aren't spoofed at all."
```

## Automating ingress filtering: the four uRPF modes

Keeping static ACLs by hand for thousands of BGP customers, whose prefixes change over time, is
error-prone. **Unicast Reverse Path Forwarding (uRPF)** (RFC 3704, RFC 8704) automates the check.
The router looks up the packet's **source** address in its own Forwarding Information Base (FIB),
the table it forwards with, and asks: *"if I were sending a packet back to this source, would I send
it out of the interface it just arrived on?"*

The authors of BCP 38 considered recommending this same check, and decided against it. With so many
asymmetric routes in the Internet, they wrote, it "would clearly be problematic"
([RFC 2827 §4](https://www.rfc-editor.org/rfc/rfc2827.html#section-4)). RFC 3704 returned to the
question in 2004. The appeal was maintenance. An access list is usually
kept by hand, and one that's out of date drops honest traffic, while strict uRPF is in effect an
access list that updates itself from the routing table
([RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)).

<details class="deeper"><summary>Going deeper: who wrote the uRPF documents</summary>

**Who wrote the uRPF documents.** Fred Baker and Pekka Savola wrote RFC 3704 in 2004. EFP-uRPF came in
February 2020 from Kotikalapudi Sriram and Doug Montgomery of the United States National Institute of
Standards and Technology (NIST) and Jeffrey Haas of Juniper
([RFC 8704](https://www.rfc-editor.org/rfc/rfc8704.html))

</details>

The four modes are four answers to the asymmetry problem. It appears mostly with a **multihomed**
customer, one that buys service from two or more providers. Two more terms help with the table. A
customer's **cone** is its own AS plus every AS reached through its customers
([RFC 8704 §1.1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1.1)). A **bogon** is an address
that should never appear on the public Internet, such as a private one.

Read the table as one trade-off: the more
a mode insists on *direction* (this source belongs on this link), the more forgeries it catches and
the more genuine packets it can drop.

| Mode | RFC | Rule to accept packet | Strength | Catch |
|---|---|---|---|---|
| **Strict uRPF** | RFC 3704 §2.2 | Best route to source points out the arrival interface | Exact BCP 38 automatically | Breaks multihomed customers with asymmetric routing |
| **Feasible-path uRPF** | RFC 3704 §2.3 | Any feasible (alternate) BGP route to source points out the arrival interface | Works for symmetric announcements on multihomed links | Fails if customer announces prefix only to its other provider |
| **Enhanced Feasible-Path (EFP-uRPF)** | RFC 8704 §3.1 | Source matches any prefix whose origin AS is in the customer's cone, whatever interface the route arrived on | Handles partial announcements and multihoming | Needs router support, so check your platform's documentation |
| **Loose uRPF** | RFC 3704 §2.4 | *Any* route to source exists in the FIB (any interface) | Never breaks asymmetric routing | Only drops unrouted/bogon sources; useless if router has a default route |

```mermaid
flowchart TD
  A["Packet arrives on interface I with source S"] --> B{"Route to S in FIB?"}
  B -->|"No (or blackhole)"| C["All modes: DROP"]
  B -->|"Yes, best route via I"| D["All modes: ACCEPT"]
  B -->|"Yes, best route via another interface"| E{"Which uRPF mode?"}
  E -->|"Strict"| F["DROP (breaks asymmetry)"]
  E -->|"Feasible-path"| G{"Alternate route via I?"}
  G -->|yes| H["ACCEPT"]
  G -->|no| I["DROP"]
  E -->|"Loose"| J["ACCEPT (misses spoofs of valid IPs)"]
```

```show
title: Four uRPF modes, one packet
text: Step through a packet from 203.0.113.10 arriving on the customer port, while the router's best route back to 203.0.113.0/24 points out of the other provider.
simplifies: The provider edge has two interfaces toward the multihomed customer's world; FIB contents shown as a table.
stage:
  nodes:
    cust: {at: [40, 150], label: "customer AS 65010"}
    pe: {at: [250, 150], label: "provider 2 edge"}
    p1: {at: [460, 40], label: "provider 1"}
    srv: {at: [460, 260], kind: host, label: server}
  links: [cust-pe, pe-p1, pe-srv]
tables:
  "pe: routes to 203.0.113.0/24":
    columns: [via, kind]
    rows: [[provider 1, best], [customer port, feasible alternate]]
simulate:
  - caption: "Strict: the best route to the source leaves via provider 1, not the arrival port. Dropped, though the packet is genuine."
    send: [{path: [cust, pe, srv], label: "src 203.0.113.10", color: "#c92a2a", drop: "strict: best route elsewhere", pdu: {proto: IPv4, Source: 203.0.113.10, Ingress: customer port}, tag: [Source]}]
    ports: {pe:cust: {text: strict, tone: bad}}
  - caption: "Feasible-path: an alternate route to the source does use the customer port. Accepted."
    send: [{path: [cust, pe, srv], label: "src 203.0.113.10", color: "#2b8a3e", pdu: {proto: IPv4, Source: 203.0.113.10, Ingress: customer port}, tag: [Source]}]
    ports: {pe:cust: {text: feasible-path, tone: ok}}
  - caption: "Loose: any route to the source exists. Accepted, but so would be a forged 192.0.2.99, which is routed too."
    send: [{path: [cust, pe, srv], label: "src 192.0.2.99", color: "#e8590c", pdu: {proto: IPv4, Source: 192.0.2.99 (forged), Ingress: customer port}, tag: [Source]}]
    ports: {pe:cust: {text: "loose: weak", tone: warn}}
  - caption: "Every mode drops a source with no route at all, such as an unrouted bogon."
    send: [{path: [cust, pe, srv], label: "src 10.9.9.9", color: "#c92a2a", drop: "no route to source", pdu: {proto: IPv4, Source: 10.9.9.9, Ingress: customer port}, tag: [Source]}]
```

```show
title: Three Linux modes in a real run
text: "The same idea on a Linux router, up in a run of inet-anti-spoofing: rp_filter 0, 1 and 2 on the port facing the customer. Linux has no feasible-path mode."
simplifies: "Three packets of each kind per mode, one mode at a time; 'reached' is what tcpdump on reflector saw, 'dropped' is up's TcpExtIPReversePathFilter counter."
scene:
  type: table
  from: "inet-anti-spoofing, sysctl and nstat on up, tcpdump on reflector and attacker"
tables:
  "up eth2: what got through":
    columns: [rp_filter, src 203.0.113.10, src 198.51.100.10, src 10.9.9.9]
    rows:
      - ["0 (off)", "", "", ""]
      - ["1 (strict)", "", "", ""]
      - ["2 (loose)", "", "", ""]
simulate:
  - caption: "rp_filter 0, no check: all three sources reach reflector. Its replies to the forged 198.51.100.10 land on attacker, the victim of a reflection."
    tables: {"up eth2: what got through": {set: [["0 (off)", reached, "reached, replies hit attacker", reached]]}}
    mark: {"up eth2: what got through": {"0 (off)": bad}}
  - caption: "rp_filter 1, strict: up's best route back to 203.0.113.10 leaves by another interface, so even the genuine ping is dropped. The counter reads 9: every packet."
    tables: {"up eth2: what got through": {set: [["1 (strict)", dropped, dropped, dropped]]}}
    mark: {"up eth2: what got through": {"1 (strict)": warn}}
  - caption: "rp_filter 2, loose: any route to the source is enough. The genuine ping passes, but so does the forged 198.51.100.10, which is routed too. Only 10.9.9.9, with no route at all, is dropped: counter 3."
    tables: {"up eth2: what got through": {set: [["2 (loose)", reached, "reached, replies hit attacker", dropped]]}}
    mark: {"up eth2: what got through": {"2 (loose)": warn}}
```

### Why strict uRPF breaks multihoming

Suppose a business customer (AS `65010`, prefix `203.0.113.0/24`) buys transit from Provider 1 and
Provider 2. The customer prepends its AS toward Provider 2, so inbound traffic arrives via Provider
1. But its outbound traffic to a server behind Provider 2 leaves directly via Provider 2.

On Provider 2's router, the **best** route back to `203.0.113.0/24` points via Provider 1 (a
shorter AS path), not out of the customer's direct interface. So when the customer sends genuine
packets over its direct link to Provider 2, **strict uRPF** sees the mismatch and drops every one.

That is why providers run strict uRPF only on **single-homed** customer links. On multihomed
customer links they use feasible-path uRPF, EFP-uRPF, or automated prefix-based ACLs.

Each step away from strict mode fixes one failure and leaves another:

- **Feasible-path** asks "did this neighbor offer me a route to that source?" instead of "is it my
  best route?". So the check is only as good as the announcements. RFC 3704 gives the rule of thumb:
  if an advertisement is filtered, the packets will be filtered as well
  ([§2.3](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.3)).
- **EFP-uRPF** came in 2020. Even with feasible-path, its authors wrote, providers were often afraid
  of dropping customers' genuine packets. The authors hoped fewer false alarms would lead more networks to turn uRPF on
  ([RFC 8704 §1](https://www.rfc-editor.org/rfc/rfc8704.html))
- **Loose** gives up direction completely, so RFC 3704 doesn't recommend it between a provider and
  its customer ([§4.1](https://www.rfc-editor.org/rfc/rfc3704.html#section-4.1)). It was built for a
  different job, which you'll meet under source-based blackholing.

<details class="deeper"><summary>Going deeper: how routers and Linux implement the check</summary>

The idea is one lookup, but each implementation adds its own details.

- **Hardware routers** run uRPF as a second lookup in the forwarding chip, on the source address,
  for every packet. Whether that costs forwarding rate or FIB memory depends on the chip and the
  vendor's design (check the platform's documentation).
- **Default routes.** A default route matches every source, so loose mode that counts it checks
  nothing (RFC 3704 §2.4). Some implementations leave the default route out of the check unless
  told otherwise, the "loose ignoring default routes" variant (RFC 3704 §2.5); check what yours does.
- **Null routes.** A route pointing at the null interface counts as no route, so the packet fails.
  That is what makes source-based Remotely Triggered Blackhole (RTBH) filtering work, later in this
  lesson (RFC 5635 §4).
- **Linux** has the `rp_filter` setting per interface: 0 off, 1 strict, 2 loose. The kernel uses the
  higher of the interface's value and the `all` value, so setting `all` to 1 makes every interface
  strict. Dropped packets are counted as `IPReversePathFilter` in the kernel's statistics.
- **EFP-uRPF** (RFC 8704) needs the router to know which prefixes each customer AS announced on any
  link, which is BGP information, not FIB information. Support varies by platform, so check your
  router's documentation; the same BGP data can also be turned into prefix-based filters.

</details>

```quiz
question: "A provider runs loose uRPF on an interface, and the router has a default route. What spoofed traffic does it stop?"
choices:
  - text: "Almost none: with a default route, every source has 'a route', so nearly everything passes"
    correct: true
    why: "Loose mode only asks whether any route exists. A default route answers yes for every address."
  - text: "All spoofed traffic"
    why: "Loose mode can't tell a forged routable source from a real one."
  - text: "Only traffic from multihomed customers"
    why: "Loose mode never looks at which interface the route uses."
```

```quiz
question: "Which uRPF mode is safe on a single-homed customer link and gives exact BCP 38 automatically?"
choices:
  - text: "Strict"
    correct: true
    why: "With one link, the best route to the customer's prefix always uses that interface, so strict mode never drops genuine traffic there."
  - text: "Loose"
    why: "Loose is safe but too weak; it accepts any routable forged source."
  - text: "None; only hand-written ACLs work"
    why: "uRPF exists to automate exactly this check from the FIB."
```

## Volumetric DDoS: why your own firewall cannot save you

A **volumetric DDoS attack** does not exploit a software bug; it simply sends more traffic than
your access link can carry. Say you buy a 1 Gbit/s circuit from your upstream, and a **botnet** (a
group of hijacked machines under an attacker's control) sends 20 Gbit/s toward your server `203.0.113.130`. Your upstream's router tries to push 20 Gbit/s into a
1 Gbit/s pipe, and drops 95% of all packets: attack and legitimate customers alike.

Installing a drop ACL on your own border router does nothing, because the link is already
saturated *before* packets reach you. To save your link and your other servers, the attack must be
dropped **upstream**, at your provider's border (or further out).

```show
title: The pipe is full before your firewall sees anything
text: Step through a 20 Gbit/s flood meeting a 1 Gbit/s access link.
simplifies: One upstream router and one border router; rates shown as chips.
stage:
  nodes:
    bot: {at: [40, 150], kind: host, label: botnet}
    up: {at: [210, 150], label: upstream}
    edge: {at: [440, 150], label: "your border"}
    srv: {at: [580, 60], kind: host, label: "203.0.113.130"}
    shop: {at: [580, 240], kind: host, label: "203.0.113.10"}
  links: [bot-up, {up-edge: "1 Gbit/s"}, edge-srv, edge-shop]
simulate:
  - caption: 20 Gbit/s arrives at the upstream for 203.0.113.130. Only 1 Gbit/s fits down your link, so about 95% of everything is dropped there, attack and real users alike.
    send:
      - {path: [bot, up, edge, srv], label: flood, color: "#c92a2a"}
      - {path: [up, edge, shop], label: "user traffic", color: "#2b8a3e", drop: "link full", at: 0.5}
    ports: {up:edge: {text: "20 into 1 Gbit/s", tone: bad}}
  - caption: A drop ACL on your border throws the flood away after it has already crossed the full link. Your users gain nothing.
    ports: {edge:up: {text: "ACL: too late", tone: warn}}
```

```quiz
question: "Why can't a drop ACL on your own border router stop a volumetric DDoS?"
choices:
  - text: "The access link is already full before packets reach your router, so legitimate traffic is lost upstream"
    correct: true
    why: "The congestion is on the provider's side of your link. Only dropping upstream frees it."
  - text: "ACLs can't match UDP"
    why: "They can; where the drop happens is the problem, not what it matches."
  - text: "The attack is spoofed, so ACLs can't see it"
    why: "Destination-based ACLs would match it fine; they'd just act too late."
```

## Destination-based RTBH (RFC 5635 and RFC 7999)

You cannot log in to your upstream provider's routers, but you already have a BGP session with
them. **Remotely Triggered Blackhole (RTBH)** filtering uses BGP to signal your upstream to drop
all traffic headed for one attacked host address (`/32` in IPv4, `/128` in IPv6).

Why send a *route* to drop packets, when dropping is what filters are for? Because routers are built
to forward. RFC 5635 explains that most of them could forward far faster than they could filter, and
could hold many more routes than filter entries. A route that points at nothing borrows that
capacity to throw packets away
([RFC 5635 §1](https://www.rfc-editor.org/rfc/rfc5635.html#section-1)). BGP also delivers the
instruction to every border router at once.

Letting customers pull the trigger came with a problem: every provider had its own signal. RFC 7999
registered one shared community in 2016, because the many variations had become complex and
error-prone for operators
([RFC 7999 §1](https://www.rfc-editor.org/rfc/rfc7999.html#section-1)).

<details class="deeper"><summary>Going deeper: how blackholing by BGP grew</summary>

**How blackholing by BGP grew.** The trick began inside single networks. Doughan Turk of Bell Canada
described it in 2004, using BGP communities to choose which of a network's own routers should drop the
traffic ([RFC 3882 §2](https://www.rfc-editor.org/rfc/rfc3882.html#section-2)). The five engineers who
registered the shared BLACKHOLE community in 2016 came from an Internet exchange, two network operators
and Nokia. The number 666 was already a habit among operators: the registration notes that it was
commonly associated with blackholing
([RFC 7999 §5](https://www.rfc-editor.org/rfc/rfc7999.html#section-5)).

</details>

The mechanism has four steps:

1. **Trigger:** you announce the single attacked address (`203.0.113.130/32`) to your upstream,
   tagged with the well-known **BLACKHOLE** BGP community **`65535:666`** (RFC 7999 §2).
2. **Validation at upstream:** the upstream's inbound policy checks that `203.0.113.130/32` lies
   inside the `/24` you are authorized to announce. That way one customer can never blackhole
   another customer's IP.
3. **Discard rewrite:** the upstream's route-map rewrites the route's `NEXT_HOP` to a pre-agreed
   discard address (such as `192.0.0.66`), which every router in the upstream's backbone routes to
   `blackhole` (`Null0`). Because `/32` beats `/24` by longest-prefix match, all traffic to
   `203.0.113.130` is discarded at the upstream's edge.
4. **Scope control:** the upstream attaches **`NO_EXPORT`** (`65535:65281`) or **`NO_ADVERTISE`**
   (`65535:65282`) so the `/32` blackhole route stays inside the upstream's AS and never leaks
   into the global routing table (RFC 7999 §3.2). You must *not* attach `NO_EXPORT` yourself
   before sending over external BGP (eBGP): your own router would then refuse to advertise the route
   to your upstream.

```mermaid
sequenceDiagram
  participant E as Your edge (AS 65001)
  participant U as Upstream (AS 65002)
  participant I as Internet / Botnet
  E->>U: BGP UPDATE 203.0.113.130/32 + BLACKHOLE (65535:666)
  Note over U: Rewrite NEXT_HOP -> discard (blackhole), add NO_EXPORT
  I->>U: 20 Gbit/s flood to 203.0.113.130
  Note over U: Dropped at upstream border
  I->>U: Real user traffic to 203.0.113.10
  U->>E: Delivered cleanly over uncongested link
```

**The trade-off:** destination RTBH drops *every* packet to `203.0.113.130` — both the flood and
legitimate users. You sacrifice one server to keep your link and all your other servers online.

RFC 5635 says this openly: the blackhole does "complete" the attack, because the target is now
unreachable for everyone ([§3.1](https://www.rfc-editor.org/rfc/rfc5635.html#section-3.1)). The
attacker wanted the server offline, and you took it offline for them. What you get back is
everything else on the link. The RFC suggests a way to soften the price: move the service to a new
address and update DNS. It also names the limit, since many botnets are told to attack a *name* and
look it up again from time to time, so the flood follows the move
([§4](https://www.rfc-editor.org/rfc/rfc5635.html#section-4)).

The community is also a request, not a command. A network may honor or ignore it, and two neighbors
must agree on its use before anyone sends it
([RFC 7999 §3.1](https://www.rfc-editor.org/rfc/rfc7999.html#section-3.1)). So settle and test it
with your upstream on a quiet day. During an attack, a request the upstream never agreed to looks
the same from your side as one that worked, except that the flood keeps coming.

<details class="deeper"><summary>Going deeper: discard next hops, provider communities and blackholing at exchanges</summary>

The upstream needs an address that every border router already routes to the null interface.
For IPv4, operators pick an address themselves, from private or documentation space or from space they
never use (RFC 6666 §1 describes this practice), and install a static route for it on every router.
IPv6 has one set aside: the discard-only prefix `100::/64` (RFC 6666).

BLACKHOLE `65535:666` was only registered as a well-known community in 2016 (RFC 7999, an
Informational document rather than an Internet standard). Before that, networks triggered
blackholing in different ways: their own community, a special next-hop address, or a separate BGP
session (RFC 7999 §1). Some providers still document their own trigger next to their other action
communities, so read your upstream's documentation for what it accepts.

Internet Exchange Point (IXP) route servers can honor BLACKHOLE too. A member announces its
attacked /32 to the route server, and the next hop is pointed at a blackhole address the exchange
provides. ARouteServer's `rewrite-next-hop` option, for example, does this at the route server.
Members that accept the route then drop the flood before it crosses the exchange to you. RFC 7999 §3.3 applies
the same rules there as on a direct session: accept the /32 only with the community and only inside
prefixes the announcing member is authorized to originate.

</details>

```show
title: Destination RTBH, step by step
text: Step through AS 65001 blackholing 203.0.113.130 at AS 65002's border.
simplifies: One upstream border router; its iBGP spread to other borders is not shown.
stage:
  nodes:
    bot: {at: [40, 150], kind: host, label: botnet}
    up: {at: [210, 150], label: "upstream AS 65002"}
    edge: {at: [380, 150], label: "edge AS 65001"}
    srv: {at: [520, 60], kind: host, label: "203.0.113.130"}
    shop: {at: [520, 240], kind: host, label: "203.0.113.10"}
  links: [bot-up, up-edge, edge-srv, edge-shop]
tables:
  "up: routes":
    columns: [prefix, next hop]
    rows: [["203.0.113.0/24", edge]]
simulate:
  - caption: "Trigger: edge announces 203.0.113.130/32 with BLACKHOLE 65535:666. It doesn't add NO_EXPORT itself, or it couldn't send it over eBGP."
    send: [{from: edge, to: up, label: "UPDATE /32 BLACKHOLE", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.130/32, AS_PATH: 65001, COMMUNITY: "65535:666"}, tag: [NLRI, COMMUNITY]}]
  - caption: "Validation and rewrite: the /32 lies inside AS 65001's /24, so the upstream accepts it, sets NEXT_HOP to the discard address 192.0.0.66 and adds NO_EXPORT."
    tables: {"up: routes": {set: [["203.0.113.130/32", "192.0.0.66 → discard, NO_EXPORT"]]}}
  - caption: Longest match picks the /32, and the flood is dropped at the upstream's edge. Your link empties and 203.0.113.10 works again; 203.0.113.130 is offline.
    send:
      - {path: [bot, up, edge], label: flood, color: "#c92a2a", drop: "blackhole /32"}
      - {path: [up, edge, shop], label: "user traffic", color: "#2b8a3e", at: 0.5}
```

```quiz
question: "Why must the upstream check that 203.0.113.130/32 lies inside the customer's own /24 before honoring BLACKHOLE?"
choices:
  - text: "Otherwise any customer could blackhole any address on the Internet"
    correct: true
    why: "BLACKHOLE is a powerful instruction. Accepting it only for the customer's own space limits it to their own servers."
  - text: "/32 routes are always bogons"
    why: "They are normally filtered from the Internet table, but RTBH deliberately accepts them inside the provider."
  - text: "The community is invalid on /24s"
    why: "The check is about ownership, not the community format."
```

```quiz
question: "Why shouldn't you attach NO_EXPORT yourself to the BLACKHOLE route you send?"
choices:
  - text: "Your own router would then refuse to advertise it over eBGP to the upstream at all"
    correct: true
    why: "NO_EXPORT means don't send outside this AS. The upstream adds it after receiving the route."
  - text: "The upstream would treat it as a leak"
    why: "The problem appears earlier: the route never leaves your router."
  - text: "NO_EXPORT cancels BLACKHOLE"
    why: "They can coexist on the same route: you attach BLACKHOLE, and the upstream adds NO_EXPORT or NO_ADVERTISE (RFC 7999 §3.2)."
```

## Source-based RTBH: dropping the attacker, not the victim

What if the attacked server is your primary web shop and you cannot afford to take it offline? If
the attack comes from a small set of identifiable, non-spoofed source addresses, an upstream
provider can use **source-based RTBH** (RFC 5635 §4).

Source-based RTBH combines two pieces you have already met:

1. **Loose uRPF** enabled on the upstream's external border interfaces. Because the upstream holds
   a full Internet routing table, loose uRPF accepts all normal routed traffic.
2. **A `/32` blackhole route for the attacker's source IP** (for example `192.0.2.66/32` pointed at
   `blackhole`), distributed across the upstream's border routers via internal BGP (iBGP).

When a packet from `192.0.2.66` arrives at the upstream's border, loose uRPF looks up the source
`192.0.2.66` in the FIB. A blackhole route counts as *unusable* for uRPF, so the router drops the
attacker's packets on ingress, before they ever cross your link. Legitimate customers keep reaching
your web shop. Without loose uRPF, the blackhole route would only drop *replies* going back to the
attacker, and the inbound flood would get through untouched.

This pairing is what loose uRPF was invented for. Operators wanted to drop packets by source address
on more than 60 routers within a minute. The quickest answer joined two things routers already had: its
designers removed the interface test from uRPF, made a discard route count as a failure, and let BGP
spread the discard routes ([RFC 5635, Appendix C](https://www.rfc-editor.org/rfc/rfc5635.html#appendix-C)).

<details class="deeper"><summary>Going deeper: where loose uRPF came from</summary>

**Where loose uRPF came from.** In February 2000, attacks hit several large content hosting companies,
and the discussions afterward produced a tough requirement: drop packets by source address, on more
than 60 routers within 60 seconds, with a list of over a thousand lines, at full line rate. Options
included a new protocol and pushing access lists over BGP. Neil Jarvis and Barry Greene took the
quickest answer, the one this lesson describes
([RFC 5635, Appendix C](https://www.rfc-editor.org/rfc/rfc5635.html#appendix-C)).

</details>

Two costs come with it:

- **It's wider than the attack.** Traffic to and from that source is dropped for everyone behind the
  upstream, not only for the victim
  ([RFC 5635 §1](https://www.rfc-editor.org/rfc/rfc5635.html#section-1)).
- **You can't trigger it yourself.** With a destination blackhole, the upstream can check that the
  address is yours. An attacker's address never is, so that check is impossible. RFC 5635 says
  operators should not accept source blackholes from customers or peers, only from their own systems
  ([§4.1](https://www.rfc-editor.org/rfc/rfc5635.html#section-4.1)). In practice you call the
  provider.

```show
title: Source RTBH needs loose uRPF
text: Step through the upstream dropping packets from 192.0.2.66 instead of to the victim.
simplifies: One upstream border; the /32 blackhole for the source is already installed via iBGP.
stage:
  nodes:
    att: {at: [40, 150], kind: host, label: "attacker 192.0.2.66"}
    up: {at: [230, 150], label: "upstream border"}
    edge: {at: [420, 150], label: "your edge"}
    shop: {at: [540, 150], kind: host, label: "web shop"}
  links: [att-up, up-edge, edge-shop]
simulate:
  - caption: Without loose uRPF, the blackhole for 192.0.2.66/32 only matches traffic going to the attacker. The flood toward your shop still gets through.
    send: [{path: [att, up, edge, shop], label: "src 192.0.2.66", color: "#c92a2a", pdu: {proto: IPv4, Source: 192.0.2.66, Destination: web shop}, tag: [Source]}]
  - caption: With loose uRPF on the border's external interfaces, the source lookup finds a blackhole route, which counts as unusable. Dropped on ingress.
    ports: {up:att: {text: "loose uRPF", tone: ok}}
    send: [{path: [att, up, edge, shop], label: "src 192.0.2.66", color: "#c92a2a", drop: "source blackholed", pdu: {proto: IPv4, Source: 192.0.2.66, Destination: web shop}, tag: [Source]}]
  - caption: Other users keep reaching the shop. Only the attacker is cut off.
```

```quiz
question: "Why does source-based RTBH fail against an attack with thousands of spoofed sources?"
choices:
  - text: "It needs one blackhole route per real source address, and spoofed sources change constantly"
    correct: true
    why: "Source RTBH suits a few identifiable, non-spoofed attackers. Random forged sources need a different tool, like FlowSpec."
  - text: "Loose uRPF can't run on border routers"
    why: "Loose uRPF is exactly what runs on the external border interfaces."
  - text: "Blackhole routes only work for destinations"
    why: "With loose uRPF, a blackhole route also blocks that address as a source."
```

## Surgical filtering: BGP FlowSpec (RFC 8955)

Destination RTBH drops all traffic to one IP. Source RTBH fails when an attack uses thousands of
spoofed sources. **BGP FlowSpec** (flow specification, RFC 8955) sits between the two: a controller
or customer sends detailed firewall rules over BGP.

FlowSpec rules travel in their own BGP address family, separate from normal routes. Its Subsequent
Address Family Identifier (SAFI) is `133`, with Address Family Identifier (AFI) `1` for IPv4 (RFC
8955) and AFI `2` for IPv6 (RFC 8956).

A normal route matches only a destination prefix. A FlowSpec rule, carried as **Network Layer
Reachability Information (NLRI)**, can combine any of the 12 component types RFC 8955 defines for
IPv4: destination prefix, source prefix, IP protocol, source/destination ports, ICMP type/code, TCP
flags, packet length, Differentiated Services Code Point (DSCP), and fragment flags.

A BGP extended community carries the action (RFC 8955 §7). Examples are `traffic-rate 0` (drop),
rate-limit to a set rate in bytes per second, or redirect to a Virtual Routing and Forwarding (VRF) instance, a
separate routing table, such as one that leads to a scrubbing (cleaning) service.

Why put firewall rules in a routing protocol? The first version, RFC 5575 (2009), lists what the job needs: efficient distribution to many routers, inter-domain
reach with routing policy, and tight integration with ordinary unicast routing so a rule can be
checked. The RFC builds on BGP for this, and the lesson's reading is that BGP already did the first
two ([RFC 5575 §1](https://www.rfc-editor.org/rfc/rfc5575.html#section-1)).

<details class="deeper"><summary>Going deeper: the first FlowSpec</summary>

**The first FlowSpec.** RFC 5575 (2009) was written by Pedro Marques and five co-authors.

</details>

That check is what makes a rule from a stranger acceptable. Your upstream honors it only for destinations it already sends to
you. Dropping that traffic one hop early takes nothing from anyone else, because you could have
dropped it yourself on arrival
([RFC 8955 §6](https://www.rfc-editor.org/rfc/rfc8955.html#section-6)).

```figure
type: header
title: BGP FlowSpec NLRI, drop UDP from port 53 to 203.0.113.10
note: "Layout from RFC 8955 §4."
fields:
  - {name: NLRI Length, short: Len, bits: 8, about: "Length of the rule in bytes"}
  - {name: Component Type, short: Type, bits: 8, value: 1, about: "1 means Destination Prefix"}
  - {name: Prefix Length, bits: 8, value: 32, about: "Length of the destination prefix"}
  - {name: Destination Prefix, bits: var, value: "203.0.113.10", highlight: true, about: "Only as many bytes as the prefix length needs"}
  - {name: Component Type, short: Type, bits: 8, value: 3, about: "3 means IP Protocol"}
  - {name: Operator, short: Op, bits: 8, about: "End-of-list flag, value size and comparison (equal here)"}
  - {name: Value, bits: 8, value: 17, about: "IP protocol number"}
  - {name: Component Type, short: Type, bits: 8, value: 6, about: "6 means Source Port"}
  - {name: Operator, short: Op, bits: 8, about: "End-of-list flag, value size and comparison (equal here)"}
  - {name: Value, bits: 16, value: 53, about: "Source port number"}
```

```figure
type: header
title: Traffic-rate action, an Extended Community carried with the rule
note: "Layout from RFC 8955 §7.1."
fields:
  - {name: Type, bits: 8, value: "0x80", about: "Transitive experimental community"}
  - {name: Sub-Type, bits: 8, value: "0x06", about: "0x06 means traffic-rate"}
  - {name: Local Administrator, short: AS, bits: 16, about: "Can hold an AS number; informational only, so receivers should not interpret it"}
  - {name: Rate, bits: 32, value: 0, highlight: true, about: "Bytes per second as a floating-point number; 0 drops everything"}
```

Take a DNS amplification attack against `203.0.113.10`. A single FlowSpec rule says *"drop UDP
source port 53 destined for `203.0.113.10/32`"*. The upstream discards the flood in hardware, while
Hypertext Transfer Protocol Secure (HTTPS, TCP port 443) to the very same server stays online.

The precision has a price. Routers hold a limited number of rules, so a provider may need to cap
them. A filter that drops one kind of packet and passes the next is hard to diagnose, because a ping
can work while the application fails.

And a port match can miss part of a flood: when a large UDP
reply is split into fragments, only the first one carries the port numbers. The RFC warns about all
three ([RFC 8955 §12](https://www.rfc-editor.org/rfc/rfc8955.html#section-12)). For the leftover
fragments you need a rule that matches something every fragment has, such as the fragment flags or
the addresses.

<details class="deeper"><summary>Going deeper: FlowSpec validation, ordering and a real outage</summary>

A FlowSpec rule is a firewall rule that arrives over BGP, so the receiving router must decide
whether to trust it.

- **Validation** (RFC 8955 §6): by default a rule is accepted only if it contains a destination
  prefix, it came from the same neighbor as the best unicast route for that destination, and no
  more specific unicast route for it comes from a different neighboring AS. In plain words: you may
  only filter traffic towards addresses you are the route for.
- **Ordering** (RFC 8955 §5.1): when several rules match a packet, the router compares them
  component by component, in type order; the rule with the more specific destination prefix wins,
  and so on. Every router applies the same order, so the network behaves consistently.
- **Hardware limits.** Each rule uses entries in the forwarding chip's filter memory, which is small.
  Providers may cap how many rules a customer may send; the limit depends on the provider and its
  hardware.
- **A real outage.** In March 2013 Cloudflare pushed a FlowSpec rule to drop packets with a length
  of 99,971 to 99,985 bytes, values larger than any packet on their network. The routers used up all
  their RAM on the rule and crashed. Cloudflare dropped off the Internet at 09:47 UTC and all its
  services were back by 10:49 UTC, with restoration starting after about 30 minutes. Rules from a tool should be checked for
  sane values before they reach routers.

</details>

```show
title: A FlowSpec rule drops only the flood
text: Step through a rule matching UDP source port 53 to 203.0.113.10, with traffic-rate 0.
simplifies: One upstream router receives the rule; real FlowSpec rules spread through the provider by BGP.
stage:
  nodes:
    refl: {at: [40, 60], kind: host, label: "DNS reflectors"}
    user: {at: [40, 240], kind: host, label: "real user"}
    up: {at: [250, 150], label: upstream}
    srv: {at: [460, 150], kind: host, label: "203.0.113.10"}
  links: [refl-up, user-up, up-srv]
simulate:
  - caption: The rule travels in BGP as a FlowSpec NLRI with a traffic-rate 0 action.
    send: [{from: srv, to: up, label: "FlowSpec rule", color: "#1c7ed6", pdu: {proto: BGP UPDATE FlowSpec, Destination: 203.0.113.10/32, IP protocol: 17 (UDP), Source port: 53, Action: traffic-rate 0}, tag: [Source port, Action]}]
  - caption: DNS replies from source port 53 match all three components. Dropped at the upstream.
    send: [{path: [refl, up, srv], label: "UDP src port 53", color: "#c92a2a", drop: "FlowSpec: rate 0", pdu: {proto: UDP, Source port: 53, Destination: 203.0.113.10}, tag: [Source port]}]
  - caption: HTTPS to the same server, TCP port 443, matches nothing and passes. The server stays online.
    send: [{path: [user, up, srv], label: "TCP dst port 443", color: "#2b8a3e", pdu: {proto: TCP, Destination: "203.0.113.10:443"}, tag: [Destination]}]
```

```quiz
question: "What can FlowSpec do that destination RTBH can't?"
choices:
  - text: "Drop only the attack traffic, for example UDP source port 53, while other traffic to the same server keeps flowing"
    correct: true
    why: "FlowSpec matches on protocol, ports and more. RTBH matches only the destination prefix, so it drops everything."
  - text: "Stop attacks without the upstream's help"
    why: "FlowSpec rules still run on the upstream's routers; you send them over BGP."
  - text: "Make the victim's address unreachable"
    why: "That's what RTBH does. FlowSpec exists to avoid it."
```

## What goes wrong and how you'd see it

- **Strict uRPF silently dropping customer traffic:** a multihomed customer starts using a new
  prefix, announced mainly to its other provider. Its packets arrive on your interface and vanish
  with no ICMP error, while your router's reverse-path drop counter climbs.
- **Missing link-subnet permit in a BCP 38 ACL:** attaching an ingress ACL that permits only the
  customer's `/24` drops the customer's BGP keepalives from `10.0.1.1`, tearing down the BGP
  session when the hold timer expires.
- **RTBH community stripped in transit:** forgetting to enable sending standard communities on the
  eBGP session (or accidentally attaching `NO_EXPORT` on the sender side) means the `/32` either
  never reaches the upstream or arrives without `65535:666` and is ignored.
- **Over-permissive upstream RTBH filter:** if an upstream accepts `/32` BLACKHOLE routes without
  verifying the customer owns the covering prefix, a misconfigured or malicious customer can
  blackhole any IP address on the Internet.

```quiz
question: "You add a BCP 38 ACL on a BGP customer port permitting only the customer's /24. Ninety seconds later the BGP session drops. Why?"
choices:
  - text: "The customer's BGP keepalives come from its link address in 10.0.1.0/31, which the ACL drops, so the hold timer expires"
    correct: true
    why: "The link subnet must be permitted too; BGP and ICMP use it."
  - text: "BCP 38 always resets BGP sessions"
    why: "A correct ACL leaves BGP alone."
  - text: "The customer started spoofing"
    why: "The genuine keepalives were dropped; nothing was forged."
```

## Seen in a running lab

Two labs put these defenses on the upstream router `up`, a Linux router running FRR, so both the
kernel's counters and BGP's view are visible.

**Strict uRPF dropping a spoofed packet.** In `inet-anti-spoofing`, `up` looks up the route back to
a packet's source and counts every packet whose source would be reached through another interface:

```text
up# ip route get 203.0.113.10
203.0.113.10 via 10.0.2.0 dev eth1 src 10.0.2.1 uid 0
    cache
up# sysctl -w net.ipv4.conf.eth2.rp_filter=1
net.ipv4.conf.eth2.rp_filter = 1
up# nstat -az TcpExtIPReversePathFilter
#kernel
TcpExtIPReversePathFilter       0                  0.0

server# ping -c3 -W1 192.0.2.10
...
3 packets transmitted, 0 received, 100% packet loss, time 2060ms

up# nstat -az TcpExtIPReversePathFilter
#kernel
TcpExtIPReversePathFilter       3                  0.0
```

`ip route get` asks the kernel which way it would send to `cust`'s server: out `eth1`, through `pe`.
But `server`'s packets arrive on `eth2`, `up`'s direct link to `cust`, so strict mode (`rp_filter=1`)
drops all three. `nstat -az` prints the kernel counter (the first number is the total, the second a
rate). It rose by exactly the three pings. Nothing here was forged: the multihomed customer's
asymmetric path is enough to make strict uRPF drop its genuine traffic.

**A blackholed destination.** In `inet-ddos-rtbh`, the victim's /32 tagged with the blackhole
community arrives at `up`, and the route that follows points at nothing:

```text
up# show bgp ipv4 unicast 203.0.113.130/32
BGP routing table entry for 203.0.113.130/32, version 4
Paths: (1 available, best #1, table default, inform peer to blackhole prefix)
  Not advertised to any peer
  65001
    192.0.0.66 from 10.0.1.0 (10.255.0.1)
      Origin incomplete, metric 0, valid, external, best (First path received)
      Community: blackhole no-export
      Last update: Wed Dec  9 04:51:44 2026

up# show ip route 203.0.113.130
Routing entry for 203.0.113.130/32
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:11 ago
    192.0.0.66 (recursive), weight 1
  *   unreachable (blackhole), weight 1
```

`edge` sent the `/32` with the BLACKHOLE community; `up`'s import policy rewrote the next hop to its
discard address `192.0.0.66` and added `no-export`. FRR recognizes the community (`inform peer to
blackhole prefix`), and `Not advertised to any peer` is `NO_EXPORT` at work: the `/32` stays in
`up`'s AS. The route table shows the recursion: the next hop `192.0.0.66` resolves to a blackhole, so
every packet to `203.0.113.130` is dropped right here. `Origin incomplete` is the redistributed
static route that triggered it on `edge`.

**A blackholed source.** For source RTBH, the attacker's address is blackholed, and loose uRPF
turns that route into a drop for packets *from* it:

```text
up# sysctl net.ipv4.conf.eth2.rp_filter
net.ipv4.conf.eth2.rp_filter = 2
up# show ip route 192.0.2.66
Routing entry for 192.0.2.66/32
  Known via "static", distance 1, metric 0, best
  Last update 00:00:06 ago
  * unreachable (blackhole), weight 1
up# nstat -az TcpExtIPReversePathFilter
#kernel
TcpExtIPReversePathFilter       0                  0.0

bot# ping -c5 -W1 203.0.113.10
...
5 packets transmitted, 0 received, 100% packet loss, time 4118ms

user# ping -c3 -W1 203.0.113.10
...
3 packets transmitted, 3 received, 0% packet loss, time 2032ms

up# nstat -az TcpExtIPReversePathFilter
#kernel
TcpExtIPReversePathFilter       5                  0.0
```

`eth2`, `up`'s link to `inet`, already runs loose uRPF (`2`). The static blackhole for the attacker's
`192.0.2.66/32` is a more specific route than anything `inet` announces. A blackhole route does not
count as a way back for the source check, so loose uRPF now fails for that one source. The
counter rose by exactly `bot`'s five pings, while `user`, whose source still has a real route,
reaches `web` as before.

## Summary

- Normal forwarding reads only the destination address, so a host can forge the source. In a reflection attack, innocent servers then send their replies to the victim, and large replies turn reflection into amplification.
- BCP 38 stops forged packets at the customer-facing edge, the only place that knows for certain which sources belong on a link. On a link that runs BGP, the filter must also permit the link's own subnet, which the session uses.
- uRPF automates that check with a lookup of the source address. Strict mode suits single-homed links, but it drops genuine traffic from multihomed customers whose paths are asymmetric.
- Loose uRPF asks only whether any route to the source exists. It never breaks asymmetric routing, but it stops only unrouted sources, and nearly nothing when a default route counts.
- A volumetric flood fills your access link before your own router sees it, so the traffic must be dropped upstream.
- Destination RTBH announces the attacked host route with the BLACKHOLE community. It saves the link and the other servers, but takes the attacked address offline for everyone.
- Source RTBH combines a blackhole route for the attacker with loose uRPF. It keeps the victim reachable, but suits only a few real, identifiable sources.
- BGP FlowSpec carries a rule that matches fields such as protocol and port, so an upstream can drop the flood and pass other traffic to the same server.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Source address spoofing | Forging someone else's address in a packet's source field | Source spoofing, reflection and amplification |
| Reflection attack | Sending requests with the victim's address as source, so that servers reply to the victim | Source spoofing, reflection and amplification |
| Amplification | Reflection in which each reply is much larger than the request | Source spoofing, reflection and amplification |
| Network ingress filtering (BCP 38) | Accepting from a customer only packets whose source lies in that customer's prefixes | Stopping spoofing at the source: BCP 38 |
| Unicast Reverse Path Forwarding (uRPF) | A check that looks up a packet's source address in the forwarding table | Automating ingress filtering: the four uRPF modes |
| Strict uRPF | Accepts a packet only if the best route to its source uses the arrival interface | Automating ingress filtering: the four uRPF modes |
| Loose uRPF | Accepts a packet if any route to its source exists, on any interface | Automating ingress filtering: the four uRPF modes |
| Volumetric DDoS attack | A flood that sends more traffic than the victim's access link can carry | Volumetric DDoS: why your own firewall cannot save you |
| Destination RTBH | Signaling the upstream over BGP to drop all traffic to one attacked address | Destination-based RTBH (RFC 5635 and RFC 7999) |
| BLACKHOLE community | The well-known BGP tag, 65535:666, that asks a neighbor to discard traffic to a prefix | Destination-based RTBH (RFC 5635 and RFC 7999) |
| Source RTBH | Dropping all traffic from one address with a blackhole route plus loose uRPF | Source-based RTBH: dropping the attacker, not the victim |
| BGP FlowSpec | Match-and-action traffic rules distributed over BGP | Surgical filtering: BGP FlowSpec (RFC 8955) |

## Check your understanding

1. A router has a default route (`0.0.0.0/0`) in its FIB and runs **loose uRPF** on its
   customer-facing interface. Which spoofed source addresses will loose uRPF drop?

   <details class="deeper"><summary>Answer</summary>

   **None** (except addresses explicitly pointed to a blackhole/null route). Because `0.0.0.0/0`
   matches every IPv4 address, every source has a route in the FIB (RFC 3704 §2.4).

   </details>

2. Why must you *not* attach the `NO_EXPORT` community yourself when sending a `/32` BLACKHOLE
   route to your eBGP upstream provider?

   <details class="deeper"><summary>Answer</summary>

   `NO_EXPORT` (`65535:65281`) tells a BGP speaker not to advertise the route outside its own AS.
   If you attach it locally, your own router refuses to send the `/32` over the eBGP session to
   your upstream. Let the upstream attach `NO_EXPORT` on ingress.

   </details>

3. In source-based RTBH, an upstream adds a `/32` blackhole route for an attacker's IP, but
   forgets to enable loose uRPF on its Internet-facing interface. What happens during the attack?

   <details class="deeper"><summary>Answer</summary>

   The attacker's inbound flood still crosses the upstream and saturates the victim's link. The
   blackhole route only drops *return* traffic destined to the attacker's IP.

   </details>

4. An attacker launches a DNS amplification flood (UDP source port 53), reflected off 10,000 open
   resolvers, against your e-commerce web server (`203.0.113.10`, serving HTTPS on TCP port 443). Compare
   destination RTBH, source RTBH, and FlowSpec for this attack.

   <details class="deeper"><summary>Answer</summary>

   **Destination RTBH** stops the flood but takes the web server completely offline. **Source
   RTBH** would need 10,000 blackhole routes. It would also drop every legitimate packet from those
   resolvers into your network: the flood's sources are genuine reflectors, real servers that
   others use, not forged addresses. **FlowSpec** drops only UDP source port 53 to
   `203.0.113.10/32`, stopping the flood while keeping HTTPS (TCP 443) online.

   </details>

## Where you'll see this

- `inet-anti-spoofing`: launch a spoofed reflection ping, block it with BCP 38 ACLs, break a
  multihomed customer with strict uRPF, and fix it with feasible-path-style filtering.
- `inet-ddos-rtbh`: trigger destination RTBH with `65535:666`, stop an attacker with source RTBH
  and loose uRPF, and compare with FlowSpec.
- `inet-troubleshooting-2`: diagnose a multihomed customer's new site that can't reach you, and a
  blackhole request that leaves an attack running.

## Reference

- [BCP 38 (RFC 2827) §3](https://www.rfc-editor.org/rfc/rfc2827.html#section-3): network ingress filtering
- [RFC 2827 §1, §2, §4, §9](https://www.rfc-editor.org/rfc/rfc2827.html): what ingress filtering doesn't stop, the SYN flood background and its references, and why the authors didn't recommend a reverse-path check
- [RFC 2267](https://www.rfc-editor.org/rfc/rfc2267.html): P. Ferguson and D. Senie, the January 1998 first version of BCP 38
- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): the IPv4 header; the checksum covers the header only and is recomputed at each hop
- [RFC 1812 §5.3.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.8): the 1995 router requirement for source address validation, off by default
- D. D. Clark, ["The Design Philosophy of the DARPA Internet Protocols"](https://www.cs.princeton.edu/courses/archive/spr13/cos461/papers/clark88.pdf), ACM SIGCOMM Computer Communication Review, 1988: the ordered design goals, with accountability last
- [RFC 3704 §2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2): strict, feasible-path, loose and loose-ignoring-default uRPF
- [RFC 3704 §3.2, §4.1](https://www.rfc-editor.org/rfc/rfc3704.html#section-3.2): ingress filtering protects your own infrastructure; why loose mode isn't recommended toward customers
- [RFC 8704 §3](https://www.rfc-editor.org/rfc/rfc8704.html#section-3): enhanced feasible-path uRPF
- [RFC 8704 §1.1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1.1): the definition of a customer cone
- [RFC 8704 §1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1): who wrote it and why: providers' fear of dropping customers' genuine packets
- [CISA alert TA13-088A, DNS amplification attacks](https://www.cisa.gov/news-events/alerts/2013/03/29/dns-amplification-attacks): spoofed ANY queries
- [CISA alert TA14-017A](https://www.cisa.gov/news-events/alerts/2014/01/17/udp-based-amplification-attacks): UDP amplification factors
- [CISA alert TA14-013A, NTP amplification attacks using CVE-2013-5211](https://www.cisa.gov/news-events/alerts/2014/01/13/ntp-amplification-attacks-using-cve-2013-5211): `monlist` returns the last 600 addresses
- [GitHub: February 28th DDoS incident report](https://github.blog/2018-03-01-ddos-incident-report/): the 2018 Memcached attack
- [RFC 5635](https://www.rfc-editor.org/rfc/rfc5635.html): destination and source-based RTBH
- [RFC 5635 §1, §3.1, §4, Appendix C](https://www.rfc-editor.org/rfc/rfc5635.html): why drop with routes, "completing" the attack, who may trigger a source blackhole, and Barry Greene's history of loose uRPF
- [RFC 3882 §2](https://www.rfc-editor.org/rfc/rfc3882.html#section-2): D. Turk (Bell Canada, 2004), blackholing on selected routers with BGP communities
- [RFC 7999 §3.1](https://www.rfc-editor.org/rfc/rfc7999.html#section-3.1): honoring BLACKHOLE is each operator's choice and must be agreed first
- [RFC 7999 §1, §2, §3, §5](https://www.rfc-editor.org/rfc/rfc7999.html): blackholing before the standard, the BLACKHOLE community and its scope, route servers, the 666 value
- [ARouteServer default general.yml, `blackhole_filtering`](https://github.com/pierky/arouteserver/blob/master/config.d/general.yml): `rewrite-next-hop` to an exchange blackhole next hop
- [Linux ip-sysctl, `rp_filter`](https://docs.kernel.org/networking/ip-sysctl.html): 0/1/2, the maximum of `all` and the interface value is used
- [RFC 6666 §1, §2](https://www.rfc-editor.org/rfc/rfc6666.html): the IPv6 discard prefix; operators' use of private and documentation space for RTBH
- [RFC 8956](https://www.rfc-editor.org/rfc/rfc8956.html): FlowSpec for IPv6 (AFI 2)
- [RFC 8955 §4–§7](https://www.rfc-editor.org/rfc/rfc8955.html): FlowSpec NLRI, ordering, validation and actions
- [RFC 8955 §12](https://www.rfc-editor.org/rfc/rfc8955.html#section-12): FlowSpec's limits: router capacity, harder diagnosis, fragments without port numbers
- [RFC 5575 §1](https://www.rfc-editor.org/rfc/rfc5575.html#section-1): the 2009 first version of FlowSpec and why it uses BGP
- [Cloudflare: Today's outage post mortem](https://blog.cloudflare.com/todays-outage-post-mortem-82515/): the 2013 FlowSpec outage
