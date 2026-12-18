# IPv6 addressing, neighbor discovery and path MTU

Internet Protocol version 6 (IPv6) is not just IPv4 with longer addresses. Its designers changed five things:

- They removed broadcast traffic.
- They replaced the Address Resolution Protocol (ARP) with a targeted multicast protocol.
- They let hosts configure themselves directly from what routers announce.
- They fixed the header at 40 bytes.
- They forbade routers from fragmenting packets in transit.

This lesson explains each piece: IPv6 addressing, Neighbor Discovery (ND), Stateless Address Autoconfiguration (SLAAC), extension headers, and Path MTU Discovery (PMTUD). PMTUD finds the smallest Maximum Transmission Unit (MTU), the biggest packet a link carries, along a path. In the next two labs you build and break all of them.

## IPv6 addresses and scopes

An IPv6 address is 128 bits long. It is written as eight 16-bit groups in hexadecimal, separated by colons. Two compression rules keep it readable (Request for Comments (RFC) 5952):

1. Drop leading zeros inside each group.
2. Replace the single longest run of all-zero groups with `::`.

So `2001:0db8:0000:0001:0000:0000:0000:0010` shortens to `2001:db8:0:1::10`.

On Ethernet Local Area Networks (LANs), the prefix is almost always `/64`. The first 64 bits identify the network, and the last 64 bits are the **interface identifier**, which names the host. Point-to-point links between two routers commonly use `/127` (RFC 6164). That holds just two addresses, and it prevents neighbor-cache exhaustion attacks (see "What goes wrong" below).

Unlike IPv4, where an interface usually has one address, every IPv6 interface holds **several** addresses at once, each with a defined scope (RFC 4291):

| Type | Prefix | Scope | Purpose |
|---|---|---|---|
| **Link-local** | `fe80::/10` | One link only; never forwarded by routers | Auto-generated the moment IPv6 is enabled; used for ND, default gateways, and routing protocol adjacencies |
| **Global Unicast** | `2000::/3` (docs: `2001:db8::/32`) | Routable across networks | End-to-end host and router communication |
| **Multicast** | `ff00::/8` | Link-local (`ff02::/16`) or wider | Replaces IPv4 broadcast; only subscribed interfaces process frames |

Every IPv6 interface builds a link-local address at boot. Traditionally, it builds the interface identifier with **modified EUI-64**, named after the 64-bit Extended Unique Identifier (RFC 4291 Appendix A). Three steps turn the 48-bit Media Access Control (MAC) address into 64 bits:

1. Split the MAC address in half.
2. Insert `ff:fe` in the middle.
3. Invert the 7th bit, the universal/local bit.

For example, MAC `aa:c1:ab:94:14:f6` becomes `fe80::a8c1:abff:fe94:14f6`. The first byte `0xaa` is `10101010`; flipping bit 7 gives `10101000`, which is `0xa8`.

A hardware MAC inside the address lets trackers follow a laptop across networks. So modern operating systems often generate stable opaque identifiers instead (RFC 7217), or rotating temporary addresses (RFC 8981).

One stage serves this lesson: h1 and h2 share a LAN with r1, and r2 sits one link further on.
First, scopes: the same ping to two kinds of address.

```show
title: A global address crosses routers, a link-local one never does
text: h1 has fe80::a on its LAN and 2001:db8:2::10 from SLAAC. r2's far side is 2001:db8:9::2.
simplifies: Addresses are shortened; ND is assumed done.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: "2001:db8:2::10"}
    h2: {at: [40, 230], kind: host}
    sw: {at: [230, 135], kind: switch}
    r1: {at: [430, 135], label: "fe80::1"}
    r2: {at: [640, 135], label: "2001:db8:9::2"}
  links: [h1-sw, h2-sw, sw-r1, {r1-r2: p2p link}]
simulate:
  - caption: h1 pings 2001:db8:9::2, a global unicast address. r1 routes it like any IPv4 packet, lowering the Hop Limit.
    send: [{path: [h1, sw, r1, r2], label: "dst 2001:db8:9::2", color: "#e8590c", pdu: {proto: IPv6 + ICMPv6 Echo, Source IP: "2001:db8:2::10", Destination IP: "2001:db8:9::2", Hop Limit: 64 then 63}, tag: [Destination IP]}]
  - caption: h1 pings r1's link-local address fe80::1. It's on h1's own link, so r1 answers.
    send: [{path: [h1, sw, r1], label: "dst fe80::1", color: "#2b8a3e"}]
  - caption: A packet whose destination is r2's link-local address is useless from h1's LAN. Link-local addresses only mean something on one link, and r1 never forwards them.
    send: [{path: [h1, sw, r1, r2], label: "dst fe80::2", color: "#c92a2a", drop: "link-local: not forwarded"}]
```

