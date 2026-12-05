# Group membership: addressing, IGMP, MLD and snooping

Before a multicast router can build a tree across a core network, it has to answer one local question:
does anyone on this Local Area Network (LAN) want this group? And on the same LAN, the Ethernet switch
has to answer a second question: which ports should receive the frames, so that one video stream does
not flood every host on the segment?

This lesson covers the full last-hop machinery: how multicast addresses are structured, how they map
onto Ethernet, how hosts and routers run the Internet Group Management Protocol (IGMP) and Multicast
Listener Discovery (MLD), and how switches eavesdrop on both with snooping.

## Multicast address ranges and scopes

A unicast address names one network interface. A multicast group address names a *set of interested
receivers* — zero, one, or ten thousand hosts anywhere in the network. A sender does not have to join
a group to transmit to it; it simply puts the group address in the packet's destination field.

In Internet Protocol version 4 (IPv4), the Internet Assigned Numbers Authority (IANA) reserves
`224.0.0.0/4` (`224.0.0.0` through `239.255.255.255`) for multicast (Request for Comments (RFC) 5771).
Different slices inside that block carry strict forwarding rules:

| Range | Name | Scope and forwarding rule |
|---|---|---|
| `224.0.0.0/24` | Local Network Control Block | Link-local only; routers must never forward these packets, even if Time to Live (TTL) > 1 (for example `224.0.0.1` all hosts, `224.0.0.2` all routers, `224.0.0.13` all Protocol Independent Multicast (PIM) routers, `224.0.0.22` all IGMPv3 routers) |
| `224.0.1.0/24` | Internetwork Control Block | Routable control protocols (for example Network Time Protocol (NTP) or Precision Time Protocol (PTP)) |
| `232.0.0.0/8` | Source-Specific Multicast (SSM) | Reserved for source-specific channels `(S,G)` with no rendezvous point (RFC 4607) |
| `233.0.0.0/8` | Autonomous System (AS)-scoped | Embeds a 16-bit Autonomous System Number (ASN) in the middle two octets (RFC 3180) |
| `239.0.0.0/8` | Administratively Scoped | Private multicast for one organisation, analogous to RFC 1918 private unicast (RFC 2365) |

Internet Protocol version 6 (IPv6) encodes the scope directly inside the address header (RFC 4291 §2.7).
Every IPv6 multicast address starts with `ff`, followed by a 4-bit **flags** field and a 4-bit **scope**
field, leaving 112 bits for the group identifier.

```figure
type: header
title: "IPv6 multicast address (RFC 4291 §2.7)"
fields:
  - {name: "Prefix", bits: 8, value: "0xff", about: "Fixed 11111111 prefix identifying an IPv6 multicast address"}
  - {name: "Reserved", short: "0", bits: 1, value: 0, about: "Reserved flag bit, must be 0"}
  - {name: "Embedded RP", short: "R", bits: 1, about: "1 when a rendezvous point address is embedded (RFC 3956)"}
  - {name: "Prefix-based", short: "P", bits: 1, about: "1 for unicast-prefix-based multicast (RFC 3306); requires T=1"}
  - {name: "Transient", short: "T", bits: 1, highlight: true, about: "0 for permanent well-known IANA group, 1 for transient/dynamic"}
  - {name: "Scope", bits: 4, highlight: true, about: "Forwarding boundary: 2 = link-local, 5 = site-local, e = global"}
  - {name: "Group ID", bits: 112, about: "Identifies the multicast group within the given scope"}
```

```mermaid
block-beta
  columns 4
  a["ff (8 bits)<br/>multicast"] b["flags (4 bits)<br/>0 R P T"] c["scope (4 bits)<br/>2=link, 5=site, e=global"] d["group ID<br/>(112 bits)"]
```

In the flags nibble, `T = 0` marks a permanent, well-known IANA group (such as `ff02::1` all nodes on
the link, `ff02::2` all routers on the link, `ff02::16` all MLDv2 routers, and `ff05::2` all routers in
the site). Setting `T = 1` marks a transient, dynamically assigned group. Setting both `P = 1` and
`T = 1` (flags = `3`, giving `ff3x::`) marks a unicast-prefix-based address, which RFC 3306 §6 reserves
for IPv6 SSM when the prefix length is zero.

## Mapping a group to an Ethernet MAC address

