# Group membership: addressing, IGMP, MLD and snooping

Before a multicast router can build a tree across a core network, it has to answer one local question:
does anyone on this Local Area Network (LAN) want this group? And on the same LAN, the Ethernet switch
has to answer a second question: which ports should receive the frames, so that one video stream does
not flood every host on the segment?

This lesson covers the full last-hop machinery, in four steps:

- how multicast addresses are structured;
- how they map onto Ethernet;
- how hosts and routers run the Internet Group Management Protocol (IGMP) and Multicast Listener
  Discovery (MLD);
- how switches eavesdrop on both with snooping.

## Multicast address ranges and scopes

A unicast address names one network interface. A multicast group address names a *set of interested
receivers*: zero, one, or ten thousand hosts anywhere in the network. A sender does not have to join
a group to transmit to it. It simply puts the group address in the packet's destination field.

In Internet Protocol version 4 (IPv4), the Internet Assigned Numbers Authority (IANA) reserves
`224.0.0.0/4` (`224.0.0.0` through `239.255.255.255`) for multicast (Request for Comments (RFC) 5771).
Different slices inside that block carry strict forwarding rules:

| Range | Name | Scope and forwarding rule |
|---|---|---|
| `224.0.0.0/24` | Local Network Control Block | Link-local only; routers must never forward these packets, even if Time to Live (TTL) > 1 (for example `224.0.0.1` all hosts, `224.0.0.2` all routers, `224.0.0.13` all Protocol Independent Multicast (PIM) routers, `224.0.0.22` all IGMPv3 routers) |
| `224.0.1.0/24` | Internetwork Control Block | Routable control protocols (for example Network Time Protocol (NTP) or Precision Time Protocol (PTP)) |
| `232.0.0.0/8` | Source-Specific Multicast (SSM) | Reserved for source-specific channels `(S,G)` with no rendezvous point (RFC 4607) |
| `233.0.0.0`–`233.251.255.255` | GLOP (Autonomous System (AS)-scoped) | Embeds a 16-bit AS number in the middle two octets (RFC 3180); the rest of 233/8, `233.252.0.0/14`, is the AD-HOC Block III (RFC 5771) |
| `239.0.0.0/8` | Administratively Scoped | Private multicast for one organisation, analogous to RFC 1918 private unicast (RFC 2365) |

Internet Protocol version 6 (IPv6) encodes the scope directly inside the address header (RFC 4291 §2.7).
Every IPv6 multicast address starts with `ff`, followed by a 4-bit **flags** field and a 4-bit **scope**
field, leaving 112 bits for the group identifier.

```figure
type: header
title: "IPv6 multicast address"
note: "Layout from RFC 4291 §2.7."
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

The flags nibble says what kind of group it is:

- `T = 0` marks a permanent, well-known IANA group. Examples: `ff02::1` is all nodes on the link,
  `ff02::2` all routers on the link, `ff02::16` all MLDv2 routers, and `ff05::2` all routers in the
  site.
- `T = 1` marks a transient, dynamically assigned group.
- `P = 1` and `T = 1` together (flags = `3`, giving `ff3x::`) mark a unicast-prefix-based address.
  RFC 3306 §6 reserves these for IPv6 SSM when the prefix length is zero.

```show
title: Scope decides how far a group travels
text: Step through h1 sending to a link-local group and to an organisation-wide group.
simplifies: rA is assumed to have a route and a tree for 239.1.1.1 toward the rest of the network.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
simulate:
  - caption: h1 sends to 224.0.0.251, inside 224.0.0.0/24. Every device on the LAN may receive it, but rA must never forward it, whatever its TTL.
    send:
      - {path: [h1, sw, rA], label: "to 224.0.0.251", color: "#1c7ed6", pdu: {proto: IPv4, Source: h1, Destination: 224.0.0.251, TTL: "255"}}
      - {path: [rA, up], label: "224.0.0.251", color: "#1c7ed6", at: 1.4, drop: link-local}
  - caption: h1 sends to 239.1.1.1, administratively scoped for the organisation. rA may forward it onward, within the organisation's boundary.
    send:
      - {path: [h1, sw, rA, up], label: "to 239.1.1.1", color: "#2b8a3e", pdu: {proto: IPv4, Source: h1, Destination: 239.1.1.1}}
  - caption: In IPv6 the scope is a field in the address. ff02::fb has scope 2, link-local, so it stays on the LAN; ff05::1:1 has scope 5, site, and may cross rA.
    send:
      - {path: [h1, sw, rA], label: "to ff02::fb", color: "#1c7ed6", pdu: {proto: IPv6, Destination: "ff02::fb", Flags: "0", Scope: 2 (link)}}
      - {path: [rA, up], label: "ff02::fb", color: "#1c7ed6", at: 1.4, drop: link scope}
