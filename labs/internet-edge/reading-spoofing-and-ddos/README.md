# Source address validation and DDoS mitigation

Normal Internet Protocol (IP) forwarding looks only at a packet's **destination** address. A
router never asks whether the **source** address really belongs to the link the packet arrived on.
That gap opens the door to two of the Internet's nastiest problems:

- **source address spoofing**: forging someone else's return address;
- **Distributed Denial of Service (DDoS)** floods, which fill a victim's link before the packets
  ever reach its firewall.

This lesson explains how edge networks check source addresses, and how they ask upstream providers
to drop floods before they cross a congested link.

## Source spoofing, reflection and amplification

Think of an IP packet's source address as the return address written on a paper envelope. The
postal service delivers the letter using the destination address and never checks whether the
sender really lives at the return address. Any host allowed to write its own packet headers (raw
socket privileges) can stamp a victim's IP address into the source field.

A spoofed packet cannot complete a Transmission Control Protocol (TCP) three-way handshake,
because the server's reply goes to the victim instead of the attacker. Attackers turn that
behavior into a weapon called a **reflection attack**:

1. The attacker sends thousands of small requests that need no handshake. Typically these are User
   Datagram Protocol (UDP) queries to open **Domain Name System (DNS)** resolvers or **Network Time
   Protocol (NTP)** servers. Each carries the **victim's IP** as its source address.
2. Every innocent server answers the request by sending its reply straight to the victim.
3. A small DNS query can trigger a reply 28 to 54 times its size. (That figure was measured by the
   United States Cybersecurity and Infrastructure Security Agency (CISA); see the table below.) So
   reflection becomes **amplification**: a modest attacker link turns into a massive flood aimed at
   the victim. The attacker's real IP address never appears in the victim's logs.

<details class="deeper"><summary>Going deeper: which protocols amplify, and by how much</summary>

An amplifier needs three things: it answers over UDP (no handshake to prove the source), its reply
is much bigger than the request, and many copies of it are reachable on the Internet. The
bandwidth amplification factors measured by CISA give a sense of scale:

| Protocol | UDP port | Typical amplification | Why the reply is big |
|---|---|---|---|
| DNS | 53 | 28 to 54 times | `ANY` queries and large signed answers |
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
simplifies: One reflector stands for thousands of open resolvers; the byte counts are an illustration (50 times, inside CISA's measured 28 to 54 times for DNS), not measured here.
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

**Best Current Practice (BCP) 38** (Request for Comments (RFC) 2827 §3) defines **network ingress
filtering**. On every customer-facing interface, accept only packets whose source IP falls inside
the prefixes assigned to that customer, and drop everything else.

Take a single-homed customer link, such as a broadband Local Area Network (LAN) assigned
`198.51.100.0/24`. There, ingress filtering is a two-line **Access Control List (ACL)**:

1. Permit source `198.51.100.0/24`.
2. Drop all other sources.

On a customer link that runs the Border Gateway Protocol (BGP), there is one more detail. The filter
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

| Mode | RFC | Rule to accept packet | Strength | Catch |
|---|---|---|---|---|
| **Strict uRPF** | RFC 3704 §2.2 | Best route to source points out the arrival interface | Exact BCP 38 automatically | Breaks multihomed customers with asymmetric routing |
| **Feasible-path uRPF** | RFC 3704 §2.3 | Any feasible (alternate) BGP route to source points out the arrival interface | Works for symmetric announcements on multihomed links | Fails if customer announces prefix only to its other provider |
| **Enhanced Feasible-Path (EFP-uRPF)** | RFC 8704 §3.1 | Source matches any prefix announced by that customer's Autonomous System (AS), or by the customer's own customers, on *any* interface | Handles partial announcements and multihoming | Requires router hardware/software support (still rare) |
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

<details class="deeper"><summary>Going deeper: how routers and Linux implement the check</summary>

The idea is one lookup, but each implementation adds its own details.

- **Hardware routers** run uRPF as a second lookup in the forwarding chip, on the source address,
  for every packet. Whether that costs forwarding rate or FIB memory depends on the chip and the
  vendor's design (check the platform's documentation). That is why uRPF is not always on by
  default.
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
your access link can carry. Say you buy a 1 Gbit/s circuit from your upstream, and a botnet sends
20 Gbit/s toward your server `203.0.113.130`. Your upstream's router tries to push 20 Gbit/s into a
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

The mechanism has four steps:

1. **Trigger:** you announce the single attacked address (`203.0.113.130/32`) to your upstream,
   tagged with the well-known **BLACKHOLE** BGP community **`65535:666`** (RFC 7999 §2).
2. **Validation at upstream:** the upstream's inbound policy checks that `203.0.113.130/32` lies
   inside the `/24` you are authorized to announce. That way one customer can never blackhole
   another customer's IP.
3. **Discard rewrite:** the upstream's route-map rewrites the route's `NEXT_HOP` to a pre-agreed
   discard address (such as `192.0.0.66`), which every router in the upstream's backbone routes to
   `blackhole` (`Null0`). Because `/32` beats `/24` by longest-prefix match, all traffic to
   `203.0.113.130` is discarded at the upstream's edge in hardware.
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