On an Ethernet LAN, every frame needs a 48-bit destination Media Access Control (MAC) address. You
cannot send an Address Resolution Protocol (ARP) request for a multicast group because dozens of hosts
might belong to it, each with a different unicast MAC. Instead, the sender computes the destination MAC
algorithmically from the group IP address, and every listening host programs its Network Interface Card
(NIC) hardware filter to accept that same MAC.

For IPv4 (RFC 1112 §6.4), the MAC starts with the fixed 25-bit prefix `01:00:5e` (with the 25th bit set
to `0`), followed by the **low 23 bits** of the IPv4 group address.

Worked example for `239.1.1.1`:
1. Write the four octets in binary: `11101111 . 00000001 . 00000001 . 00000001`.
2. Drop the fixed 4-bit class-D prefix (`1110`), leaving 28 variable bits.
3. Drop the next 5 bits (`1111 0`), keeping only the lowest 23 bits: `0000001 . 00000001 . 00000001`.
4. Convert those 23 bits (padded with a leading `0`) to three hex bytes (`01:01:01`) and append to
   `01:00:5e`: the Ethernet MAC is `01:00:5e:01:01:01`.

Because 5 variable IPv4 bits are discarded, **2⁵ = 32 different IPv4 groups map to the exact same MAC
address**. For example, `224.1.1.1`, `224.129.1.1`, `239.1.1.1`, and `239.129.1.1` all produce
`01:00:5e:01:01:01`. If host A listens to `239.1.1.1` and host B listens to `239.129.1.1` on the same
LAN, both NICs accept frames for both streams, and each host's IP stack has to discard the unwanted
packets in software. Network engineers avoid assigning groups that collide in the low 23 bits.

For IPv6 (RFC 2464 §7), the mapping is cleaner: `33:33` followed by the **low 32 bits** of the IPv6
address. Thus `ff05::1:1` (low 32 bits `0001:0001`) maps to `33:33:00:01:00:01`.

## How IGMP works: queries, reports and versions

Once a host's NIC is programmed, the host still has to tell its local router which groups it wants.
IGMP (IP protocol number `2`) handles that host-to-router conversation on IPv4 LANs. Every IGMP packet
is sent with **TTL 1** so it never crosses a router, and IGMPv2/v3 messages include the IPv4 **Router
Alert** option (RFC 2113) so routers inspect them in the control plane even when addressed to a group
they have not joined.

Three versions exist, and version 3 (RFC 3376) is the modern default:

- **IGMPv1 (RFC 1112):** Hosts send Membership Reports (`0x12`), routers send General Queries (`0x11`).
  There is no Leave message; a router only stops forwarding after a silent host times out.
- **IGMPv2 (RFC 2236):** Adds an explicit **Leave Group** message (`0x17`, sent to `224.0.0.2`, all
  routers), **Group-Specific Queries** to check whether any other host still wants the group, and
  **Querier Election** when multiple routers share a LAN. Reports (`0x16`) go to the group address
  itself, and hosts suppress duplicate reports if they hear another host report the same group first.
- **IGMPv3 (RFC 3376):** Adds **source filtering** so a host can name which sources it wants or blocks,
  eliminates report suppression (every host answers every query, which helps snooping switches), and
  packs multiple groups into a single **Version 3 Membership Report** (`0x22`) sent to `224.0.0.22`.

```figure
type: header
title: "IGMPv3 Membership Query (RFC 3376 §4.1)"
fields:
  - {name: "Type", bits: 8, value: "0x11", about: "Membership Query (always 0x11)"}
  - {name: "Max Resp Code", short: "Max Resp", bits: 8, highlight: true, about: "Maximum time hosts have to reply (in 1/10 s units, or floating-point if >= 128)"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the entire IGMP message"}
  - {name: "Group Address", bits: 32, highlight: true, about: "0.0.0.0 for a General Query, or the target group for a Group-Specific Query"}
  - {name: "Reserved", short: "Resv", bits: 4, value: 0, about: "Zeroed on transmission, ignored on receipt"}
  - {name: "Suppress Router-Side Processing", short: "S", bits: 1, about: "1 tells other routers not to lower their timers for this query"}
  - {name: "Querier's Robustness Variable", short: "QRV", bits: 3, about: "Tolerated packet loss count (default 2) used to derive timers"}
  - {name: "Querier's Query Interval Code", short: "QQIC", bits: 8, about: "Encodes the Query Interval (default 125 s) for non-querier routers"}
  - {name: "Number of Sources", short: "Num Sources", bits: 16, about: "Count (N) of 32-bit source addresses that follow (0 for General Query)"}
  - {name: "Source Addresses", bytes: var, about: "N 32-bit IPv4 source addresses (empty for General or Group-Specific Queries)"}
```