```

```quiz
question: "An IPv6 packet is sent to `ff05::1:1`. What does the `5` tell a router?"
choices:
  - text: "The scope is site-local, so it may be forwarded inside the site but not beyond"
    correct: true
    why: "IPv6 multicast carries its scope in the fourth hex digit: 2 is link, 5 is site, e is global."
  - text: "It is the fifth group on the link"
    why: "The group ID is in the last 112 bits; the 5 is the scope field."
  - text: "It is a transient group"
    why: "Transient is the T flag, in the third hex digit; here the flags are 0."
```

## Mapping a group to an Ethernet MAC address

On an Ethernet LAN, every frame needs a 48-bit destination Media Access Control (MAC) address. You
cannot send an Address Resolution Protocol (ARP) request for a multicast group. Dozens of hosts
might belong to it, each with a different unicast MAC. Instead, the sender computes the destination
MAC from the group IP address. Every listening host programs its Network Interface Card (NIC)
hardware filter to accept that same MAC.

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
LAN, both NICs accept frames for both streams. Each host's IP stack then has to discard the
unwanted packets in software. Network engineers avoid assigning groups that collide in the low 23 bits.

For IPv6 (RFC 2464 §7), the mapping is cleaner: `33:33` followed by the **low 32 bits** of the IPv6
address. Thus `ff05::1:1` (low 32 bits `0001:0001`) maps to `33:33:00:01:00:01`.

```show
title: Two groups, one MAC, two hosts
text: Step through 239.1.1.1 and 239.129.1.1 on one LAN, joined by different hosts.
simplifies: The switch here does no snooping, so it floods both groups to every port.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "NIC filters":
    columns: [host, joined, NIC accepts]
    rows:
      - [h1, 239.1.1.1, "01:00:5e:01:01:01"]
      - [h2, 239.129.1.1, "01:00:5e:01:01:01"]
simulate:
  - caption: Both groups have the same low 23 bits, so both map to 01:00:5e:01:01:01, and h1 and h2 program the same MAC filter.
  - caption: A stream for 239.1.1.1 arrives. Both NICs accept the frame; h1's IP stack delivers it, h2's drops it in software.
    send:
      - {path: [rA, sw, h1], label: "239.1.1.1", color: "#2b8a3e", pdu: {proto: Ethernet, Dst MAC: "01:00:5e:01:01:01", Group: 239.1.1.1}}
      - {path: [sw, h2], label: "239.1.1.1", color: "#868e96", at: 0.7}
    ports: {h2:sw: {text: IP drops it, tone: warn}}
  - caption: The other stream does the reverse. Each host now carries and discards the other's traffic. Choosing groups that differ in the low 23 bits avoids the overlap.
    send:
      - {path: [rA, sw, h2], label: "239.129.1.1", color: "#2b8a3e", pdu: {proto: Ethernet, Dst MAC: "01:00:5e:01:01:01", Group: 239.129.1.1}}
      - {path: [sw, h1], label: "239.129.1.1", color: "#868e96", at: 0.7}
    ports: {h1:sw: {text: IP drops it, tone: warn}}
```

```quiz
question: "Which MAC address does `239.1.1.1` map to, and why can't ARP find it?"
choices:
  - text: "`01:00:5e:01:01:01`, computed from the low 23 bits; there is no single owner for ARP to ask"
    correct: true
    why: "A group may have many members with different unicast MACs, so the MAC is derived from the address instead."
  - text: "`01:00:5e:ef:01:01`, the full address in hex"
    why: "Only the low 23 bits fit; the top 5 variable bits (including most of 239) are dropped."
  - text: "The MAC of the router that forwards it"
    why: "Multicast frames use a group MAC so every member's NIC can accept them."
```

## How IGMP works: queries, reports and versions

Once a host's NIC is programmed, the host still has to tell its local router which groups it wants.
IGMP (IP protocol number `2`) handles that host-to-router conversation on IPv4 LANs. Every IGMP packet
is sent with **TTL 1**, so it never crosses a router. IGMPv2 and v3 messages also carry the IPv4
**Router Alert** option (RFC 2113). It makes routers inspect them in the control plane, even when
they are addressed to a group the router has not joined.

Three versions exist, and version 3 (RFC 3376) is the modern default:

- **IGMPv1 (RFC 1112):** Hosts send Membership Reports (`0x12`), routers send General Queries (`0x11`).
  There is no Leave message; a router only stops forwarding after a silent host times out.
- **IGMPv2 (RFC 2236):** Adds an explicit **Leave Group** message (`0x17`, sent to `224.0.0.2`, all
  routers), **Group-Specific Queries** to check whether any other host still wants the group, and
  **Querier Election** when multiple routers share a LAN. Reports (`0x16`) go to the group address
  itself, and hosts suppress duplicate reports if they hear another host report the same group first.
- **IGMPv3 (RFC 3376):** Adds **source filtering**, so a host can name which sources it wants or
  blocks. It drops report suppression: every host answers every query, which helps snooping switches.
  And it packs multiple groups into a single **Version 3 Membership Report** (`0x22`) sent to
  `224.0.0.22`.

```figure
type: header
title: "IGMPv3 Membership Query"
note: "Layout from RFC 3376 §4.1."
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

