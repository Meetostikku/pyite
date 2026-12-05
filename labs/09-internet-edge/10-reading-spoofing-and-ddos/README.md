# Source address validation and DDoS mitigation

Normal Internet Protocol (IP) forwarding looks only at the **destination** address of a packet. A
router never asks whether the **source** address actually belongs to the link the packet arrived
on. That omission enables two of the Internet's nastiest problems: **source address spoofing**
(forging someone else's return address) and **Distributed Denial of Service (DDoS)** floods that
saturate a victim's link before packets ever reach its firewall. This lesson explains how edge
networks validate source addresses and how they signal upstream providers to drop floods before
they cross a congested link.

## Source spoofing, reflection and amplification

Think of an IP packet's source address as the return address written on a paper envelope. The
postal service delivers the letter using the destination address and never checks whether the
sender really lives at the return address. Any host with raw socket privileges can stamp a
victim's IP address into the source field.

A spoofed packet cannot complete a Transmission Control Protocol (TCP) three-way handshake,
because the server's reply goes to the victim instead of the attacker. Attackers turn that
behaviour into a weapon called a **reflection attack**:

1. The attacker sends thousands of small stateless requests — typically User Datagram Protocol (UDP)
   queries to open **Domain Name System (DNS)** resolvers or **Network Time Protocol (NTP)**
   servers — with the **victim's IP** as the source address.
2. Every innocent server answers the request by sending its reply straight to the victim.
3. Because a tiny 60-byte DNS query can trigger a 3,000-byte response (a 50× ratio), reflection
   becomes **amplification**: a modest attacker link turns into a massive flood aimed at the
   victim, while the attacker's real IP address never appears in the victim's logs.

```mermaid
sequenceDiagram
  participant A as Attacker (198.51.100.10)
  participant R as Public Reflector (192.0.2.10)
  participant V as Victim (203.0.113.10)
  A->>R: Small UDP query (spoofed src = 203.0.113.10)
  R->>V: Large UDP reply (dst = 203.0.113.10)
  Note over V: Flooded by replies it never asked for
```

## Stopping spoofing at the source: BCP 38

Once a spoofed packet enters the core of the Internet, telling a forged source from a real one is
nearly impossible. The only router that knows for certain which source addresses a customer owns
is the **edge router directly connected to that customer**.

**Best Current Practice (BCP) 38** (Request for Comments (RFC) 2827 §3) defines **network ingress
filtering**: on every customer-facing interface, accept only packets whose source IP falls inside
the prefix(es) assigned to that customer, and drop everything else.

On a single-homed customer link — such as a broadband Local Area Network (LAN) assigned
`198.51.100.0/24` — ingress filtering is a two-line **Access Control List (ACL)**:

1. Permit source `198.51.100.0/24`.
2. Drop all other sources.

When applied to a routed Border Gateway Protocol (BGP) customer link, remember one operational
detail: the filter must also permit the **point-to-point link subnet** (for example
`10.0.1.0/31`), because the customer router uses that address for BGP sessions and Internet
Control Message Protocol (ICMP) replies toward your router.

## Automating ingress filtering: the four uRPF modes

Maintaining static ACLs by hand across thousands of BGP customers whose prefixes change over time
is error-prone. **Unicast Reverse Path Forwarding (uRPF)** (RFC 3704, RFC 8704) automates the
check by querying the router's own Forwarding Information Base (FIB) for the packet's **source**
address: *"if I were forwarding a packet back to this source, would I send it out the interface it
just arrived on?"*

| Mode | RFC | Rule to accept packet | Strength | Catch |
|---|---|---|---|---|
| **Strict uRPF** | RFC 3704 §2.2 | Best route to source points out the arrival interface | Exact BCP 38 automatically | Breaks multihomed customers with asymmetric routing |
| **Feasible-path uRPF** | RFC 3704 §2.3 | Any feasible (alternate) BGP route to source points out the arrival interface | Works for symmetric announcements on multihomed links | Fails if customer announces prefix only to its other provider |
| **Enhanced Feasible-Path (EFP-uRPF)** | RFC 8704 §3.1 | Source matches any prefix announced by that customer's Autonomous System (AS) (or customer cone) on *any* interface | Handles partial announcements and multihoming | Requires router hardware/software support (still rare) |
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

### Why strict uRPF breaks multihoming

Suppose a business customer (Autonomous System (AS) `65010`, prefix `203.0.113.0/24`) buys transit from Provider 1 and
Provider 2. The customer prepends its AS toward Provider 2 so inbound traffic arrives via Provider
1, while its outbound traffic to a server behind Provider 2 leaves directly via Provider 2.

On Provider 2's router, the **best** route back to `203.0.113.0/24` points via Provider 1 (shorter
AS path), not out the customer's direct interface. When the customer sends legitimate packets out
its direct link to Provider 2, **strict uRPF** sees the mismatch and drops every packet. That is
why providers only run strict uRPF on **single-homed** customer links, and use feasible-path uRPF,
EFP-uRPF, or automated prefix-based ACLs on multihomed customer links.