### IGMPv3 filter modes and group records

Instead of a simple "join" or "leave", an IGMPv3 host describes its reception state for each group as a
**filter mode** plus a list of source addresses (RFC 3376 §4.2.12):

- **Include (`INCL`):** Deliver traffic *only* from the listed sources. `INCLUDE {192.168.1.10}` is a
  source-specific join. `INCLUDE {}` (an empty source list) means "I want no sources at all" — which is
  how an IGMPv3 host leaves a group.
- **Exclude (`EXCL`):** Deliver traffic from *every* source *except* the listed ones. `EXCLUDE {}`
  (exclude nothing) means "send me any source for this group" — the IGMPv3 equivalent of an old IGMPv2
  any-source join.

Each group inside a `0x22` report carries one of six **Group Record Types**:

| Record type | Code | Sent when | Example meaning |
|---|---|---|---|
| `MODE_IS_INCLUDE` (`IS_IN`) | 1 | Answering a query | Current state is `INCLUDE` these sources |
| `MODE_IS_EXCLUDE` (`IS_EX`) | 2 | Answering a query | Current state is `EXCLUDE` these sources (empty list = any source) |
| `CHANGE_TO_INCLUDE_MODE` (`TO_IN`) | 3 | Host state change | Switched to `INCLUDE`; `TO_IN {}` is an IGMPv3 leave |
| `CHANGE_TO_EXCLUDE_MODE` (`TO_EX`) | 4 | Host state change | Switched to `EXCLUDE`; `TO_EX {}` is an immediate any-source join |
| `ALLOW_NEW_SOURCES` (`ALLOW`) | 5 | Host state change | Add these sources to an `INCLUDE` list (or remove from `EXCLUDE`) |
| `BLOCK_OLD_SOURCES` (`BLOCK`) | 6 | Host state change | Remove these sources from an `INCLUDE` list (or add to `EXCLUDE`) |

Worked example: when a host tunes to `239.1.1.1` from any source, it immediately sends an unsolicited
IGMPv3 report to `224.0.0.22` with a `TO_EX {}` record for `239.1.1.1` (repeated Robustness Variable
times in case one is lost). When the router later sends a General Query to `224.0.0.1`, the host waits
a random fraction of the **Max Response Time (MRT)** — preventing a burst of simultaneous replies on a
busy LAN — and replies with `IS_EX {}` for `239.1.1.1`. When the host tunes away, it sends `TO_IN {}`.

### Backward compatibility with IGMPv2 hosts

An IGMPv3 router can coexist with an older IGMPv2 host on the same LAN (RFC 3376 §7.3.2). The router
tracks a **compatibility mode per group**, not just per interface. If an IGMPv2 report (`0x16`) arrives
for `239.1.1.2`, the router starts the **Older Version Host Present** timer for `239.1.1.2` and treats
that group in version 2 mode until the timer expires — ignoring any source-specific `INCLUDE` filters
on that group while keeping `239.1.1.1` in full version 3 mode.

## Timers, querier election and leave latency

IGMP is soft-state: memberships expire unless refreshed. RFC 3376 §8 defines every timer from three
base knobs — the **Query Interval (QI)** (default `125 s`), **Max Response Time (MRT)** (default
`10 s`), and **Querier's Robustness Variable (QRV)** (default `2`, the number of tolerated packet losses):

| Timer | Formula (RFC 3376 §8) | Default | Role |
|---|---|---|---|
| Startup Query Interval | `QI / 4` | `31.25 s` | Faster queries at boot (sent `QRV` times) so the router learns active groups quickly |
| Group Membership Interval (GMI) | `(QRV × QI) + MRT` | `260 s` | How long a group stays alive without a refreshing report |
| Other Querier Present Interval (OQPI) | `(QRV × QI) + (MRT / 2)` | `255 s` | How long a non-querier waits in silence before taking over as querier |
| Last Member Query Interval (LMQI) | configurable | `1 s` | Spacing between Group-Specific Queries after a leave |
| Last Member Query Count (LMQC) | `QRV` | `2` | Number of Group-Specific Queries sent on a leave |
| Last Member Query Time (LMQT) | `LMQI × LMQC` | `2 s` | Total **leave latency** before forwarding stops |

