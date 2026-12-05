# IPv6 addressing, neighbor discovery and path MTU

Internet Protocol version 6 (IPv6) is not just IPv4 with longer addresses. Its designers removed broadcast traffic, replaced the Address Resolution Protocol (ARP) with a targeted multicast protocol, let hosts configure themselves directly from routers, simplified the header to a fixed 40 bytes, and forbade routers from fragmenting packets in transit. This lesson unpacks how IPv6 addressing, Neighbor Discovery (ND), Stateless Address Autoconfiguration (SLAAC), extension headers, and Path MTU Discovery (PMTUD) work before you build and break them in the next two labs.

## IPv6 addresses and scopes

An IPv6 address is 128 bits long, written as eight 16-bit groups in hexadecimal separated by colons. Two compression rules keep it readable (Request for Comments (RFC) 5952): drop leading zeros inside each group, and replace a single longest run of all-zero groups with `::`. Thus `2001:0db8:0000:0001:0000:0000:0000:0010` shortens to `2001:db8:0:1::10`. On Ethernet Local Area Networks (LANs), the prefix is almost always `/64`: 64 bits identify the network and 64 bits form the **interface identifier**. Router-to-router point-to-point links commonly use `/127` (RFC 6164) to hold just two addresses and prevent neighbor-cache exhaustion attacks.

Unlike IPv4, where an interface usually has one address, every IPv6 interface holds **several** addresses at once, each with a defined scope (RFC 4291):

| Type | Prefix | Scope | Purpose |
|---|---|---|---|
| **Link-local** | `fe80::/10` | One link only; never forwarded by routers | Auto-generated the moment IPv6 is enabled; used for ND, default gateways, and routing protocol adjacencies |
| **Global Unicast** | `2000::/3` (docs: `2001:db8::/32`) | Routable across networks | End-to-end host and router communication |
| **Multicast** | `ff00::/8` | Link-local (`ff02::/16`) or wider | Replaces IPv4 broadcast; only subscribed interfaces process frames |

Every IPv6 interface builds a link-local address at boot. Traditionally, it uses **modified EUI-64** (RFC 4291 Appendix A): split the 48-bit Media Access Control (MAC) address in half, insert `ff:fe` in the middle, and invert the 7th bit (the universal/local bit). For example, MAC `aa:c1:ab:94:14:f6` becomes `fe80::a8c1:abff:fe94:14f6` (`0xaa` = `10101010` flips bit 7 to `10101000` = `0xa8`). Because embedding a hardware MAC lets trackers follow a laptop across networks, modern operating systems instead generate stable opaque identifiers (RFC 7217) or rotating temporary addresses (RFC 8981).

## Neighbor Discovery: replacing ARP without broadcast

In IPv4, ARP broadcasts "who has `192.168.1.1`?" to `ff:ff:ff:ff:ff:ff`, forcing every host on the LAN to wake its processor and inspect the frame. IPv6 eliminates broadcast completely. **Neighbor Discovery (ND)** (RFC 4861) runs inside Internet Control Message Protocol version 6 (ICMPv6, Next Header `58`) using four core message types—all sent with `Hop Limit = 255` so off-link spoofers are dropped:

| ICMPv6 Type | Name | Destination | Job |
|---|---|---|---|
| `133` | **Router Solicitation (RS)** | `ff02::2` (all routers on link) | Host asks at boot: "any routers on this LAN?" |
| `134` | **Router Advertisement (RA)** | `ff02::1` (all nodes) or unicast to requester | Router announces prefix, lifetimes, MTU, and flags |
| `135` | **Neighbor Solicitation (NS)** | Solicited-node multicast (`ff02::1:ffxx:xxxx`) or unicast | "Who has this IPv6 address?" / Duplicate Address Detection (DAD) / reachability probe |
| `136` | **Neighbor Advertisement (NA)** | Unicast to requester (or `ff02::1`) | "I own this address, here is my MAC" (carries `R` router, `S` solicited, `O` override flags) |

### Solicited-node multicast

Instead of shouting to everyone, an NS goes to the target's **solicited-node multicast address**: the fixed 104-bit prefix `ff02::1:ff00:0/104` concatenated with the **last 24 bits** of the target unicast address (RFC 4291 §2.7.1). On Ethernet, IPv6 multicast `ff02::1:ffXX:YYYY` maps to MAC `33:33:ff:XX:YY:YY`.

Worked example: to resolve `2001:db8:0:1::1`, take its last 24 bits (`00:00:01`). The solicited-node IPv6 address is `ff02::1:ff00:1`, and the Ethernet destination MAC is `33:33:ff:00:00:01`. Every interface automatically joins the solicited-node group for each of its own addresses, and Network Interface Card (NIC) hardware filters out all other multicast groups. Only the target (and the tiny chance of a 1-in-16-million 24-bit collision) ever wakes its processor.

### Neighbor Unreachability Detection (NUD)

ARP caches expire blindly on a timer; if a neighbor vanishes, IPv4 keeps sending frames into a dead MAC until the timer runs out. ND tracks active reachability using a five-state **Neighbor Unreachability Detection (NUD)** state machine (RFC 4861 §7.3):