```quiz
question: "Why can routers use link-local fe80:: addresses as next hops and default gateways?"
choices:
  - text: "Every interface has one from the moment IPv6 starts, and a next hop is always on the same link anyway"
    correct: true
    why: "A next hop never needs to be reached across a router. Using link-local addresses also means renumbering global prefixes never breaks routes."
  - text: "Link-local addresses are routed faster"
    why: "They're never routed at all. Their value is being always present and stable on the link."
  - text: "Global addresses can't appear in routing tables"
    why: "They can and do, as prefixes. Next hops are often link-local by choice, not necessity."
```

<details class="deeper"><summary>Going deeper: every address and group a router interface really holds</summary>

Run `ip -6 addr` and `ip -6 maddr` on a Linux router and one IPv6 interface turns out to hold far more than the one address you configured. Taking an interface configured with `2001:db8:2::1/64`:

| What | Example | Why it's there |
|---|---|---|
| Link-local unicast | `fe80::a8c1:abff:fe94:14f6` | Created automatically; used for ND and as the next hop routing protocols advertise |
| Global unicast | `2001:db8:2::1` | Configured, or built by SLAAC on a host |
| Subnet-router anycast | `2001:db8:2::` | Every router on a subnet answers the all-zeros interface ID (RFC 4291 §2.6.1) |
| All-nodes multicast | `ff02::1` | Every IPv6 node joins it; unsolicited Router Advertisements (RAs) go here |
| All-routers multicast | `ff02::2` | Only routers join it; Router Solicitations (RSs) go here |
| Solicited-node multicast | `ff02::1:ff00:1`, `ff02::1:ff94:14f6` | One group per unicast address, so Neighbor Solicitation (NS) messages can find it |

A node tells the switches which multicast groups it has joined with **Multicast Listener Discovery (MLD)**, the IPv6 cousin of the Internet Group Management Protocol (IGMP) (RFC 3810). A switch that snoops MLD forwards each solicited-node message only to the port of the one host that joined that group; a switch that doesn't snoop floods it, and the network cards filter it instead.

Three more address ranges you'll meet: **Unique Local Addresses** `fc00::/7` (in practice `fd00::/8`, RFC 4193) are private addresses like IPv4's `10.0.0.0/8`; `::1` is the loopback; and `::ffff:0:0/96` represents IPv4 addresses inside IPv6 software. Why is a LAN always a `/64`? SLAAC builds a 64-bit interface identifier, so it only works on `/64` prefixes, and many other mechanisms assume that boundary (RFC 7421).

</details>

## Neighbor Discovery: replacing ARP without broadcast

In IPv4, ARP broadcasts "who has `192.168.1.1`?" to `ff:ff:ff:ff:ff:ff`. Every host on the LAN has to wake its processor and inspect the frame, even though only one host owns the address.

IPv6 has no broadcast at all. **ND** (RFC 4861) runs inside the Internet Control Message Protocol version 6 (ICMPv6, Next Header `58`). It uses four core message types. All are sent with `Hop Limit = 255`. Every router lowers the Hop Limit, so a receiver can drop anything that arrives lower: it must have come from off the link.

| ICMPv6 Type | Name | Destination | Job |
|---|---|---|---|
| `133` | **Router Solicitation (RS)** | `ff02::2` (all routers on link) | Host asks at boot: "any routers on this LAN?" |
| `134` | **Router Advertisement (RA)** | `ff02::1` (all nodes) or unicast to requester | Router announces prefix, lifetimes, MTU, and flags |
| `135` | **Neighbor Solicitation (NS)** | Solicited-node multicast (`ff02::1:ffxx:xxxx`) or unicast | "Who has this IPv6 address?" / Duplicate Address Detection (DAD) / reachability probe |
| `136` | **Neighbor Advertisement (NA)** | Unicast to requester (or `ff02::1`) | "I own this address, here is my MAC" (carries `R` router, `S` solicited, `O` override flags) |

### Solicited-node multicast

An NS doesn't shout to everyone. It goes to the target's **solicited-node multicast address**. That address is the fixed 104-bit prefix `ff02::1:ff00:0/104`, followed by the **last 24 bits** of the target's unicast address (RFC 4291 §2.7.1). On Ethernet, the IPv6 multicast address `ff02::1:ffXX:YYYY` maps to the MAC `33:33:ff:XX:YY:YY`.

A worked example. To resolve `2001:db8:0:1::1`, take its last 24 bits, `00:00:01`. The solicited-node IPv6 address is `ff02::1:ff00:1`, and the Ethernet destination MAC is `33:33:ff:00:00:01`.

Every interface automatically joins the solicited-node group for each of its own addresses. The Network Interface Card (NIC) hardware filters out every other multicast group. So only the target wakes its processor. The exception is another host whose address shares the same last 24 bits, a 1-in-16-million chance.

<details class="deeper"><summary>Going deeper: what an NS, NA and RA carry, field by field</summary>