### Querier election

If two routers share a LAN and both sent General Queries, hosts would answer twice as often for no
benefit. Every IGMP router starts in the **Querier** state and sends queries. Whenever a router hears a
query from a **lower IPv4 source address**, it transitions to **Non-Querier**, stops sending General
Queries, and starts the Other Querier Present timer (RFC 3376 §6.6.2). Every subsequent query from the
elected querier resets that timer. If the querier fails and the timer reaches zero, the standby router
transitions back to **Querier** and resumes polling.

```mermaid
stateDiagram-v2
  [*] --> Querier: IGMP enabled
  Querier --> NonQuerier: hears query from lower IP
  NonQuerier --> NonQuerier: hears query from lower IP (reset OQPI)
  NonQuerier --> Querier: OQPI timer expires
```

A subtle design point: **the IGMP querier does not have to be the multicast forwarder**. Querying only
keeps host reports flowing onto the LAN; forwarding is controlled by PIM.

### Leave latency

When a host sends a Leave (`0x17` in IGMPv2) or `TO_IN {}` (in IGMPv3), the router cannot cut the
stream instantly because another host on the same LAN might still be watching. Instead, the querier
lowers the group's timer to `LMQT` and transmits `LMQC` **Group-Specific Queries** addressed to the
group itself (`239.1.1.1`), spaced `LMQI` apart (RFC 3376 §6.4.2). If another viewer answers, the timer
jumps back to `GMI` and the stream continues uninterrupted. If nobody answers, forwarding stops after
`LMQT` (2 seconds by default). Shortening `LMQI` speeds up channel zapping, but setting it too low
risks cutting off a busy host that could not reply in time.

## MLDv2: the IPv6 equivalent

IPv6 replaces IGMP with **MLD**, carried inside Internet Control Message Protocol version 6 (ICMPv6)
rather than its own IP protocol number (RFC 3810). Every MLDv2 packet is sent from the host's or
router's **link-local (`fe80::`) address** with **Hop Limit 1** and the IPv6 **Router Alert** Hop-by-Hop
option. Using link-local addresses means MLD works even before a host acquires a global IPv6 address.

| Feature | IGMPv3 (RFC 3376) | MLDv2 (RFC 3810) |
|---|---|---|
| Transport | IPv4 protocol 2 | ICMPv6 (IPv6 next header 58) |
| Query message | Type `0x11` to `224.0.0.1` (general) or group | ICMPv6 Type `130` to `ff02::1` (general) or group |
| Report message | Type `0x22` to `224.0.0.22` | ICMPv6 Type `143` to `ff02::16` |
| Source address | Interface IPv4 address | Link-local `fe80::` address |
| Querier election | Lowest IPv4 address | Lowest link-local IPv6 address |
| Filter modes & timers | `INCLUDE` / `EXCLUDE`, same formulas | Identical (`QI=125 s`, `MRT=10 s`, `QRV=2`) |

## IGMP and MLD snooping on switches

An Ethernet switch learns unicast MAC addresses by inspecting the **source MAC** of every incoming
frame. A multicast group MAC (`01:00:5e:…` or `33:33:…`) is *never* used as a source MAC. Consequently,
an unmanaged switch has no idea which ports want a group and floods every multicast frame out of every
port in the Virtual LAN (VLAN), turning multicast back into broadcast at Layer 2.

**IGMP/MLD snooping** (RFC 4541) fixes this without turning the switch into a router. The switch
eavesdrops on IGMP and MLD control packets crossing its ports and builds a **Multicast Database (MDB)**:

1. **Member ports:** When a Membership Report for group `G` arrives on port `p`, the switch records
   `(G → p)` in its MDB and refreshes that entry's ageing timer.
2. **Router ports:** When a General Query (or a PIM Hello) arrives on port `r`, the switch marks `r` as
   a **router port**. All multicast traffic and all host reports are forwarded toward router ports so
   routers never miss a receiver or a local sender.
3. **Selective forwarding:** Data frames for `G` are copied *only* to `G`'s member ports and to router
   ports. All other ports receive nothing.