<details class="deeper"><summary>Going deeper: what is inside an IGMP query</summary>

An IGMP version 2 message is 8 bytes: type, **Max Response Time** in tenths of a second, checksum,
and a group address. A general query carries group `0.0.0.0` ("all groups") and goes to `224.0.0.1`;
a group-specific query carries the group and goes to that group, so only its members process it.

The version 3 query (RFC 3376 §4.1) keeps those 8 bytes, so an older host can still read it, and
adds: an **S flag** ("suppress router-side processing", set on queries after a leave so other routers
don't lower their timers), the querier's robustness variable (QRV) and query interval code (QQIC),
so non-queriers learn the querier's timers, and a list of sources. With sources, it becomes a
**group-and-source-specific query**: "does anyone still want 239.1.1.1 from 192.168.1.10?". It is
how a router checks a source after one host blocks it.

The response field is a code, not plain tenths: values up to 127 are tenths of a second (12.7 s
at most), and from 128 the code is a small floating-point number that reaches about 53 minutes.
A host picks a random delay between 0 and that value before it answers, which spreads the replies
of a busy LAN across the whole window.

</details>

### IGMPv3 filter modes and group records

Instead of a simple "join" or "leave", an IGMPv3 host describes its reception state for each group as a
**filter mode** plus a list of source addresses (RFC 3376 §4.2.12):

- **Include (`INCL`):** Deliver traffic *only* from the listed sources. `INCLUDE {192.168.1.10}` is a
  source-specific join. `INCLUDE {}` (an empty source list) means "I want no sources at all". That is
  how an IGMPv3 host leaves a group.
- **Exclude (`EXCL`):** Deliver traffic from *every* source *except* the listed ones. `EXCLUDE {}`
  (exclude nothing) means "send me any source for this group". It is the IGMPv3 equivalent of an old
  IGMPv2 any-source join.

Each group inside a `0x22` report carries one of six **Group Record Types**:

| Record type | Code | Sent when | Example meaning |
|---|---|---|---|
| `MODE_IS_INCLUDE` (`IS_IN`) | 1 | Answering a query | Current state is `INCLUDE` these sources |
| `MODE_IS_EXCLUDE` (`IS_EX`) | 2 | Answering a query | Current state is `EXCLUDE` these sources (empty list = any source) |
| `CHANGE_TO_INCLUDE_MODE` (`TO_IN`) | 3 | Host state change | Switched to `INCLUDE`; `TO_IN {}` is an IGMPv3 leave |
| `CHANGE_TO_EXCLUDE_MODE` (`TO_EX`) | 4 | Host state change | Switched to `EXCLUDE`; `TO_EX {}` is an immediate any-source join |
| `ALLOW_NEW_SOURCES` (`ALLOW`) | 5 | Host state change | Add these sources to an `INCLUDE` list (or remove from `EXCLUDE`) |
| `BLOCK_OLD_SOURCES` (`BLOCK`) | 6 | Host state change | Remove these sources from an `INCLUDE` list (or add to `EXCLUDE`) |

Worked example: a host tunes to `239.1.1.1` from any source.

1. It immediately sends an unsolicited IGMPv3 report to `224.0.0.22`, with a `TO_EX {}` record for
   `239.1.1.1`. It repeats it Robustness Variable times, in case one is lost.
2. Later the router sends a General Query to `224.0.0.1`. The host waits a random fraction of the
   **Max Response Time**, so a busy LAN doesn't answer in one burst. Then it replies with `IS_EX {}`
   for `239.1.1.1`.
3. When the host tunes away, it sends `TO_IN {}`.

```show
title: An IGMPv3 host's life in one group
text: Step through h1 tuning to 239.1.1.1 from any source, answering a query and tuning away.
simplifies: The unsolicited report is sent QRV (2) times; one copy is drawn.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "rA: 239.1.1.1 on its LAN":
    columns: [field, value]
    rows: []
simulate:
  - caption: h1 tunes in. It sends an unsolicited IGMPv3 report to 224.0.0.22 with a CHANGE_TO_EXCLUDE record and an empty source list, meaning any source.
    send:
      - {path: [h1, sw, rA], label: "TO_EX {} 239.1.1.1", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Destination: 224.0.0.22, Record: TO_EX (4), Group: 239.1.1.1, Sources: none}}
    tables: {"rA: 239.1.1.1 on its LAN": {set: [[filter mode, "EXCLUDE {}"], [timer, GMI 260 s]]}}
  - caption: rA sends a General Query to 224.0.0.1 with a Max Response Time of 10 s. h1 waits a random part of that, so a busy LAN doesn't answer all at once, then reports its current state, IS_EX {}.
    send:
      - {path: [rA, sw, h1], label: General Query, color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Destination: 224.0.0.1, Group: 0.0.0.0, Max Resp: 10 s, QRV: "2", QQIC: 125 s}}
      - {path: [h1, sw, rA], label: "IS_EX {} 239.1.1.1", color: "#2b8a3e", at: 1.4, pdu: {proto: IGMPv3 Report, Record: IS_EX (2), Group: 239.1.1.1, Sources: none}}
  - caption: h1 tunes away with TO_IN and an empty list, include no sources, which is IGMPv3's leave. rA starts the group-specific queries.
    send:
      - {path: [h1, sw, rA], label: "TO_IN {} 239.1.1.1", color: "#c92a2a", pdu: {proto: IGMPv3 Report, Record: TO_IN (3), Group: 239.1.1.1, Sources: none}}
    tables: {"rA: 239.1.1.1 on its LAN": {set: [[filter mode, "INCLUDE {} (leaving)"], [timer, LMQT 2 s]]}}
```

### Backward compatibility with IGMPv2 hosts

An IGMPv3 router can coexist with an older IGMPv2 host on the same LAN (RFC 3376 §7.3.2). The router
tracks a **compatibility mode per group**, not just per interface. Say an IGMPv2 report (`0x16`)
arrives for `239.1.1.2`. The router starts the **Older Version Host Present** timer for `239.1.1.2`.
Until the timer expires, it runs that group in version 2 mode and ignores any source-specific
`INCLUDE` filters on it. Meanwhile `239.1.1.1` stays in full version 3 mode.

<details class="deeper"><summary>Going deeper: the compatibility rules in full</summary>

On the router (RFC 3376 §7.3.2), an IGMPv2 report for a group starts that group's Older Version
Host Present timer, set to the group membership interval (260 s by default). While it runs, the
router treats every report for that group as "any source": source lists in `TO_EX` records are
ignored and `BLOCK` records are dropped, because blocking a source for one host could cut it off for
the IGMPv2 host, which can't say which sources it wants. An IGMPv2 leave is treated like `TO_IN {}`.
When the timer expires without another IGMPv2 report, the group returns to version 3 behaviour.

Hosts adapt the other way (RFC 3376 §7.2). A host that hears an IGMPv1 or IGMPv2 query falls back to
that version on that interface and answers with older reports until it has heard no older query
for the Older Version Querier Present timeout. Two routers on one LAN running different versions
confuse each other, so RFC 3376 §7.3.1 asks the administrator to configure every router on a link to
the lowest version present.

</details>

```show
title: One IGMPv2 host downgrades one group
text: Step through rA tracking compatibility mode per group.
simplifies: The Older Version Host Present timer (260 s by default) is not drawn.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "rA: compatibility mode":
    columns: [group, mode]
    rows:
      - [239.1.1.1, v3]
      - [239.1.1.2, v3]
simulate:
  - caption: h3 runs an old IGMPv2 stack and sends a version 2 report for 239.1.1.2.
    send:
      - {path: [h3, sw, rA], label: "v2 report 239.1.1.2", color: "#e8590c", pdu: {proto: IGMPv2 Report, Type: "0x16", Group: 239.1.1.2}}
  - caption: rA starts the Older Version Host Present timer for 239.1.1.2 and treats only that group in version 2 mode, ignoring source filters on it. 239.1.1.1 stays in full version 3.
    tables: {"rA: compatibility mode": {set: [[239.1.1.2, "v2 (older host present)"]]}}
    ports: {rA:sw: {text: 239.1.1.2 in v2, tone: warn}}
```

```quiz
question: "How does an IGMPv3 host leave a group, given IGMPv3 has no Leave message?"
choices:
  - text: "It sends a report with a CHANGE_TO_INCLUDE record and an empty source list"
    correct: true
    why: "Include no sources means it wants nothing from the group; the router then runs the group-specific queries."
  - text: "It stops answering queries and waits for the group to time out"
    why: "That is how IGMPv1 hosts leave; v3 signals the change at once."
  - text: "It sends an IGMPv2 Leave to 224.0.0.2"
    why: "That's the v2 message; a v3 host uses a state-change record in a 0x22 report."
```

```quiz
question: "An IGMPv2 host reports 239.1.1.2 on a LAN where other hosts use IGMPv3. What does the router do?"
choices:
  - text: "It runs 239.1.1.2 in version 2 mode, ignoring source filters for that group only"
    correct: true
    why: "Compatibility mode is per group, so other groups keep full version 3 behaviour."
  - text: "It drops the whole interface back to IGMPv2"
    why: "RFC 3376 tracks the older-version host per group, not per interface."
  - text: "It ignores the v2 report"
    why: "Routers must keep serving older hosts, so the report is honoured in v2 mode."
```

## Timers, querier election and leave latency

IGMP is soft-state: memberships expire unless refreshed. RFC 3376 §8 defines every timer from three
base knobs: the **Query Interval (QI)** (default `125 s`), **Max Response Time (MRT)** (default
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

```show
title: Querier election, and the standby taking over
text: Step through rA and rB sharing the LAN.
simplifies: Default timers; OQPI is (2 × 125) + 10/2 = 255 s, folded into one step.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
start:
  ports: {rA:sw: {text: Querier, tone: info}, rB:sw: {text: Querier, tone: info}}
simulate:
  - caption: Both routers start as querier and send General Queries.
    send:
      - {path: [rA, sw], label: "Query from .1", color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Source: 192.168.10.1, Group: 0.0.0.0}}
      - {path: [rB, sw], label: "Query from .2", color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Source: 192.168.10.2, Group: 0.0.0.0}}
  - caption: rB hears a query from a lower address, 192.168.10.1, so it becomes Non-Querier, stops querying and starts its Other Querier Present timer.
    send:
      - {path: [rA, sw, rB], label: "Query from .1", color: "#1c7ed6"}
    ports: {rB:sw: {text: Non-Querier, tone: muted}}
  - caption: rA fails. No more queries arrive, and after 255 s rB's timer runs out.
    links: {rA:sw: down}
    ports: {rA:sw: {text: failed, tone: bad}}
  - caption: rB becomes Querier again and resumes the queries, so hosts keep reporting.
    send:
      - {path: [rB, sw, h1], label: General Query, color: "#1c7ed6"}
    ports: {rB:sw: {text: Querier, tone: ok}}
```

### Leave latency

A host leaves with a Leave (`0x17` in IGMPv2) or `TO_IN {}` (in IGMPv3). The router cannot cut the
stream at once, because another host on the same LAN might still be watching. Instead, the querier
lowers the group's timer to `LMQT`. It sends `LMQC` **Group-Specific Queries** addressed to the group
itself (`239.1.1.1`), spaced `LMQI` apart (RFC 3376 §6.4.2).

- If another viewer answers, the timer jumps back to `GMI` and the stream continues uninterrupted.
- If nobody answers, forwarding stops after `LMQT` (2 seconds by default).

Shortening `LMQI` speeds up channel zapping. Set it too low, though, and a busy host that can't
reply in time is cut off.

```show
title: Leave latency, and a viewer who stays
text: Step through h1 leaving 239.1.1.1 while h2 is still watching, then h2 leaving.
simplifies: Default LMQI 1 s and LMQC 2.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "rA: 239.1.1.1":
    columns: [field, value]
    rows:
      - [timer, GMI 260 s]
simulate:
  - caption: h1 leaves. rA lowers the group's timer to LMQT, 2 s, and sends a group-specific query to 239.1.1.1 itself.
    send:
      - {path: [h1, sw, rA], label: "TO_IN {}", color: "#c92a2a"}
      - {path: [rA, sw, h2], label: "Query 239.1.1.1", color: "#1c7ed6", at: 1.4, pdu: {proto: IGMPv3 Query, Destination: 239.1.1.1, Group: 239.1.1.1, Max Resp: 1 s}}
    tables: {"rA: 239.1.1.1": {set: [[timer, LMQT 2 s]]}}
  - caption: h2 still wants the stream and answers. The timer jumps back to GMI and nothing is interrupted.
    send:
      - {path: [h2, sw, rA], label: "IS_EX {}", color: "#2b8a3e"}
    tables: {"rA: 239.1.1.1": {set: [[timer, GMI 260 s]]}}
  - caption: Later h2 leaves too. rA sends two group-specific queries a second apart; nobody answers, and after 2 s it stops forwarding.
    send:
      - {path: [h2, sw, rA], label: "TO_IN {}", color: "#c92a2a"}
      - {path: [rA, sw], label: "Query ×2, 1 s apart", color: "#1c7ed6", at: 1.4}
    tables: {"rA: 239.1.1.1": {set: [[timer, expired · stop]]}}
```

```quiz
question: "rA is 192.168.10.1 and rB is 192.168.10.2. Which is the IGMP querier, and what happens if it fails?"
choices:
  - text: "rA, the lower address; rB takes over once its Other Querier Present timer (255 s by default) expires"
    correct: true
    why: "A router that hears a query from a lower address goes Non-Querier and waits; silence lets it resume."
  - text: "rB, the higher address; rA takes over at once"
    why: "IGMP elects the lowest address, and takeover waits for the timer."
  - text: "Both keep querying; hosts answer the first one"
    why: "Election exists so hosts aren't asked twice."
```

```quiz
question: "Why does a leave cost about 2 seconds by default?"
choices:
  - text: "The router sends 2 group-specific queries 1 s apart before it stops, in case another host still wants the group"
    correct: true
    why: "LMQT = LMQI × LMQC = 1 s × 2. Shortening LMQI speeds up channel changes but risks cutting off a slow host."
  - text: "The host waits 2 s before sending its leave"
    why: "The leave goes out immediately; the wait is on the router."
  - text: "PIM needs 2 s to prune the branch"
    why: "This is the last-hop IGMP timer; PIM pruning happens upstream afterwards."
```

## MLDv2: the IPv6 equivalent

IPv6 replaces IGMP with **MLD**. MLD is carried inside Internet Control Message Protocol version 6
(ICMPv6), rather than in its own IP protocol number (RFC 3810). Every MLDv2 packet is sent from the
host's or router's **link-local (`fe80::`) address**. It has **Hop Limit 1** and the IPv6 **Router
Alert** Hop-by-Hop option. Using link-local addresses means MLD works even before a host acquires a global IPv6 address.

| Feature | IGMPv3 (RFC 3376) | MLDv2 (RFC 3810) |
|---|---|---|
| Transport | IPv4 protocol 2 | ICMPv6 (IPv6 next header 58) |
| Query message | Type `0x11` to `224.0.0.1` (general) or group | ICMPv6 Type `130` to `ff02::1` (general) or group |
| Report message | Type `0x22` to `224.0.0.22` | ICMPv6 Type `143` to `ff02::16` |
| Source address | Interface IPv4 address | Link-local `fe80::` address |
| Querier election | Lowest IPv4 address | Lowest link-local IPv6 address |
| Filter modes & timers | `INCLUDE` / `EXCLUDE`, same formulas | Identical (`QI=125 s`, `MRT=10 s`, `QRV=2`) |

<details class="deeper"><summary>Going deeper: MLDv1, and why IPv6 can't live without MLD</summary>

MLD version 1 (RFC 2710) is the IPv6 copy of IGMPv2: a query (ICMPv6 type 130), a report sent to
the group (type 131) and a **Done** message to `ff02::2` (type 132), with report suppression and no
source lists. MLDv2 keeps type 130 for its longer query and adds the type 143 report. The
compatibility rules match IGMP's: one MLDv1 host puts its group into "any source" mode.

IPv6 depends on multicast for its own plumbing. Neighbour Discovery, which replaces ARP, sends its
address lookups to a **solicited-node** group: `ff02::1:ff` followed by the low 24 bits of the
target's unicast address. Every IPv6 host joins one such group per address, and announces it with
MLD. A host with three addresses on one link therefore reports up to three solicited-node groups
(fewer when the low 24 bits match). If MLD snooping drops those reports, neighbour lookups fail and
plain unicast IPv6 breaks.

</details>

```show
title: MLDv2 elects by link-local address
text: Step through two IPv6 routers on the LAN electing an MLD querier.
simplifies: rA's link-local is fe80::99 and rB's is fe80::10, matching the question below.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
start:
  ports: {rA:sw: {text: "fe80::99", tone: info}, rB:sw: {text: "fe80::10", tone: info}}
simulate:
  - caption: Both send MLDv2 General Queries, ICMPv6 type 130, from their link-local addresses to ff02::1, with Hop Limit 1.
    send:
      - {path: [rA, sw], label: "Query fe80::99", color: "#1c7ed6", pdu: {proto: MLDv2 Query, Type: "130", Source: "fe80::99", Destination: "ff02::1", Hop Limit: "1"}}
      - {path: [rB, sw], label: "Query fe80::10", color: "#1c7ed6", pdu: {proto: MLDv2 Query, Type: "130", Source: "fe80::10", Destination: "ff02::1", Hop Limit: "1"}}
  - caption: rA hears a lower link-local address, fe80::10, and becomes Non-Querier. Global addresses play no part.
    send:
      - {path: [rB, sw, rA], label: "Query fe80::10", color: "#1c7ed6"}
    ports: {rA:sw: {text: Non-Querier, tone: muted}, rB:sw: {text: Querier, tone: ok}}
  - caption: h1 reports with an MLDv2 report, ICMPv6 type 143, sent to ff02::16, all MLDv2 routers.
    send:
      - {path: [h1, sw, rB], label: MLDv2 Report, color: "#2b8a3e", pdu: {proto: MLDv2 Report, Type: "143", Destination: "ff02::16", Group: "ff05::1:1", Record: TO_EX (4)}}
```

## IGMP and MLD snooping on switches

An Ethernet switch learns unicast MAC addresses by inspecting the **source MAC** of every incoming
frame. A multicast group MAC (`01:00:5e:…` or `33:33:…`) is *never* used as a source MAC. So an
unmanaged switch has no idea which ports want a group. It floods every multicast frame out of every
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
is querying, hosts stop sending periodic reports, and the switch's MDB entries age out. Then either
multicast traffic is silently blackholed, or the switch falls back to flooding. On a Layer 2-only VLAN
with no multicast router, the switch itself must be enabled as an **IGMP snooping querier**.

<details class="deeper"><summary>Going deeper: what snooping switches do beyond the basic table</summary>

Snooping switches forward host reports only to router ports, not to other hosts (RFC 4541 §2.1.1).
In IGMPv2 that silently changes the protocol: hosts no longer hear each other's reports, so report
suppression stops working and every host answers, which is what the switch needs anyway.

Traffic for groups nobody has reported (unregistered multicast) is a policy choice. Some switches
flood it to all ports, some send it only to router ports; RFC 4541 asks that 224.0.0.0/24 always be
flooded, because routing protocols such as Open Shortest Path First (OSPF) and PIM hellos use it
without any IGMP report.

On a port with a single host, a switch can stop forwarding the moment it sees a leave (often called
**fast leave** or immediate leave), skipping the group-specific queries. On a port shared by
several hosts behind another switch, that cuts off the others, so it is safe only on edge ports.

When the snooping querier is a switch, it needs an IP address in the VLAN for the source of its
queries. If a real router later appears with a lower address, the normal election makes the router
the querier.

</details>

```show
title: Snooping builds the switch's MDB
text: Step through sw learning a router port and a member port, then aging out when queries stop.
simplifies: One VLAN, one group; ageing is folded into one step.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "sw: MDB":
    columns: [group, ports]
    rows: []
simulate:
  - caption: rA's General Query arrives on sw's port toward rA, so sw marks that port as a router port.
    send:
      - {path: [rA, sw], label: General Query, color: "#1c7ed6"}
    ports: {sw:rA: {text: router port, tone: info}}
  - caption: h1 reports 239.1.1.1. sw records the group on h1's port and forwards the report toward the router port.
    send:
      - {path: [h1, sw, rA], label: "Report 239.1.1.1", color: "#2b8a3e"}
    tables: {"sw: MDB": {set: [[239.1.1.1, "h1's port"]]}}
  - caption: Data for 239.1.1.1 goes only to h1. h2 and h3 receive nothing.
    send:
      - {path: [rA, sw, h1], label: "239.1.1.1 data", color: "#e8590c"}
    ports: {sw:h2: {text: nothing, tone: muted}, sw:h3: {text: nothing, tone: muted}}
  - caption: If nobody queries, h1 never refreshes its report. The MDB entry ages out and the stream stops reaching h1, minutes after it worked.
    tables: {"sw: MDB": {del: [239.1.1.1]}}
    send:
      - {path: [rA, sw, h1], label: "239.1.1.1 data", color: "#e8590c", drop: no MDB entry}
```

```quiz
question: "Why does an IGMP snooping switch need a querier on the VLAN?"
choices:
  - text: "It only listens to reports; without queries, hosts stop reporting and its entries age out"
    correct: true
    why: "Snooping is eavesdropping. Periodic queries keep the reports, and so the MDB, fresh."
  - text: "The querier tells the switch which ports to use"
    why: "Queries mark the router port, but member ports come from host reports."
  - text: "Switches can't forward multicast without a router"
    why: "They can, within the VLAN; the problem is stale membership, not forwarding."
```

```quiz
question: "Why can't a switch learn group membership the way it learns unicast MACs?"
choices:
  - text: "A group MAC never appears as a source MAC, which is what MAC learning reads"
    correct: true
    why: "Without snooping, the switch has no idea who wants the group and floods it like broadcast."
  - text: "Group MACs are too long for its table"
    why: "They are ordinary 48-bit MACs; they just never appear as a source."
  - text: "Multicast frames have no destination MAC"
    why: "They have one, the group MAC; the switch just never sees it as a source."
```

## What goes wrong and how you'd see it

- **No querier on a snooping VLAN:** Streams work for a few minutes after a host's initial unsolicited
  report. Then they abruptly freeze: the switch's MDB entries expire, because no periodic queries
  prompted fresh reports.
- **IGMPv2 host downgrading a group:** One legacy IGMPv2 receiver forces the router into version 2
  compatibility mode for that group, breaking source-specific filtering for newer IGMPv3 hosts on the
  same LAN.
- **Excessive leave latency:** The default 2-second leave latency causes noticeable bandwidth overlap
  when many Internet Protocol Television (IPTV) viewers zap channels rapidly. Overly aggressive `LMQI`
  tuning causes false drops when busy hosts miss the tiny response window.
- **IPv4 MAC aliasing on hardware switches:** Switches that snoop by 48-bit MAC instead of 32-bit IP
  group leak traffic between two groups that share the low 23 bits (such as `239.1.1.1` and
  `239.129.1.1`).

## Seen in a running lab

In `mcast-igmp-mld`, Task 1 turns on IGMP on `r1`'s LAN interface `eth2` with a 30-second query
interval. A capture on that interface during one query round shows both kinds of report:

```text
r1# tcpdump -lni eth2 -c3 -vv igmp
...
IP (tos 0xc0, ttl 1, id 0, offset 0, flags [DF], proto IGMP (2), length 40, options (RA))
    192.168.2.10 > 224.0.0.22: igmp v3 report, 1 group record(s) [gaddr 239.1.1.1 is_ex { }]
IP (tos 0xc0, ttl 1, id 0, offset 0, flags [DF], proto IGMP (2), length 32, options (RA))
    192.168.2.11 > 239.1.1.2: igmp v2 report 239.1.1.2
```

Both reports have TTL 1 and the Router Alert IP option (`options (RA)`), and both are IP protocol 2.
`h1` (`192.168.2.10`) answers in version 3, to `224.0.0.22`, with one group record: `is_ex { }` is
MODE_IS_EXCLUDE with an empty source list, "any source". `h2` (`192.168.2.11`) answers in version 2,
sent to the group itself, with no source information at all. (The first packet of the capture, a
report from `r1`'s own kernel about the groups it listens on, is trimmed.) What `r1` keeps:

```text
r1# show ip igmp interface
Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
eth1               mtrc      192.168.1.1  3    other        192.168.1.1     --:--:--  00:00:27
eth2                 up      192.168.2.1  3    local        192.168.2.1     00:00:01  00:00:06
lo                 mtrc       10.255.0.1  3    other         10.255.0.1     --:--:--  00:00:27

r1# show ip igmp groups
Total IGMP groups: 2
Watermark warn limit(Not Set): 0
Interface        Group           Mode Timer    Srcs V Uptime
eth2             239.1.1.2       ---- 00:01:04    1 2 00:00:05
eth2             239.1.1.1       EXCL 00:01:06    1 3 00:00:03
```

On `eth2`, `r1` runs version 3 and is the querier (`local`); `Query Timer` counts down to its next
general query. On the other interfaces IGMP is off. `mtrc` means FRR opened a socket there only to
answer multicast traceroute (mtrace). In the group table, `239.1.1.1` is in exclude mode (`EXCL`)
with version 3. `239.1.1.2` has no filter mode (`----`) and `V 2`: one IGMPv2 member puts that group,
and only that group, into version 2 compatibility. Each `Timer` started at
the group membership interval, 70 s with this query interval, and counts down until the next report.

## Check your understanding

1. Which Ethernet MAC address does `239.130.5.10` map to, and name one other IPv4 group that maps to
   the exact same MAC.

   <details class="deeper"><summary>Answer</summary>

   The low 23 bits of `239.130.5.10` come from `.130` (`10000010` → drop top bit → `0000010` = `02`),
   `.5` (`05`), and `.10` (`0a`), giving `01:00:5e:02:05:0a`. Any group with the same low 23 bits maps
   to it, for example `239.2.5.10` or `224.2.5.10`.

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
- `mcast-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 5771](https://www.rfc-editor.org/rfc/rfc5771): IANA guidelines for IPv4 multicast address assignments (224.0.0.0/4 and its blocks); §3, §6, §9: the GLOP block 233.0.0.0–233.251.255.255 and AD-HOC Block III 233.252.0.0/14
- [RFC 3180](https://www.rfc-editor.org/rfc/rfc3180): GLOP addressing from 16-bit AS numbers
- [RFC 2365](https://www.rfc-editor.org/rfc/rfc2365): administratively scoped IP multicast (239.0.0.0/8)
- [RFC 4607](https://www.rfc-editor.org/rfc/rfc4607): source-specific multicast (232.0.0.0/8)
- [RFC 4291 §2.7](https://www.rfc-editor.org/rfc/rfc4291#section-2.7): IPv6 multicast address flags and scopes; §2.7.1: solicited-node multicast addresses
- [RFC 3306](https://www.rfc-editor.org/rfc/rfc3306) and [RFC 3956](https://www.rfc-editor.org/rfc/rfc3956): unicast-prefix-based and embedded-RP IPv6 groups
- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112#section-6.4): IGMPv1, and mapping IPv4 groups onto Ethernet addresses
- [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464#section-7): mapping IPv6 groups onto Ethernet addresses (`33:33`)
- [RFC 2113](https://www.rfc-editor.org/rfc/rfc2113): the IP Router Alert option
- [RFC 2236](https://www.rfc-editor.org/rfc/rfc2236): IGMP version 2 (Leave Group, group-specific queries, querier election)
- [RFC 3376](https://www.rfc-editor.org/rfc/rfc3376): IGMP version 3; §4.1: the version 3 query (Max Resp Code, S flag, QRV, QQIC, source list); §4.2.12: filter modes and group records; §6.4.2 and §6.6.2: leave handling and querier election, lowest address wins; §7.2–7.3: host and router compatibility, Older Version Host Present timer; §8: timer defaults and formulas
- [RFC 2710](https://www.rfc-editor.org/rfc/rfc2710) and [RFC 3810](https://www.rfc-editor.org/rfc/rfc3810): MLD versions 1 and 2, ICMPv6 types 130, 131, 132 and 143
- [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541): IGMP and MLD snooping switches; §2.1.1–2.1.2: reports forwarded only to router ports; unregistered traffic and 224.0.0.0/24 flooding
- [Juniper Junos, `immediate-leave` (IGMP snooping, QFX Series)](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/configuration-statement/immediate-leave-igmp-snooping-qfx-series.html): use only with one IGMPv2 host on the interface
- [FRR source, pimd/pim_cmd_common.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_cmd_common.c): `show ip igmp interface` prints `mtrc` for an interface whose IGMP socket is mtrace-only