Every ND message is an ICMPv6 message: 1 byte Type, 1 byte Code (always `0`), 2 bytes checksum, then a fixed part, then **options** in type-length-value form, each a multiple of 8 bytes (RFC 4861 §4).

**Neighbor Solicitation (type 135)**: 4 reserved bytes, then the 16-byte **Target Address**, the address being asked about. Option: **Source Link-Layer Address** (type 1, 8 bytes on Ethernet: type, length, 6-byte MAC), so the target can answer without asking back. A DAD probe leaves this option out, because its source is `::`.

**Neighbor Advertisement (type 136)**: three flags, then the 16-byte Target Address. Option: **Target Link-Layer Address** (type 2), the MAC being announced.

| Flag | Name | When set | Effect on the receiver |
|---|---|---|---|
| `R` | Router | The sender is a router | Hosts update their default router list if it clears |
| `S` | Solicited | The NA answers an NS | Only a solicited NA makes an entry `REACHABLE` |
| `O` | Override | The sender wants its MAC to replace a cached one | Without `O`, an existing entry's MAC isn't changed |

**Router Advertisement (type 134)**: a default **Cur Hop Limit** for hosts (often 64), the **M** and **O** flags, the **Router Lifetime** in seconds (0 means "don't use me as a default router"), and the **Reachable Time** and **Retrans Timer** hosts should use for Neighbor Unreachability Detection (NUD) (0 means "use your own"). Options follow: Source Link-Layer Address (type 1), **MTU** (type 5, tells hosts the link MTU), **Prefix Information** (type 3: prefix, length, `L` on-link and `A` autonomous flags, valid and preferred lifetimes), and **Recursive Domain Name System (DNS) Server** (type 25, RFC 8106).

**Timers.** RFC 4861 §6.2.1 has routers send unsolicited RAs at random intervals between `MinRtrAdvInterval` and `MaxRtrAdvInterval`, by default about 200 (a third of the maximum) and 600 seconds, and the default Router Lifetime is three times the maximum, 1,800 seconds. A host sends at most three RSs, four seconds apart (§10), so a host that comes up on a LAN with a slow router may wait minutes for an unsolicited RA if all three RSs are lost.

</details>

```show
title: A Neighbor Solicitation (NS) reaches only the target's network card
text: h1 needs the MAC for r1's 2001:db8:2::1.
simplifies: One switch that floods multicast, as most do without snooping. Interface IDs shortened.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: "2001:db8:2::10"}
    h2: {at: [40, 230], kind: host, label: "2001:db8:2::20"}
    sw: {at: [230, 135], kind: switch}
    r1: {at: [430, 135], label: "2001:db8:2::1"}
  links: [h1-sw, h2-sw, sw-r1]
simulate:
  - caption: The last 24 bits of 2001:db8:2::1 are 00:00:01, so h1's Neighbor Solicitation has destination address ff02::1:ff00:1 and destination MAC 33:33:ff:00:00:01.
    send: [{from: h1, to: sw, label: "NS for ::1", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Destination IP: "ff02::1:ff00:1", Dest MAC: "33:33:ff:00:00:01", Target: "2001:db8:2::1", Hop Limit: "255"}, tag: [Destination IP, Target]}]
  - caption: The switch floods it, but h2's network card is only listening for 33:33:ff:00:00:20 and throws it away in hardware. Only r1, which joined ff02::1:ff00:1 for its own address, takes it up.
    send:
      - {from: sw, to: r1, label: NS, color: "#1c7ed6"}
      - {from: sw, to: h2, label: NS, color: "#1c7ed6", drop: "NIC filter: not my group"}
  - caption: r1 answers with a unicast Neighbor Advertisement carrying its MAC, with the Router and Solicited flags set.
    send: [{path: [r1, sw, h1], label: NA, color: "#2b8a3e", pdu: {proto: ICMPv6 Neighbor Advertisement, Target: "2001:db8:2::1", Target MAC: r1's MAC, Flags: R S O, Hop Limit: "255"}, tag: [Target MAC, Flags]}]
```

### Neighbor Unreachability Detection

Classic ARP (RFC 826) only had an expiry timer. If a neighbor vanished, a sender kept sending frames into a dead MAC until the entry timed out. ND checks that neighbors are still reachable, with a five-state **Neighbor Unreachability Detection (NUD)** state machine (RFC 4861 §7.3):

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

A `STALE` entry is still used for packets straight away. In the background, the sender then quietly checks the neighbor is alive with a unicast NS (`DELAY → PROBE`). If no NA comes back, the entry is deleted, so the host or router stops sending traffic into a dead MAC.

The Linux kernel runs the same state machine for IPv4 ARP entries too. That is why `ip neigh` shows `REACHABLE` and `STALE` for both families.