<details class="deeper"><summary>Going deeper: discard next hops, provider communities and blackholing at exchanges</summary>

The upstream needs an address that every border router already routes to the null interface.
IPv4 has no reserved discard address, so providers pick one from space they never use and install a
static route for it on every router. IPv6 has one: the discard-only prefix `100::/64` (RFC 6666).

BLACKHOLE `65535:666` was only standardized in 2016 (RFC 7999). Before that, networks triggered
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
    why: "They can coexist on the same route; the upstream adds both by design."
```

## Source-based RTBH: dropping the attacker, not the victim

What if the attacked server is your primary web shop and you cannot afford to take it offline? If
the attack comes from a small set of identifiable, non-spoofed source addresses, an upstream
provider can use **source-based RTBH** (RFC 5635 §4).

Source-based RTBH combines two pieces you have already met:

1. **Loose uRPF** enabled on the upstream's external border interfaces. Because the upstream holds
   a full Internet routing table, loose uRPF accepts all normal routed traffic.
2. **A `/32` blackhole route for the attacker's source IP** (for example `192.0.2.66/32` pointed at
   `blackhole`), distributed across the upstream's border routers via iBGP.

When a packet from `192.0.2.66` arrives at the upstream's border, loose uRPF looks up the source
`192.0.2.66` in the FIB. A blackhole route counts as *unusable* for uRPF, so the router drops the
attacker's packets on ingress, before they ever cross your link. Legitimate customers keep reaching
your web shop. Without loose uRPF, the blackhole route would only drop *replies* going back to the
attacker, and the inbound flood would get through untouched.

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
rate-limit to a set bit rate, or redirect to a Virtual Routing and Forwarding (VRF) instance, a
separate routing table, such as one that leads to a scrubbing (cleaning) service.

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
note: "Layout from RFC 8955 §7.3."
fields:
  - {name: Type, bits: 8, value: "0x80", about: "Transitive experimental community"}
  - {name: Sub-Type, bits: 8, value: "0x06", about: "0x06 means traffic-rate"}
  - {name: Local Administrator, short: AS, bits: 16, about: "AS number of the router that set it"}
  - {name: Rate, bits: 32, value: 0, highlight: true, about: "Bytes per second as a floating-point number; 0 drops everything"}
```

Take a DNS amplification attack against `203.0.113.10`. A single FlowSpec rule says *"drop UDP
source port 53 destined for `203.0.113.10/32`"*. The upstream discards the flood in hardware, while
Hypertext Transfer Protocol Secure (HTTPS, TCP port 443) to the very same server stays online.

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
  their memory on the rule and crashed, and the whole network was offline for about an hour
  (62 minutes, by Cloudflare's timeline). Rules from a tool should be checked for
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

- [BCP 38 (RFC 2827) §3](https://www.rfc-editor.org/rfc/rfc2827#section-3): network ingress filtering
- [RFC 3704 §2](https://www.rfc-editor.org/rfc/rfc3704#section-2): strict, feasible-path, loose and loose-ignoring-default uRPF
- [RFC 8704 §3](https://www.rfc-editor.org/rfc/rfc8704#section-3): enhanced feasible-path uRPF
- [CISA alert TA14-017A](https://www.cisa.gov/news-events/alerts/2014/01/17/udp-based-amplification-attacks): UDP amplification factors
- [CISA alert TA14-013A, NTP amplification attacks using CVE-2013-5211](https://www.cisa.gov/news-events/alerts/2014/01/13/ntp-amplification-attacks-using-cve-2013-5211): `monlist` returns the last 600 addresses
- [GitHub: February 28th DDoS incident report](https://github.blog/2018-03-01-ddos-incident-report/): the 2018 Memcached attack
- [RFC 5635](https://www.rfc-editor.org/rfc/rfc5635): destination and source-based RTBH
- [RFC 7999 §1, §2, §3](https://www.rfc-editor.org/rfc/rfc7999): blackholing before the standard, the BLACKHOLE community and its scope, route servers
- [ARouteServer default general.yml, `blackhole_filtering`](https://github.com/pierky/arouteserver/blob/master/config.d/general.yml): `rewrite-next-hop` to an exchange blackhole next hop
- [Linux ip-sysctl, `rp_filter`](https://docs.kernel.org/networking/ip-sysctl.html): 0/1/2, the maximum of `all` and the interface value is used
- [RFC 6666](https://www.rfc-editor.org/rfc/rfc6666): the IPv6 discard prefix
- [RFC 8956](https://www.rfc-editor.org/rfc/rfc8956): FlowSpec for IPv6 (AFI 2)
- [RFC 8955 §4–§7](https://www.rfc-editor.org/rfc/rfc8955): FlowSpec NLRI, ordering, validation and actions
- [Cloudflare: Today's outage post mortem](https://blog.cloudflare.com/todays-outage-post-mortem-82515/): the 2013 FlowSpec outage