```mermaid
flowchart TD
  Q["Router sends Query on eth1"] --> RP["Switch marks eth1 as router port"]
  R["Host h1 sends Report for 239.1.1.1 on eth3"] --> MDB["Switch adds (239.1.1.1 -> eth3) to MDB"]
  D["Data for 239.1.1.1 arrives from eth1"] --> F["Switch forwards to eth3 only;<br/>eth4 (h2) gets nothing"]
```

Because the switch only eavesdrops, **snooping requires an active querier on the VLAN**. If no router
is querying, hosts stop sending periodic reports, the switch's MDB entries age out, and either
multicast traffic is silently blackholed or the switch falls back to flooding. On a Layer 2-only VLAN
with no multicast router, the switch itself must be enabled as an **IGMP snooping querier**.

## What goes wrong and how you'd see it

- **No querier on a snooping VLAN:** Streams work for a few minutes after a host's initial unsolicited
  report, then abruptly freeze when the switch's MDB entries expire because no periodic queries prompted
  fresh reports.
- **IGMPv2 host downgrading a group:** One legacy IGMPv2 receiver forces the router into version 2
  compatibility mode for that group, breaking source-specific filtering for newer IGMPv3 hosts on the
  same LAN.
- **Excessive leave latency:** Default 2-second leave latency causes noticeable bandwidth overlap when
  many Internet Protocol Television (IPTV) viewers zap channels rapidly; overly aggressive `LMQI` tuning causes false drops when busy
  hosts miss the tiny response window.
- **IPv4 MAC aliasing on hardware switches:** Switches that snoop by 48-bit MAC instead of 32-bit IP
  group leak traffic between two groups that share the low 23 bits (such as `239.1.1.1` and
  `239.129.1.1`).

## Check your understanding

1. Which Ethernet MAC address does `239.130.5.10` map to, and name one other IPv4 group that maps to
   the exact same MAC.

   <details class="deeper"><summary>Answer</summary>

   The low 23 bits of `239.130.5.10` come from `.130` (`10000010` → drop top bit → `0000010` = `02`),
   `.5` (`05`), and `.10` (`0a`), giving `01:00:5e:02:05:0a`. Any group with the same low 23 bits maps
   to it — for example `239.2.5.10` or `224.2.5.10`.

   </details>

2. A router runs IGMPv3 with `QI = 30 s`, `MRT = 10 s`, and `QRV = 2`. How long does it keep a silent
   group alive, and how long does a standby router wait before taking over if the querier fails?

   <details class="deeper"><summary>Answer</summary>

   Group Membership Interval = `(2 × 30) + 10 = 70 s`. Other Querier Present Interval =
   `(2 × 30) + (10 / 2) = 65 s`.

   </details>

3. How does an IGMPv3 host signal that it is leaving a group, since IGMPv3 has no separate Leave
   message type?

   <details class="deeper"><summary>Answer</summary>

   It sends a Version 3 Membership Report (`0x22`) to `224.0.0.22` containing a
   `CHANGE_TO_INCLUDE_MODE` (`TO_IN`) group record with an empty source list `{}`.

   </details>

4. Why does an IGMP snooping switch fail if there is no router (and no snooping querier) on the VLAN?

   <details class="deeper"><summary>Answer</summary>

   The switch only eavesdrops on host reports to refresh its Multicast Database. Without periodic
   queries from a querier, hosts stop sending reports after their initial join, so the switch's learned
   entries age out.

   </details>

5. Two IPv6 routers on a LAN run MLDv2. Router A has global address `2001:db8:2::1` and link-local
   `fe80::99`, while Router B has global address `2001:db8:2::2` and link-local `fe80::10`. Which one
   becomes the MLD querier?

   <details class="deeper"><summary>Answer</summary>

   Router B. MLDv2 queries are sent from link-local addresses, and querier election compares the
   link-local source addresses (`fe80::10` < `fe80::99`), not global addresses.

   </details>

## Where you'll see this

- `mcast-igmp-mld`: MAC mapping, IGMPv2/v3 compatibility, IGMP snooping on a Linux bridge, querier
  election, tuning leave latency, and MLDv2.
- `mcast-pim-ssm`: IGMPv3 and MLDv2 `INCLUDE` source lists driving source-specific trees directly.
- `mcast-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