```show
title: NUD notices that r1 has gone
text: h1's entry for r1 goes through the NUD states as traffic flows and then stops being answered.
simplifies: Timers compressed into steps. Real ReachableTime is about 30 seconds and the delay 5 seconds.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    sw: {at: [260, 135], kind: switch}
    r1: {at: [480, 135]}
  links: [h1-sw, sw-r1]
tables:
  "h1: neighbor entry for r1":
    columns: [state, why]
    rows: [[REACHABLE, "NA just received"]]
simulate:
  - caption: About 30 seconds pass with no confirmation. The entry becomes STALE, but h1 still uses it straight away.
    tables: {"h1: neighbor entry for r1": {set: [[STALE, "ReachableTime expired"]]}}
  - caption: h1 sends a packet using the stale entry, so it enters DELAY. r1 has crashed in the meantime.
    links: {sw:r1: down}
    send: [{path: [h1, sw, r1], label: data, color: "#e8590c", drop: "r1 down"}]
    tables: {"h1: neighbor entry for r1": {set: [[DELAY, "traffic sent, 5 s grace"]]}}
  - caption: No upper-layer confirmation arrives, so h1 enters PROBE and sends unicast NS probes with r1's MAC as the destination MAC.
    send: [{path: [h1, sw, r1], label: "unicast NS", color: "#1c7ed6", drop: "no answer"}]
    tables: {"h1: neighbor entry for r1": {set: [[PROBE, "unicast NS sent"]]}}
  - caption: After the maximum probes fail, h1 deletes the entry instead of sending into a dead MAC for ever, as an IPv4 ARP cache might.
    tables: {"h1: neighbor entry for r1": {del: [PROBE]}}
```

<details class="deeper"><summary>Going deeper: the NUD timers, and what "reachable" really means</summary>

RFC 4861 §10 fixes the default constants that drive the state machine:

| Constant | Default | Used for |
|---|---|---|
| `REACHABLE_TIME` | 30 s, randomised to 15–45 s per entry | How long `REACHABLE` lasts without confirmation |
| `DELAY_FIRST_PROBE_TIME` | 5 s | How long `DELAY` waits for upper-layer confirmation |
| `RETRANS_TIMER` | 1 s | Gap between NS retransmissions |
| `MAX_MULTICAST_SOLICIT` | 3 | Multicast NSs in `INCOMPLETE` before giving up |
| `MAX_UNICAST_SOLICIT` | 3 | Unicast NSs in `PROBE` before deleting the entry |

The randomisation stops every entry on a LAN expiring in the same second. A router can override the reachable time and retransmit timer for a whole LAN through the fields in its RA.

"Reachable" has a precise meaning: forward-path confirmation that the neighbor received recent traffic. Two things count (§7.3.1): a *solicited* NA (an unsolicited one only makes the entry `STALE`), or a hint from an upper layer, such as a new Transmission Control Protocol (TCP) acknowledgement, which proves packets got through. That's why a busy TCP flow keeps an entry `REACHABLE` without any extra ND traffic, while a one-way User Datagram Protocol (UDP) stream causes periodic `DELAY` and `PROBE` cycles you can see in a capture.

</details>

```quiz
question: "h2 is on the same LAN when h1 resolves 2001:db8:2::1. Does h2's processor have to look at the Neighbor Solicitation?"
choices:
  - text: "No: its destination is the solicited-node group for ...:00:01, and h2's network card filters that multicast MAC out in hardware"
    correct: true
    why: "Each host only joins the groups for its own addresses. Unlike an ARP broadcast, the NS wakes only the target."
  - text: "Yes: every Neighbor Discovery message has destination ff02::1, all nodes"
    why: "Only some messages, like unsolicited RAs, go to ff02::1. Solicitations target one solicited-node group."
  - text: "Yes, but h2 ignores it after reading the target"
    why: "That's how ARP works. The point of solicited-node multicast is that h2's card never passes it up."
```

```quiz
question: "An entry is STALE and h1 has a packet for that neighbor. What happens?"
choices:
  - text: "The packet is sent at once, and the entry moves to DELAY to confirm reachability in the background"
    correct: true
    why: "STALE doesn't block traffic. NUD checks quietly afterwards and only deletes the entry if probes go unanswered."
  - text: "h1 waits for a new multicast NS to be answered first"
    why: "That would add delay to every stale entry. NUD sends first and confirms afterwards with unicast probes."
  - text: "The packet is dropped until the entry is REACHABLE again"
    why: "STALE entries are still usable; that's the difference from INCOMPLETE."
```

## SLAAC, DAD, and DHCPv6

With **SLAAC** (RFC 4862), hosts build their own global addresses, with no central server.

1. When a host's link comes up, it sends an RS to `ff02::2`.
2. Each router answers with an RA, sent from the router's **link-local** address. The RA carries a Prefix Information Option: for example `2001:db8:2::/64` with the **A** (Autonomous) flag set, plus Preferred and Valid lifetimes. It also carries a **Router Lifetime**, typically 1,800 seconds.
3. The host appends its 64-bit interface identifier to the advertised `/64` prefix.
4. It installs the router's link-local address as its default gateway.