## Volumetric DDoS: why your own firewall cannot save you

A **volumetric DDoS attack** does not exploit a software bug; it simply sends more traffic than
your access link can carry. If you buy a 1 Gbit/s circuit from your upstream and a botnet sends
20 Gbit/s toward your server `203.0.113.130`, your upstream's router tries to push 20 Gbit/s into
a 1 Gbit/s pipe and drops 95% of all packets — attack and legitimate customers alike.

Installing a drop ACL on your own border router does nothing, because the link is already
saturated *before* packets reach you. To save your link and your other servers, the attack must be
dropped **upstream**, at your provider's border (or further out).

## Destination-based RTBH (RFC 5635 and RFC 7999)

You cannot log in to your upstream provider's routers, but you already have a BGP session with
them. **Remotely Triggered Blackhole (RTBH)** filtering uses BGP to signal your upstream to drop
all traffic headed for one attacked host address (`/32` in IPv4, `/128` in IPv6).

The mechanism has four steps:

1. **Trigger:** you announce the single attacked address (`203.0.113.130/32`) to your upstream,
   tagged with the well-known **BLACKHOLE** BGP community **`65535:666`** (RFC 7999 §5).
2. **Validation at upstream:** the upstream's inbound policy verifies that `203.0.113.130/32` lies
   inside the `/24` you are authorised to announce (so one customer can never blackhole another
   customer's IP!).
3. **Discard rewrite:** the upstream's route-map rewrites the route's `NEXT_HOP` to a pre-agreed
   discard address (such as `192.0.0.66`), which every router in the upstream's backbone routes to
   `blackhole` (`Null0`). Because `/32` beats `/24` by longest-prefix match, all traffic to
   `203.0.113.130` is discarded at the upstream's edge in hardware.
4. **Scope control:** the upstream attaches **`NO_EXPORT`** (`65535:65281`) or **`NO_ADVERTISE`**
   (`65535:65282`) so the `/32` blackhole route stays inside the upstream's AS and never leaks
   into the global routing table (RFC 7999 §3.2). (You must *not* attach `NO_EXPORT` yourself
   before sending over eBGP, or your own router will refuse to advertise the route to your
   upstream!)

```mermaid
sequenceDiagram
  participant E as Your edge (AS 65001)
  participant U as Upstream (AS 65002)
  participant I as Internet / Botnet
  E->>U: BGP UPDATE 203.0.113.130/32 + BLACKHOLE (65535:666)
  Note over U: Rewrite NEXT_HOP -> discard (blackhole), add NO_EXPORT
  I->>U: 20 Gbit/s flood to 203.0.113.130
  Note over U: Dropped at upstream border!
  I->>U: Real user traffic to 203.0.113.10
  U->>E: Delivered cleanly over uncongested link
```

**The trade-off:** destination RTBH drops *every* packet to `203.0.113.130` — both the flood and
legitimate users. You sacrifice one server to keep your link and all your other servers online.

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
attacker's packets on ingress — before they ever cross your link — while legitimate customers keep
reaching your web shop. Without loose uRPF, the blackhole route would only drop *replies* going
back to the attacker, leaving the inbound flood untouched.

## Surgical filtering: BGP FlowSpec (RFC 8955)

Destination RTBH drops all traffic to one IP; source RTBH fails when an attack uses thousands of
spoofed sources. **BGP FlowSpec** (RFC 8955) lets a controller or customer distribute fine-grained
firewall rules over BGP using a dedicated address family (Address Family Identifier (AFI) `1` or
`2`, Subsequent Address Family Identifier (SAFI) `133`).

Instead of matching only a destination prefix, a FlowSpec **Network Layer Reachability Information
(NLRI)** carries up to 12 match components: destination prefix, source prefix, IP protocol,
source/destination ports, ICMP type/code, TCP flags, packet length, Differentiated Services Code
Point (DSCP), and fragment flags. A BGP extended community carries the action — such as
`traffic-rate 0` (drop), rate-limit to a specific bit rate, or redirect to a scrubbing Virtual
Routing and Forwarding (VRF) instance (RFC 8955 §7).

```figure
type: header
title: BGP FlowSpec NLRI (RFC 8955 §4), drop UDP from port 53 to 203.0.113.10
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
title: Traffic-rate action, an Extended Community carried with the rule (RFC 8955 §7.3)
fields:
  - {name: Type, bits: 8, value: "0x80", about: "Transitive experimental community"}
  - {name: Sub-Type, bits: 8, value: "0x06", about: "0x06 means traffic-rate"}
  - {name: Local Administrator, short: AS, bits: 16, about: "AS number of the router that set it"}
  - {name: Rate, bits: 32, value: 0, highlight: true, about: "Bytes per second as a floating-point number; 0 drops everything"}
```

For a DNS amplification attack against `203.0.113.10`, a single FlowSpec rule says *"drop UDP
source port 53 destined for `203.0.113.10/32`"* — discarding the flood in hardware at the upstream
while keeping HTTP Secure (HTTPS) (TCP port 443) to the exact same server completely online.

## What goes wrong and how you'd see it

- **Strict uRPF silently dropping customer traffic:** a multihomed customer opens a new prefix
  announced primarily to its other provider; packets arrive on your interface and vanish with no
  ICMP error, while your router's reverse-path drop counter climbs.
- **Missing link-subnet permit in a BCP 38 ACL:** attaching an ingress ACL that permits only the
  customer's `/24` drops the customer's BGP keepalives from `10.0.1.1`, tearing down the BGP
  session when the hold timer expires.
- **RTBH community stripped in transit:** forgetting to enable sending standard communities on the
  eBGP session (or accidentally attaching `NO_EXPORT` on the sender side) means the `/32` either
  never reaches the upstream or arrives without `65535:666` and is ignored.
- **Over-permissive upstream RTBH filter:** if an upstream accepts `/32` BLACKHOLE routes without
  verifying the customer owns the covering prefix, a misconfigured or malicious customer can
  blackhole any IP address on the Internet.

## Check your understanding

1. A router has a default route (`0.0.0.0/0`) in its FIB and runs **loose uRPF** on its
   customer-facing interface. Which spoofed source addresses will loose uRPF drop?

   <details class="deeper"><summary>Answer</summary>

   **None** (except addresses explicitly pointed to a blackhole/null route). Because `0.0.0.0/0`
   matches every IPv4 address, every source has a route in the FIB (RFC 3704 §2.5).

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

4. An attacker launches a DNS amplification flood (UDP source port 53) from 10,000 spoofed source
   IPs against your e-commerce web server (`203.0.113.10`, serving HTTPS on TCP port 443). Compare
   destination RTBH, source RTBH, and FlowSpec for this attack.

   <details class="deeper"><summary>Answer</summary>

   **Destination RTBH** stops the flood but takes the web server completely offline. **Source
   RTBH** cannot keep up with 10,000 changing spoofed sources. **FlowSpec** drops only UDP source
   port 53 to `203.0.113.10/32`, stopping the flood while keeping HTTPS (TCP 443) online.

   </details>

## Where you'll see this

- `inet-anti-spoofing`: launch a spoofed reflection ping, block it with BCP 38 ACLs, break a
  multihomed customer with strict uRPF, and fix it with feasible-path-style filtering.
- `inet-ddos-rtbh`: trigger destination RTBH with `65535:666`, stop an attacker with source RTBH
  and loose uRPF, and compare with FlowSpec.
- `inet-troubleshooting-2`: diagnose a multihomed customer broken by strict uRPF and a blackhole
  community that fails to drop an attack.