```mermaid
stateDiagram-v2
  [*] --> INCOMPLETE: Packet needs MAC, send multicast NS
  INCOMPLETE --> REACHABLE: Receive solicited NA
  REACHABLE --> STALE: ReachableTime expires (~30s)
  STALE --> DELAY: Upper layer sends traffic
  DELAY --> PROBE: Delay timer expires (5s), send unicast NS
  PROBE --> REACHABLE: Receive NA
  PROBE --> [*]: Max probes fail, delete entry
```

A `STALE` entry still forwards packets immediately, then silently confirms liveness in the background with a unicast NS (`DELAY → PROBE`). If no NA comes back, the entry is deleted so the host or router stops blackholing traffic.

## SLAAC, DAD, and DHCPv6

With **Stateless Address Autoconfiguration (SLAAC)** (RFC 4862), hosts build global addresses with no central server. When a host's link comes up, it sends an RS to `ff02::2`. Each router answers with an RA from its **link-local** address carrying a Prefix Information Option (for example `2001:db8:2::/64` with the **A** Autonomous flag set, plus Preferred and Valid lifetimes) and a **Router Lifetime** (typically 1,800 seconds).

The host appends its 64-bit interface identifier to the advertised `/64` prefix and installs the router's link-local address as its default gateway. Using a link-local gateway means renumbering global prefixes never breaks the host's default route.

Before assigning *any* unicast address—even its own link-local address—the host marks it **tentative** and runs **Duplicate Address Detection (DAD)** (RFC 4862 §5.4). It sends an NS for the tentative address with source IP `::` (the unspecified address) to the solicited-node multicast group and waits roughly one second. If any node answers with an NA, the host marks the address `dadfailed` and refuses to use it, preventing accidental address theft.

```mermaid
sequenceDiagram
  participant H as New Host
  participant R as Router
  H->>R: RS to ff02::2 ("any routers?")
  R->>H: RA from fe80::... (prefix 2001:db8:2::/64, A=1)
  Note over H: Build 2001:db8:2::10 (tentative)
  H->>R: NS from :: to ff02::1:ff00:10 (DAD)
  Note over H: No NA after ~1s → address becomes usable
```

When an organization needs central address logging or extra options, two flags in the RA coordinate with **Dynamic Host Configuration Protocol version 6 (DHCPv6)** (RFC 8415):

- **A = 1, M = 0, O = 0:** pure SLAAC (address and gateway from RA; Domain Name System (DNS) servers can also ride in the RA via RFC 8106).
- **A = 1, M = 0, O = 1 (Other):** stateless DHCPv6—host builds its address via SLAAC and asks DHCPv6 only for options.
- **M = 1 (Managed):** stateful DHCPv6—host requests its IPv6 address from a DHCPv6 server. Even with `M = 1`, the default gateway *still* comes exclusively from the RA, because DHCPv6 defines no default-gateway option.

## The IPv6 header chain and source-only fragmentation

IPv4 headers vary from 20 to 60 bytes because optional fields sit inside the main header, forcing routers to parse variable offsets and punt option-bearing packets to a slow path. IPv6 fixes the base header at **40 bytes** (RFC 8200 §3):

```figure
type: header
title: IPv6 base header (RFC 8200 §3), 40 bytes
fields:
  - {name: Version, bits: 4, value: 6, about: "IP version number"}
  - {name: Traffic Class, short: Traffic Cls, bits: 8, about: "Priority and congestion bits (DSCP and ECN)"}
  - {name: Flow Label, bits: 20, about: "Lets routers keep one flow's packets on the same path"}
  - {name: Payload Length, short: Payload Len, bits: 16, about: "Bytes after this 40-byte header, extension headers included"}
  - {name: Next Header, bits: 8, highlight: true, about: "What follows: an extension header or the upper-layer protocol"}
  - {name: Hop Limit, short: Hop Lim, bits: 8, about: "Each router subtracts 1; at 0 the packet is dropped"}
  - {name: Source Address, bits: 128, about: "Sender's IPv6 address"}
  - {name: Destination Address, bits: 128, about: "Receiver's IPv6 address"}
```

Optional features move into **extension headers** chained after the base header. Each header carries an 8-bit **Next Header** field identifying the header or transport protocol that follows: `0` for Hop-by-Hop Options (the only extension header intermediate routers must inspect), `43` for Routing (used by Segment Routing over IPv6), `44` for Fragment, `60` for Destination Options, and `6` (Transmission Control Protocol (TCP)), `17` (User Datagram Protocol (UDP)), or `58` (ICMPv6) for the payload. Transit routers read only the 40-byte base header and forward at full speed.

### Why routers never fragment in IPv6

In IPv4, a router facing a link with a smaller Maximum Transmission Unit (MTU) can slice a packet into fragments on the fly. In-network fragmentation burns router processing, breaks hardware load-balancing (only fragment 0 carries TCP/UDP ports), and turns one dropped fragment into a lost entire packet.