Why a link-local gateway? Global prefixes can be renumbered, but the link-local address stays, so renumbering never breaks the host's default route.

Before the host uses *any* unicast address, even its own link-local one, it marks the address **tentative** and runs DAD (RFC 4862 §5.4). It sends an NS for the tentative address to the solicited-node multicast group. The source IP is `::`, the unspecified address. Then it waits roughly one second. If any node answers with an NA, the address is taken: the host marks it `dadfailed` and refuses to use it. That prevents two hosts accidentally using one address.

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

```show
title: SLAAC builds an address, and DAD catches a duplicate
text: h1 joins the LAN; h2 already uses 2001:db8:2::20.
simplifies: Interface IDs are short numbers instead of 64-bit values; timers compressed.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: new host}
    h2: {at: [40, 230], kind: host, label: "2001:db8:2::20"}
    sw: {at: [230, 135], kind: switch}
    r1: {at: [430, 135], label: "fe80::1"}
  links: [h1-sw, h2-sw, sw-r1]
tables:
  "h1: addresses":
    columns: [address, state]
    rows: [["fe80::a", preferred]]
simulate:
  - caption: h1 sends a Router Solicitation with destination ff02::2, and r1 answers with source address fe80::1, the prefix and the A flag.
    send:
      - {path: [h1, sw, r1], label: RS, color: "#1c7ed6", pdu: {proto: ICMPv6 Router Solicitation, Destination IP: "ff02::2", Type: "133"}}
      - {path: [r1, sw, h1], label: RA, color: "#2b8a3e", at: 1.2, pdu: {proto: ICMPv6 Router Advertisement, Source IP: "fe80::1", Prefix: "2001:db8:2::/64", Flags: "A=1 M=0 O=0", Router life: 1800 s}, tag: [Prefix, Flags]}
  - caption: h1 appends its interface ID and gets 2001:db8:2::10, marked tentative. It installs fe80::1 as its default gateway.
    tables: {"h1: addresses": {set: [["2001:db8:2::10", tentative]]}}
  - caption: For DAD, h1 sends an NS for its own tentative address, with the unspecified address (two colons) as its source. Nobody answers within about a second, so the address becomes usable.
    send: [{path: [h1, sw, r1], label: "DAD NS", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Source IP: "::", Destination IP: "ff02::1:ff00:10", Target: "2001:db8:2::10"}, tag: [Source IP, Target]}]
    tables: {"h1: addresses": {set: [["2001:db8:2::10", preferred]]}}
  - caption: "What if h1 had picked ::20? h2 already owns it, so h2 answers the DAD probe with an NA, and h1 marks the address dadfailed and never uses it."
    send: [{path: [h2, sw, h1], label: "NA: ::20 is mine", color: "#c92a2a"}]
    tables: {"h1: addresses": {set: [["2001:db8:2::20", dadfailed]]}}
```

```quiz
question: "An RA has A = 1, M = 0, O = 1. How does a host get its address, and its DNS servers?"
choices:
  - text: "Address by SLAAC from the RA's prefix; DNS servers and other options from stateless DHCPv6"
    correct: true
    why: "O = 1 means 'other information is in DHCPv6'. M = 0 means the address itself isn't."
  - text: "Both from a stateful DHCPv6 server"
    why: "That's M = 1. With M = 0 no DHCPv6 address is handed out."
  - text: "Address and default gateway both from DHCPv6"
    why: "DHCPv6 has no default-gateway option at all. The gateway always comes from the RA."
```

<details class="deeper"><summary>Going deeper: lifetimes, deprecated addresses and the two-hour rule</summary>

Every SLAAC address carries two clocks, both from the RA's Prefix Information option (RFC 4862 §5.5.3):

- The **preferred lifetime**. While it runs, the address is *preferred*: new connections may use it.
- The **valid lifetime**, at least as long. After the preferred lifetime ends the address is **deprecated**: existing connections keep it, new ones pick another address. When the valid lifetime ends, the address is removed.

Each new RA resets the clocks, so on a healthy LAN they never run out. Renumbering uses them deliberately: advertise the old prefix with preferred lifetime 0 and the new prefix normally, and hosts move new connections to the new prefix without breaking old ones.

An attacker on the LAN could try the reverse: send a forged RA with valid lifetime 0 to wipe everyone's address. RFC 4862 blocks that with the **two-hour rule**: an unauthenticated RA can shorten an address's remaining valid lifetime to no less than two hours. A rogue RA can still add a bogus prefix or a bogus default router, which is why RA Guard exists.

`ip -6 addr` on Linux shows both clocks as `valid_lft` and `preferred_lft`, and flags addresses `tentative` during DAD, `deprecated` after the preferred lifetime, and `dadfailed` after a collision.

</details>

## The IPv6 header chain and source-only fragmentation

An IPv4 header can be anywhere from 20 to 60 bytes, because optional fields sit inside the main header. Routers have to parse variable offsets, and they hand packets with options to a slow path. IPv6 fixes the base header at **40 bytes** (RFC 8200 §3):

```figure
type: header
title: IPv6 base header, 40 bytes
note: "Layout from RFC 8200 §3."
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

Optional features move into **extension headers**, chained after the base header. Each header carries an 8-bit **Next Header** field that says what follows it: another extension header, or the payload's protocol.

| Next Header | What follows |
|---|---|
| `0` | Hop-by-Hop Options: the only extension header meant for routers along the path, and RFC 8200 §4 lets them skip it unless configured to read it |
| `43` | Routing, used by Segment Routing over IPv6 |
| `44` | Fragment |
| `60` | Destination Options |
| `6`, `17`, `58` | The payload: Transmission Control Protocol (TCP), User Datagram Protocol (UDP) or ICMPv6 |

Transit routers read only the 40-byte base header, so they forward at full speed.

### Why routers never fragment in IPv6

In IPv4, a router facing a link with a smaller MTU can slice a packet into fragments on the fly. Fragmenting inside the network has three costs:

- It burns router processing.
- It breaks hardware load-balancing, because only the first fragment carries the TCP or UDP ports.
- One dropped fragment means the whole packet is lost.

IPv6 forbids routers from fragmenting (RFC 8200 §5). **Only the original sender fragments.** It inserts an 8-byte **Fragment extension header** (`Next Header = 44`, RFC 8200 §4.5):

```figure
type: header
title: IPv6 Fragment extension header, 8 bytes
note: "Layout from RFC 8200 §4.5."
fields:
  - {name: Next Header, bits: 8, about: "What follows the fragment header (for example 6 TCP, 17 UDP, 58 ICMPv6)"}
  - {name: Reserved, bits: 8, about: "Must be 0"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, highlight: true, about: "Where this fragment's data starts in the original packet, in 8-byte units"}
  - {name: Res, bits: 2, about: "Reserved, must be 0"}
  - {name: M, bits: 1, highlight: true, about: "More Fragments: 1 on every fragment except the last"}
  - {name: Identification, short: ID, bits: 32, about: "Same value on every fragment of one packet; chosen by the sender"}
```

Every fragment carries three things the destination needs to rebuild the packet:

- the same 32-bit **Identification**, which links the pieces of one packet;
- a 13-bit **Fragment Offset**, in 8-byte units;
- an **M (More Fragments)** flag, `1` on every fragment except the last.

```show
title: The source fragments, routers just forward
text: h1 sends a 3,000-byte UDP datagram on a 1,500-byte path.
simplifies: Fragment sizes rounded; only the first two fragments drawn.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    r1: {at: [300, 135]}
    r2: {at: [560, 135]}
  links: [h1-r1, r1-r2]
simulate:
  - caption: h1 splits the datagram itself, adding an 8-byte Fragment header (Next Header 44) to each piece. Both carry the same Identification.
    send:
      - {path: [h1, r1, r2], label: "fragment 1", color: "#e8590c", pdu: {proto: IPv6 Fragment header, Next Header: "44 then 17", Identification: "0x1a2b", Offset: "0", M flag: "1"}, tag: [Identification, Offset, M flag]}
      - {path: [h1, r1, r2], label: "fragment 2", color: "#c2255c", at: 0.5, pdu: {proto: IPv6 Fragment header, Identification: "0x1a2b", Offset: "181 (×8 bytes)", M flag: "0"}, tag: [Offset, M flag]}
  - caption: r1 reads only the 40-byte base header and forwards each fragment at full speed. It never fragments and never reassembles; only the destination puts the pieces back together.
```

```quiz
question: "Which device may fragment an IPv6 packet?"
choices:
  - text: "Only the original sender, using a Fragment extension header"
    correct: true
    why: "RFC 8200 forbids routers from fragmenting. A router facing a smaller MTU drops the packet and sends Packet Too Big."
  - text: "Any router whose egress MTU is too small"
    why: "That's IPv4 behaviour. IPv6 routers never fragment."
  - text: "Only the last router before the destination"
    why: "No router fragments in IPv6, last or otherwise."