IPv6 forbids routers from fragmenting (RFC 8200 §5). **Only the original sender fragments**, inserting an 8-byte **Fragment extension header** (`Next Header = 44`, RFC 8200 §4.5):

```figure
type: header
title: IPv6 Fragment extension header (RFC 8200 §4.5), 8 bytes
fields:
  - {name: Next Header, bits: 8, about: "What follows the fragment header (for example 6 TCP, 17 UDP, 58 ICMPv6)"}
  - {name: Reserved, bits: 8, about: "Must be 0"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, highlight: true, about: "Where this fragment's data starts in the original packet, in 8-byte units"}
  - {name: Res, bits: 2, about: "Reserved, must be 0"}
  - {name: M, bits: 1, highlight: true, about: "More Fragments: 1 on every fragment except the last"}
  - {name: Identification, short: ID, bits: 32, about: "Same value on every fragment of one packet; chosen by the sender"}
```

Every fragment carries the same 32-bit **Identification** (linking pieces of one packet), a 13-bit **Fragment Offset** (in 8-byte units), and an **M (More Fragments)** flag (`1` on all fragments except the last).

## Path MTU Discovery and ICMPv6 filtering

If a router cannot fragment an oversized packet, how does the sender learn that a link mid-path has a smaller MTU (such as 1,400 bytes across a tunnel)? Through **Path MTU Discovery (PMTUD)** (RFC 8201):

1. The sender starts with its local interface MTU (typically 1,500 bytes).
2. When a packet exceeds a downstream router's egress MTU, the router drops the packet and returns an **ICMPv6 Packet Too Big** message (Type `2`, Code `0`, RFC 4443 §3.2) carrying the 32-bit MTU of the narrow link (for example `1400`).
3. The sender caches a temporary route exception (`mtu 1400`) for that destination (10 minutes by default on Linux). TCP shrinks its segment size to fit without fragmentation; UDP and ICMPv6 fragment at the source.

To prevent PMTUD from shrinking infinitely—or an attacker from forging tiny MTUs—RFC 8200 §5 mandates a **1,280-byte minimum MTU** on every IPv6 link. Any link layer narrower than 1,280 bytes must fragment and reassemble invisibly below IPv6.

### What goes wrong: PMTUD black holes and rogue RAs

- **PMTUD black hole:** a firewall configured to "block all ICMP" drops ICMPv6 Type `2` (Packet Too Big). Small packets (pings, TCP handshakes, short web pages) succeed, while large file transfers stall silently after the first full-size segment is dropped. RFC 4890 §4.3 states that firewalls MUST permit ICMPv6 error messages: Type `1` (Destination Unreachable), Type `2` (Packet Too Big), Type `3` (Time Exceeded), and Type `4` (Parameter Problem), plus ND messages on local links.
- **Rogue Router Advertisements:** because hosts trust any RA on the LAN, a misconfigured or malicious host sending RAs can hijack the default gateway for the entire subnet. Access switches block this with **RA Guard** (RFC 6105).
- **Neighbor-cache exhaustion:** scanning a `/64` (2⁶⁴ addresses) can flood a router's ND table with `INCOMPLETE` entries if unmitigated; using `/127` on point-to-point router links eliminates the attack surface there.

## Check your understanding

1. What is the solicited-node multicast address—and Ethernet multicast MAC—for `2001:db8:2::10`?

   <details class="deeper"><summary>Answer</summary>

   Take the last 24 bits of `2001:db8:2::10` (`00:00:10`) and append them to `ff02::1:ff00:0/104`: `ff02::1:ff00:10`. The Ethernet MAC is `33:33:ff:00:00:10`.

   </details>

2. A network sets the `M` (Managed) flag to `1` in its Router Advertisements so DHCPv6 assigns every host's IPv6 address. Where do hosts still learn their default gateway?

   <details class="deeper"><summary>Answer</summary>

   From the Router Advertisement's source link-local address (`fe80::...`). DHCPv6 has no default-gateway option.

   </details>

3. A web page loads instantly over IPv6, pings succeed, and Secure Shell (SSH) connects, yet downloading a 200 kB file hangs at zero bytes. What is the first thing to check?

   <details class="deeper"><summary>Answer</summary>

   A PMTUD black hole: a link along the path has an MTU smaller than 1,500 bytes, and a firewall is dropping ICMPv6 Type 2 (Packet Too Big) messages before they reach the server.

   </details>

4. Why must a host send its DAD Neighbor Solicitation from source address `::`?

   <details class="deeper"><summary>Answer</summary>

   The new address is still tentative—it might already belong to another host on the link. Sending from `::` (the unspecified address) avoids poisoning other hosts' neighbor caches if a collision exists.

   </details>

## Where you'll see this

- `routing-ipv6-nd`: link-local EUI-64, solicited-node NS/NA, NUD states, SLAAC with FRR and SR Linux, DAD, and M/O flags.
- `routing-ipv6-mtu`: the IPv6 header chain, Fragment headers, 1,280-byte floor, PMTUD black holes, and RFC 4890 ICMPv6 filtering.
- `routing-tunnels`: how tunnel encapsulation shrinks path MTU and triggers PMTUD.
- `routing-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