```

<details class="deeper"><summary>Going deeper: the cost of fragments, and the alternatives</summary>

IPv6 kept fragmentation at the source, but the Internet treats fragments badly anyway. Many firewalls and load balancers drop them. Only the first fragment carries the transport header (the ports), so a filter can't tell what the others belong to. Measurements in RFC 7872 found packets carrying IPv6 extension headers, the Fragment header included, dropped on a significant share of paths, often inside transit networks.

A destination must be able to reassemble packets of at least 1,500 bytes (RFC 8200 §5). If one fragment of a packet is missing for 60 seconds, it throws away all of them.

So protocols avoid fragmenting in the first place:

- **TCP** never needs to fragment. It sends segments no larger than the Maximum Segment Size (MSS) both ends announced in the handshake (MTU minus 60 bytes for IPv6), and lowers it when a Packet Too Big arrives.
- **Packetization Layer Path MTU Discovery** (PLPMTUD, RFC 4821 for TCP, RFC 8899 for datagram protocols) probes with larger packets and watches whether they're acknowledged, so it works even when Packet Too Big messages are filtered. Linux enables it for TCP only after a black hole is suspected (`net.ipv4.tcp_mtu_probing = 1`, which also covers IPv6).
- **MSS clamping** on a router at a tunnel rewrites the MSS in TCP handshakes passing through to a value that fits the tunnel, so TCP never sends a packet too big. It only helps TCP.

</details>

## Path MTU Discovery and ICMPv6 filtering

A router can't fragment an oversized packet. So how does the sender learn that a link mid-path has a smaller MTU, such as 1,400 bytes across a tunnel? Through **PMTUD** (RFC 8201):

1. The sender starts with its local interface MTU, typically 1,500 bytes.
2. A packet exceeds a downstream router's egress MTU. The router drops it and returns an **ICMPv6 Packet Too Big** message (Type `2`, Code `0`, RFC 4443 §3.2). The message carries the 32-bit MTU of the narrow link, for example `1400`.
3. The sender caches a temporary route exception (`mtu 1400`) for that destination, for 10 minutes by default on Linux. TCP shrinks its segment size to fit, without fragmenting. UDP and ICMPv6 fragment at the source.

There is a floor. RFC 8200 §5 requires every IPv6 link to carry at least **1,280 bytes**. So PMTUD can't shrink forever, and an attacker can't force tiny packets by forging tiny MTUs. A link layer that can't carry 1,280 bytes must fragment and reassemble below IPv6, invisibly.

### What goes wrong: PMTUD black holes and rogue RAs

- **PMTUD black hole.** A firewall configured to "block all ICMP" drops ICMPv6 Type `2` (Packet Too Big). Small packets succeed: pings, TCP handshakes, short web pages. Large file transfers stall silently once the first full-size segment is dropped. RFC 4890 §4.3.1 lists the ICMPv6 messages a firewall must not drop: Type `1` (Destination Unreachable), Type `2` (Packet Too Big), Type `3` code 0 (Time Exceeded), Type `4` codes 1 and 2 (Parameter Problem), and Echo Request and Reply. ND messages must be allowed on the local link.
- **Rogue Router Advertisements.** Hosts trust any RA on the LAN. So a misconfigured or malicious host sending RAs can hijack the default gateway for the entire subnet. Access switches block this with **RA Guard** (RFC 6105).
- **Neighbor-cache exhaustion.** A scan across a `/64` (2⁶⁴ addresses) can flood a router's ND table with `INCOMPLETE` entries, if nothing stops it. Using `/127` on point-to-point router links removes that attack surface there.

```show
title: Packet Too Big shrinks the path, and a firewall can break it
text: The r1–r2 link is a tunnel with MTU 1400.
simplifies: One TCP flow, slowed down.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    r1: {at: [260, 135]}
    r2: {at: [480, 135]}
    h2: {at: [700, 135], kind: host}
  links: [h1-r1, {r1-r2: MTU 1400}, r2-h2]
tables:
  "h1: route exceptions":
    columns: [destination, mtu, expires]
    rows: []
simulate:
  - caption: h1 sends a full 1,500-byte segment. r1's egress link only carries 1,400, so r1 drops it and returns ICMPv6 Packet Too Big.
    send:
      - {from: h1, to: r1, label: "1500 bytes", color: "#e8590c"}
      - {from: r1, to: r2, label: "1500 bytes", color: "#c92a2a", drop: "MTU 1400"}
      - {from: r1, to: h1, label: Packet Too Big, color: "#1c7ed6", at: 0.8, pdu: {proto: ICMPv6 Packet Too Big, Type/Code: 2 / 0, MTU: "1400"}, tag: [MTU]}
  - caption: h1 caches an exception for h2, mtu 1400, for 10 minutes. TCP shrinks its segments and they fit.
    tables: {"h1: route exceptions": {set: [[h2, "1400", "600 s"]]}}
    send: [{path: [h1, r1, r2, h2], label: "1400 bytes", color: "#2b8a3e"}]
  - caption: "If a firewall on r1 dropped all ICMPv6, the Packet Too Big would never arrive. The handshake and small packets would work; the first full-size segment would vanish, again and again: a PMTUD black hole."
    send: [{from: r1, to: h1, label: Packet Too Big, color: "#c92a2a", drop: "firewall: all ICMP blocked"}]
```

```quiz
question: "A web page loads its first bytes and then hangs, but pings work. Which IPv6 problem fits?"
choices:
  - text: "A PMTUD black hole: something drops ICMPv6 Packet Too Big, so full-size packets vanish silently"
    correct: true
    why: "Small packets fit everywhere; only large ones need PMTUD. Firewalls must allow ICMPv6 type 2 (RFC 4890)."
  - text: "A rogue Router Advertisement"
    why: "A rogue RA would usually break or redirect all traffic, small packets included."
  - text: "Duplicate Address Detection failed"
    why: "Then the host wouldn't use the address at all, and the pings would fail too."
```

## Seen in a running lab

In `routing-ipv6-nd`, host h2 builds its own addresses and joins the matching multicast groups.
Its multicast list shows one solicited-node group per address, each ending in the last 24 bits of
an address it owns, plus the all-nodes group `ff02::1`. Its neighbor table shows the routers it
has resolved and their NUD states.

This was captured once r2 advertises the `2001:db8:2::/64` prefix (the lab's Task 2) and h2 has
pinged r2. The lab fixes h2's interface identifier at `::10` with `ip token`, so its global address
is predictable instead of being built from its MAC:

```text
h2# ip -6 addr show dev eth1
38742: eth1@if38743: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP group default  link-netnsid 1
    inet6 2001:db8:2::10/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 2591989sec preferred_lft 604789sec
    inet6 fe80::a8c1:abff:fec5:7daa/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
h2# ip maddr show dev eth1
38742:	eth1
	link  33:33:00:00:00:01
	link  01:00:5e:00:00:01
	link  33:33:ff:c5:7d:aa
	...
	link  33:33:ff:00:00:10
	inet  224.0.0.1
	inet6 ff02::1:ff00:10
	inet6 ff02::1:ffc5:7daa
	inet6 ff02::1
	inet6 ff01::1
h2# ip -6 neigh show dev eth1
2001:db8:2::1 lladdr aa:c1:ab:c0:25:8c router REACHABLE
fe80::a8c1:abff:fec0:258c lladdr aa:c1:ab:c0:25:8c router STALE
```

h2 has two addresses:

- the global `2001:db8:2::10`, learned from r2's Router Advertisement (`proto kernel_ra`, with the
  valid and preferred lifetimes the RA gave);
- the link-local `fe80::a8c1:abff:fec5:7daa`, which it made itself.

Each has its solicited-node group. `::10` ends in `00:00:10`, so h2 joins `ff02::1:ff00:10`,
listened for at the Ethernet address `33:33:ff:00:00:10`. The link-local ends in `c5:7daa`, giving
`ff02::1:ffc5:7daa` and `33:33:ff:c5:7d:aa`. Each Ethernet multicast address is `33:33` plus the
group's last 32 bits, and `33:33:00:00:00:01` is the all-nodes group `ff02::1`. (The `ip -6 maddr`
form lists only the `inet6` lines; plain `ip maddr` shows both.)

In the neighbor table, both of r2's addresses carry the `router` flag, learned from the RA. The
global one is `REACHABLE` after the ping. The link-local, which h2 uses as its default gateway, has
gone `STALE` since it was last confirmed.

Match each `ff02::1:ff…` group to the address whose last 24 bits it carries, as in the worked
example above.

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
- `routing-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 4291 §2.6.1](https://www.rfc-editor.org/rfc/rfc4291#section-2.6.1): subnet-router anycast; §2.7.1 all-nodes, all-routers and solicited-node groups.
- [RFC 3810](https://www.rfc-editor.org/rfc/rfc3810): Multicast Listener Discovery version 2.
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193): Unique Local Addresses; [RFC 7421](https://www.rfc-editor.org/rfc/rfc7421): the /64 boundary.
- [RFC 4861 §4, §6.2.1, §7.2–§7.3, §10](https://www.rfc-editor.org/rfc/rfc4861#section-4): ND message formats and options, RA timers (600 s maximum, 0.33 × maximum, lifetime 3 × maximum), NUD states and reachability confirmation, protocol constants.
- [RFC 8106](https://www.rfc-editor.org/rfc/rfc8106): the Recursive DNS Server RA option.
- [RFC 4862 §5.5.3](https://www.rfc-editor.org/rfc/rfc4862#section-5.5.3): preferred and valid lifetimes and the two-hour rule.
- [RFC 8200 §4, §4.5, §5](https://www.rfc-editor.org/rfc/rfc8200#section-4): Hop-by-Hop processing only when configured, 60 s reassembly timeout, 1,500-byte reassembly minimum.
- [RFC 7872](https://www.rfc-editor.org/rfc/rfc7872): measured drops of packets with IPv6 extension headers.
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821) and [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899): Packetization Layer Path MTU Discovery.
- [Linux kernel: ip-sysctl, `tcp_mtu_probing`](https://docs.kernel.org/networking/ip-sysctl.html): 1 = enabled when an ICMP black hole is detected.
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890#section-4.3.1): ICMPv6 that firewalls must not drop.
- [RFC 6105](https://www.rfc-editor.org/rfc/rfc6105): RA Guard.
