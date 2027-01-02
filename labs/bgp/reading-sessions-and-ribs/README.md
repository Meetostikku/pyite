# BGP sessions, messages, and the RIB pipeline

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the protocol separately run networks use to
tell each other which addresses they can reach, and through which other networks. The BGP basics
lesson, `bgp-primer`, tells its story: what it replaced, the problem it solved, and where it came
from.

Each independently run network is an Autonomous System (AS). A session between routers in two
different ASes is external BGP (eBGP); a session between two routers of the same AS is internal BGP
(iBGP). Most of this lesson uses eBGP between two neighboring ASes.

**What this lesson is about.** Before a BGP router can forward a single packet to another network,
two routers must set up a reliable session and agree on what features they support. Then every route
passes through a strict pipeline of tables and policies. This lesson takes that machinery apart,
from the bytes on the wire to the three Routing Information Bases (RIBs) inside each router.

**Where the session came from.** Kirk Lougheed of Cisco and Yakov Rekhter of International
Business Machines (IBM) wrote the first BGP specification, Request for Comments (RFC) 1105, in June
1989. The Exterior Gateway Protocol (EGP) that BGP replaced had its own specification, RFC 904, from
1984. Lougheed and Rekhter ran BGP over the Transmission Control Protocol (TCP), and noted that a
message-passing protocol might have suited BGP better. The next two paragraphs tell how that choice
held up.

**Was TCP the right choice?** Some members of the Internet Engineering Task Force (IETF) doubted it,
so in 1991 the BGP working group answered with experience from live networks. One real problem had
turned up. CA\*Net was a ring of 10 routers joined by 56 kbit/s links that were often congested. BGP
packets were dropped, TCP had to resend them, and routes settled slowly.

The group's answer was that any transport loses packets on a congested link, so a different one would
not have helped. Marking BGP packets, and telling the routers to try not to drop them, solved the
problem completely ([RFC 1266 §9](https://www.rfc-editor.org/rfc/rfc1266.html#section-9)).

**How the session grew.** The Capabilities parameter dates from 2000
([RFC 2842](https://www.rfc-editor.org/rfc/rfc2842.html), since replaced by RFC 3392 and then
RFC 5492). Enke Chen of Redback Networks wrote the ROUTE-REFRESH specification, RFC 2918, the same
year.

**Where this lesson fits.** This is the module's second lesson, after `bgp-primer`, and the
reading behind the eBGP fundamentals labs: `bgp-ebgp-fundamentals-fsm-session` brings a session up,
`bgp-ebgp-fundamentals-timers-liveness` tests its timers, and `bgp-ebgp-fundamentals-export-rib`
and `bgp-ebgp-fundamentals-import-rfc8212` follow routes through the three RIBs.

## Before you start

- The BGP basics lesson: what an AS is, what a BGP route carries, and why policy decides which routes are used.
- The Transmission Control Protocol (TCP): the three-way handshake (SYN, SYN-ACK, ACK), acknowledgments
  and retransmission.
- Routing inside one network: the idea of a protocol that shares a map of links, such as Open Shortest
  Path First (OSPF).

## Why BGP rides on TCP

Routing inside one network is done by Interior Gateway Protocols (IGPs) such as OSPF and Intermediate System to Intermediate System (IS-IS). OSPF rides directly on
Internet Protocol (IP) as protocol 89, and IS-IS sits directly on the link layer. Each builds its own
machinery to make its updates reliable: OSPF acknowledges and retransmits link-state advertisements
([RFC 2328 §13.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-13.5) and
[§13.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-13.6)), and IS-IS has its own update
reliability procedure (ISO 10589 §7.3.17, reproduced in [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142.html)).

BGP made the opposite choice: it runs on top of **TCP** port
**179** (RFC 4271 §3).

To see what TCP takes over, look at what BGP's predecessor did for itself. The Exterior Gateway
Protocol (EGP, RFC 904, 1984) sat directly on IP, as protocol number 8
([IANA](https://www.iana.org/assignments/protocol-numbers/protocol-numbers.xhtml)), and did its own
bookkeeping. Every EGP command and reply carried
a sequence number, and a gateway resent its commands on its own timers when no answer came.

Routes
were pulled, not pushed: a gateway sent its neighbor a Poll and got back an Update listing the
networks it could reach, and a neighbor accepted a Poll no more often than once every 2 minutes.

The first BGP specification, RFC 1105, handed all of that to a reliable transport. Running over one,
it says, removes the need for BGP's own fragmentation, retransmission, acknowledgment and sequencing.
The authors picked TCP because almost every commercial router and host already had it.

**Open a TCP connection, send the whole table once, then send only the changes.** That one decision is why the messages in the rest of this
lesson have no sequence numbers or acknowledgments. The lesson's own reading is that it is also why
BGP needs a state machine and timers of its own on top.

```show
title: Polling over IP, then a table over TCP
text: Step through EGP's polling and then BGP's one TCP connection between two gateways.
simplifies: One route and two gateways; EGP's Hello exchange and BGP's OPEN and KEEPALIVE messages are left out.
stage:
  nodes:
    g1: {at: [80, 130], label: gateway 1}
    g2: {at: [520, 130], label: gateway 2}
  links: [g1-g2]
tables:
  "gateway 1: how routes arrive":
    columns: [protocol, how, who resends a lost message]
    rows: []
simulate:
  - caption: EGP. Gateway 1 polls gateway 2, which answers with an Update listing the networks it can reach. A neighbor accepts a Poll at most every 2 minutes.
    send:
      - {from: g1, to: g2, label: "EGP Poll (seq n)", color: "#1c7ed6"}
      - {from: g2, to: g1, label: "EGP Update (seq n)", color: "#1c7ed6", at: 0.6}
    tables: {"gateway 1: how routes arrive": {set: [[EGP, "ask, then wait for an Update", "EGP itself: sequence numbers and timers"]]}}
  - caption: An EGP message lost on the wire is EGP's problem. Gateway 1 must notice on its own timer and send the Poll again.
    send: [{from: g1, to: g2, label: "EGP Poll (seq n+1)", color: "#e8590c", drop: lost}]
  - caption: BGP (RFC 1105, 1989). The gateways open one TCP connection to port 179, and each sends its whole table once. TCP resends anything lost.
    send: [{from: g2, to: g1, label: "BGP: whole table", color: "#2b8a3e"}]
    tables: {"gateway 1: how routes arrive": {set: [[BGP, "whole table once, then changes", TCP]]}}
  - caption: After that, BGP sends only what changes, when it changes, and no polling. Today's BGP-4 still works this way on TCP port 179.
    send: [{from: g2, to: g1, label: "BGP UPDATE: one change", color: "#2b8a3e"}]
```

That choice solves three problems at once. First, TCP handles segmentation, ordering, and
retransmission, so BGP can send a full Internet table of a million routes without inventing its
own reliability layer. Second, BGP peers do not have to be directly connected; any two routers
with IP reachability can open a TCP connection. Third, once the table is synchronized, BGP sends
only small KEEPALIVE messages until something changes — no periodic flooding.

The choice has two costs. TCP can't see a silent failure while no data is moving: its own keepalive
is optional and off by default ([RFC 9293 §3.8.4](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.4)),
and BGP does not use it (RFC 4271 §4.4). And two routers
that try to peer with each other at the same moment can open two competing TCP connections. BGP
adds its own liveness timers, state machine and collision rules to handle both; later sections explain
each. (The Introduction tells how the choice of TCP held up in early networks.)

**The cost of sending only changes.** Because BGP sends only changes, a withdrawal that goes missing
is not repeated, so the stale route can stay (the lesson's own reasoning). In 2014, checking for
missing withdrawals typically meant offline, manual work
([RFC 7313 §1](https://www.rfc-editor.org/rfc/rfc7313.html#section-1)). That RFC's Enhanced Route
Refresh lets a router mark the start and the end of a complete resend. The receiver marks the peer's
routes as stale and, at the end marker, removes any that were not sent again
([RFC 7313 §4](https://www.rfc-editor.org/rfc/rfc7313.html#section-4)).

<details class="deeper"><summary>Going deeper: the TCP connection under a BGP session</summary>

Both peers may try to connect: each one can open a TCP connection to the other's port 179 from a
random high source port, and each also listens on 179. If both try, one attempt may win the race
and the other fail or be closed by collision resolution (later in this lesson). So in a capture one router's
source port is 179 and the other's is something like 51544. Which router gets which depends on
timing or, when both attempts complete, on the collision rule.

- **How big is "a full table"?** In January 2026 the IPv4 default-free table (the table of a router
  that uses no default route) held between
  1,040,000 and 1,050,000 entries (Geoff Huston, "BGP in 2025"). The first burst of BGP UPDATE
  messages is therefore large, and TCP's windowing and congestion control pace it. A slow
  receiver shows up as a full TCP receive window, not as a BGP error.
- **Protecting the TCP session.** Anyone who can inject a forged TCP reset can tear down a BGP
  session ([RFC 4953 §2.2](https://www.rfc-editor.org/rfc/rfc4953.html#section-2.2)).

  RFC 7454 §5
  describes two defenses. The first is a TCP Message Digest 5 (MD5) signature on every
  segment (RFC 2385, now obsoleted by the TCP Authentication Option, RFC 5925). The second is the
  **Generalized TTL Security Mechanism** (GTSM, RFC 5082). Both peers send with an IP Time to Live
  (TTL) of 255. Each drops anything from its directly connected peer that arrives with a TTL below
  255, so a packet from even one hop further away can't reach BGP at all.
- **Why not User Datagram Protocol (UDP) or raw IP?** That would have meant inventing
  reliability again, the job EGP did for itself (see above). On TCP, BGP has no sequence numbers,
  acknowledgments or retransmission of its own.

</details>

```show
title: TCP first, then BGP
text: Step through two eBGP neighbors opening a session, from a capture of the fsm-session lab.
simplifies: TCP acknowledgments are left out. These two routers have no routes to send yet, so the table they send is empty.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-fsm-session, VM run after Task 2, capture on r1 e1-1"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
simulate:
  - caption: "r1 opens an ordinary TCP connection: destination port 179, and a random source port, 43237 in this run. From now on TCP handles ordering and retransmission."
    send:
      - {from: r1, to: r2, label: "SYN to port 179", time: "0 ms", color: "#1c7ed6", pdu: {proto: TCP SYN, Source port: 43237 (random), Dst port: "179"}, tag: [Dst port]}
      - {from: r2, to: r1, label: "SYN-ACK", time: "+2.4 ms", color: "#1c7ed6", pdu: {proto: TCP SYN-ACK, Source port: "179", Dst port: "43237"}}
  - caption: "Over that connection each side sends OPEN with its AS, hold time and router ID."
    send:
      - {from: r1, to: r2, label: "OPEN: AS 65001, hold 90 s", time: "+7.7 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, Version: "4", My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}, tag: [My AS, Hold time]}
      - {from: r2, to: r1, label: "OPEN: AS 65002, hold 90 s", time: "+8.3 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, Version: "4", My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}, tag: [My AS, Hold time]}
  - caption: "A KEEPALIVE each way accepts the other's OPEN, and the session is up, 20 ms after the first SYN."
    send:
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+9.6 ms", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+19.5 ms", color: "#2b8a3e"}
  - caption: "Each side sends its whole table once, in UPDATEs, ending with End-of-RIB. Here the tables are empty, so End-of-RIB is all that crosses. On the Internet the same step is a million routes in one long TCP stream."
    send:
      - {from: r1, to: r2, label: "End-of-RIB (empty UPDATE)", time: "+4.0 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Length: 23 bytes, NLRI: none}}
      - {from: r2, to: r1, label: "End-of-RIB (empty UPDATE)", time: "+5.5 s", color: "#2b8a3e"}
  - caption: "After that BGP is silent except for small KEEPALIVEs, here every 30 s, which prove the peer is alive when no data is moving."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: still here", time: "+30.0 s", color: "#868e96", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r1, to: r2, label: "KEEPALIVE: still here", time: "+30.1 s", color: "#868e96"}
```

```quiz
question: "Why does BGP add its own KEEPALIVE and hold timer when TCP is already reliable?"
choices:
  - text: "TCP can't notice a silent failure while no data is moving, so BGP needs its own liveness check"
    correct: true
    why: "After the initial table, BGP may send nothing for hours. KEEPALIVEs and the hold timer catch a dead peer."
  - text: "TCP loses packets, and KEEPALIVEs resend them"
    why: "TCP itself retransmits lost data; KEEPALIVEs carry no routes."
  - text: "KEEPALIVEs refresh the routing table periodically"
    why: "BGP never re-floods its table on a timer; it sends changes only."
```

## The 19-byte BGP header and four messages

Every BGP message starts with the exact same **19-byte common header** (RFC 4271 §4.1):

```figure
type: header
title: BGP common header, the start of every BGP message
note: "Layout from RFC 4271 §4.1."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, about: "Total message length in bytes, header included", highlight: true}
  - {name: Type, bits: 8, about: "Message type: 1 OPEN, 2 UPDATE, 3 NOTIFICATION, 4 KEEPALIVE"}
```

| Field | Size | Purpose |
|---|---|---|
| **Marker** | 16 bytes | All ones (`0xff` repeated 16 times) for framing and legacy authentication compatibility |
| **Length** | 2 bytes | Total message length in bytes, including the 19-byte header (19 to 4,096 bytes; up to 65,535 with Extended Messages, RFC 8654) |
| **Type** | 1 byte | `1` = `OPEN` (the BGP OPEN message), `2` = `UPDATE`, `3` = `NOTIFICATION`, `4` = `KEEPALIVE` (`5` = `ROUTE-REFRESH`, RFC 2918) |

Because TCP is a byte stream with no message boundaries, the **Length** field tells the receiver
where one BGP message ends and the next begins.

### OPEN (Type 1): introducing yourself

Right after the TCP three-way handshake finishes, each peer sends an **`OPEN`** message
carrying six fields after the common header (RFC 4271 §4.2). The list after the figure explains five of
them; the sixth, Optional Parameters Length, only gives the size of the last:

```figure
type: header
title: BGP OPEN message body, sent by r1
note: "Layout from RFC 4271 §4.2."
fields:
  - {name: Version, bits: 8, value: 4, about: "BGP protocol version, always 4"}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65001, about: "The sender's AS number (23456 if it needs 4 bytes)"}
  - {name: Hold Time, bits: 16, value: 90, about: "Seconds the sender proposes to wait between messages", highlight: true}
  - {name: BGP Identifier, bits: 32, value: "10.255.0.1", about: "The sender's router ID"}
  - {name: Optional Parameters Length, short: Opt Parm Len, bits: 8, about: "Length in bytes of the optional parameters"}
  - {name: Optional Parameters, bits: var, about: "Capabilities the sender supports, as type-length-value entries"}
```

- **Version (1 byte):** Always `4` for BGP-4.
- **My Autonomous System (2 bytes):** The sender's Autonomous System Number (ASN). A sender with a
  4-byte ASN (such as `4200000001`) puts the placeholder **`23456`** (`AS_TRANS`) in this 2-byte
  field. Its real 32-bit ASN travels inside an Optional Parameter (RFC 6793).
- **Hold Time (2 bytes):** Proposed maximum seconds between messages (`0`, or `3` to `65535`).
- **BGP Identifier (4 bytes):** The sender's 32-bit router ID, formatted like an IPv4 address
  (for example, `10.255.0.1`). It must be non-zero, and two routers in the same AS must not share
  one; RFC 6286 relaxed the old rule so two eBGP peers in different ASes may.
- **Optional Parameters (variable):** Type-Length-Value (TLV) entries, almost always **Capabilities**
  (Parameter Type `2`, RFC 5492).

Capabilities let modern BGP add features without bumping the protocol version past `4`. Common
capabilities you will see in captures include Multiprotocol Extensions (Code `1`, RFC 4760), Route
Refresh (Code `2`, RFC 2918), Extended Next Hop (Code `5`, RFC 8950), Graceful Restart (Code `64`,
RFC 4724), 4-Octet ASN (Code `65`, RFC 6793), and Additional Paths (Code `69`, RFC 7911).

Without capabilities, adding a feature is hard. Agreeing on a new version number works by trial and
error: try a version, get refused, open the connection again (RFC 4271 §7). And the original BGP-4
rules made a router end the session when it met an optional parameter it didn't recognize.

The Capabilities parameter was added so that a router could announce something new without losing the
session. Today a router must ignore a capability it doesn't know and keep the session up (RFC 5492 §3).
So an old router and a new one can still peer, and each does without what the other lacks.

<details class="deeper"><summary>Going deeper: how capability negotiation really works</summary>

A capability is advertised, never requested. Each side lists what it supports in its own `OPEN`; a
feature is used on the session only if **both** lists contain it. For per-family capabilities the
match is per family: Multiprotocol Extensions is sent once per Address Family Identifier and
Subsequent Address Family Identifier pair (AFI/SAFI, such as AFI 2 SAFI 1 for IPv6 unicast), and a
family is active only if both sides listed that exact pair.

Each capability is a small record inside Optional Parameter type 2: a 1-byte code, a 1-byte
length, then the value. Multiprotocol Extensions, for example, is `01 04 00 02 00 01`: code 1,
length 4, AFI 2 (IPv6), a reserved byte, SAFI 1 (unicast).

What if a peer doesn't like what it sees? RFC 5492 lets it reply with `NOTIFICATION` code 2
subcode 7 (Unsupported Capability), listing the capability it needs.

In practice FRRouting (FRR),
for one, brings the session up with whatever the two sides have in common and sends Unsupported Capability
only when they have nothing in common (FRR BGP documentation, Capability Negotiation).

The one hard mismatch you'll meet is
a family configured on one side only: the session comes up, but that family carries nothing. FRR
shows the result per family in its neighbor detail as "advertised and received"; Nokia SR Linux lists
the negotiated families on the neighbor.

The old Optional Parameters Length field is one byte, so it caps the parameters at 255 bytes. RFC
9072 says capabilities may foreseeably outgrow that and adds an extended encoding with a 2-byte
length.

</details>

**Worked example:** Router `r1` (`AS 65001`, router ID `10.255.0.1`) opens a session to `r2` with
a 90-second hold time. Its `OPEN` header has `Length = 53` (19-byte header + 10 fixed `OPEN`
bytes + 24 bytes of capabilities), `Type = 1`, `Version = 4`, `My AS = 65001`, `Hold Time = 90`,
and `BGP Identifier = 10.255.0.1`.

### KEEPALIVE (Type 4): the dead-man's switch

A **`KEEPALIVE`** message (RFC 4271 §4.4) is the smallest message in BGP: just the 19-byte common
header with `Length = 19`, `Type = 4`, and zero payload bytes.

Both peers compare their local configured Hold Time against the value received in `OPEN` and
**adopt the smaller number**. If `r1` proposes `9` seconds and `r2` proposes `90` seconds, both
agree on `9` seconds and set their Keepalive Interval to one-third of that (`3` seconds). Proposing
`1` or `2` seconds is illegal and rejected; proposing `0` disables keepalives entirely. Any
incoming `UPDATE` also resets the hold countdown, so keepalives only fill quiet gaps.

The one-third ratio is a recommendation (RFC 4271 §4.4), not a negotiated value: each router
computes its own keepalive interval from the agreed hold time, or uses a configured keepalive if
that is smaller (FRR's source and SR Linux's data model both describe exactly this rule). By the
lesson's own arithmetic, at one third a single lost keepalive is always survived. After two lost in a
row, the third is due just as the hold timer runs out.

Taking the smaller number is a BGP-4 idea. It was added so that both ends of a session run the same
hold timer ([RFC 4271 Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B)).
The timers lab tells how it worked before.

### UPDATE (Type 2): announcing and withdrawing routes

A BGP **`UPDATE`** message carries routing changes in three sections (RFC 4271 §4.3):

```figure
type: header
title: BGP UPDATE message body
note: "Layout from RFC 4271 §4.3."
fields:
  - {name: Withdrawn Routes Length, short: Withdrawn Len, bits: 16, about: "Length in bytes of the withdrawn routes"}
  - {name: Withdrawn Routes, bits: var, about: "Prefixes that are no longer reachable"}
  - {name: Total Path Attribute Length, short: Attr Len, bits: 16, about: "Length in bytes of the path attributes"}
  - {name: Path Attributes, bits: var, about: "Properties shared by every prefix announced in this message", highlight: true}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The prefixes being announced, as length and prefix pairs"}
```

1. **Withdrawn Routes:** Prefixes that are no longer reachable. One `UPDATE` can withdraw many
   prefixes without carrying any path attributes.
2. **Path Attributes:** The properties shared by every announced prefix in this message (`ORIGIN`,
   `AS_PATH`, `NEXT_HOP`, `LOCAL_PREF`, `MED`, communities, and so on). A later section sorts them
   into four kinds.
3. **Network Layer Reachability Information (NLRI):** One or more `(length, prefix)` pairs that
   share that exact bundle of path attributes.

<details class="deeper"><summary>Going deeper: an UPDATE byte by byte</summary>

Each path attribute is encoded as **flags, type, length, value** (RFC 4271 §4.3). The flags byte
has four meaningful bits:

| Bit | Name | Meaning when set |
|---|---|---|
| 0 (high) | Optional | not every router must understand it |
| 1 | Transitive | pass it on even if you don't understand it |
| 2 | Partial | some router on the way didn't understand this optional transitive attribute |
| 3 | Extended Length | the length field is 2 bytes instead of 1 (needed above 255 bytes) |

A prefix in NLRI is encoded as a 1-byte length in bits followed by only as many bytes as that
length needs: `203.0.113.0/24` is `18 CB 00 71` (24 bits, then 3 bytes), and `10.255.0.1/32` is
5 bytes.

Worked example: r2's `UPDATE` for 203.0.113.0/24 with `ORIGIN` IGP, `AS_PATH` 65002 and
`NEXT_HOP` 192.0.2.2, on a session using 4-byte ASNs:

| Piece | Bytes | Encoding |
|---|---|---|
| common header | 19 | marker, length 47, type 2 |
| Withdrawn Routes Length | 2 | 0 |
| Total Path Attribute Length | 2 | 20 |
| `ORIGIN` | 4 | flags `0x40` (well-known transitive), type 1, length 1, value 0 (IGP) |
| `AS_PATH` | 9 | flags `0x40`, type 2, length 6: segment type 2 (`AS_SEQUENCE`), 1 ASN, then 65002 in 4 bytes |
| `NEXT_HOP` | 7 | flags `0x40`, type 3, length 4, 192.0.2.2 |
| NLRI | 4 | `18 CB 00 71` |
| **total** | **47** | |

SR Linux sends these exact flags (a capture of the eBGP fundamentals labs shows `Flags [T]`, `0x40`,
on all three). FRR always sets the Extended Length bit on `AS_PATH`, so from an FRR router that
attribute has flags `0x50` and a 2-byte length field, and the same `UPDATE` is 48 bytes.

An `AS_PATH` is a list of **segments**: an `AS_SEQUENCE` is an ordered list of ASes the route
crossed, and an `AS_SET` (type 1) is an unordered set left behind when a router aggregates routes
from several paths. A segment holds at most 255 ASNs. AS_SETs are on their way out: they blur which AS
a route came from ([RFC 9774 §1](https://www.rfc-editor.org/rfc/rfc9774.html#section-1)), so since
2025 routers must not advertise them unless an operator configures it
([RFC 9774 §3](https://www.rfc-editor.org/rfc/rfc9774.html#section-3)).

**When an UPDATE is malformed.** The original rule was harsh: any error in an `UPDATE` meant a
`NOTIFICATION` code 3 and a torn-down session, dropping every route the peer sent. One bad attribute
injected far away could reset sessions across the Internet, and it did.

In August 2010 the Routing
Information Service of the Réseaux IP Européens (RIPE) Network Coordination Centre, a regional
Internet registry, announced a route carrying an optional attribute that had never been seen on the
Internet before, as part of an experiment. It triggered a bug in some Cisco router models, which
corrupted the announcement, and their peers then dropped the sessions.

RFC 7606 now has routers handle most attribute errors by **treat-as-withdraw**: drop just the
affected prefixes and keep the session. FRR's attribute parser cites RFC 7606 for its
treat-as-withdraw cases. SR Linux counts updates it recovered "through treat-as-withdraw or
attribute-discard" in its neighbor statistics.

**Why the old rule was unfair, and what the new one costs.** Routers pass on an optional transitive
attribute they don't recognize without checking it. So a bad one could cross several networks and
reset sessions only where some router finally read it, far from the fault and in many places at once
([RFC 7606 §1](https://www.rfc-editor.org/rfc/rfc7606.html#section-1)).

Why not just ignore the
whole message? BGP never repeats itself, so routes that are no longer valid could stay in use.
Withdrawing is the safer reading. It still has a cost inside an AS: if only some routers withdraw a
route, they can disagree about the way out, and traffic can loop or vanish. The authors judged that
less of a problem than resetting sessions (RFC 7606 §6).

</details>

Because path attributes appear once per `UPDATE`, BGP **packs** multiple prefixes that share
identical attributes into a single message. Advertising `10.255.0.1/32` and `192.168.1.0/24` with
the same `ORIGIN`, `AS_PATH`, and `NEXT_HOP` takes one `UPDATE`, not two. If you attach a
different community or Multi-Exit Discriminator (MED) to one prefix, BGP must split it into a
separate `UPDATE`.

An empty `UPDATE` with zero withdrawn routes, zero path attributes, and zero NLRI (23 bytes total)
serves as the **End-of-RIB (EoR)** marker (RFC 4724 §2): "I have finished sending my initial
table." It was specified for graceful restart, but the same section recommends sending it in any
case, because knowing that the first exchange is over helps routing converge in general.

### NOTIFICATION (Type 3): closing the door with a reason

When something goes wrong, a router sends a **`NOTIFICATION`** message and closes TCP immediately. The
message carries a 1-byte **Error Code**, a 1-byte **Error Subcode**, and optional diagnostic data
(RFC 4271 §4.5).

| Error Code | Name | Common Subcodes (RFC 4271 §4.5 / RFC 4486) |
|---|---|---|
| `1` | Message Header Error | `1` Not Synchronized, `2` Bad Length, `3` Bad Type |
| `2` | `OPEN` Message Error | `1` Unsupported Version, `2` Bad Peer AS, `3` Bad BGP Identifier, `6` Unacceptable Hold Time |
| `3` | `UPDATE` Message Error | `1` Malformed Attribute List, `3` Missing Well-Known Attribute, `11` Malformed `AS_PATH` |
| `4` | Hold Timer Expired | `0` (no `KEEPALIVE` or `UPDATE` arrived in time) |
| `5` | Finite State Machine Error | `0` (unexpected message for the current state) |
| `6` | Cease (RFC 4486) | `1` Maximum Number of Prefixes Reached, `2` Admin Shutdown, `3` Peer De-configured, `4` Admin Reset, `5` Connection Rejected, `6` Other Configuration Change, `7` Connection Collision Resolution, `8` Out of Resources |

Code 5 originally had no subcodes. RFC 6608 added `1`, `2` and `3` to say which state the
unexpected message arrived in (OpenSent, OpenConfirm or Established).

The data after the subcode
is often useful. FRR, for example, puts the AS number it received into its Bad Peer AS notification
(FRR source, bgp_packet.c). And RFC 9003, which replaced RFC 8203, lets an administrator put a
short text reason in an Admin Shutdown or Admin Reset. The peer should make it visible, for example
in its log ([RFC 9003 §2](https://www.rfc-editor.org/rfc/rfc9003.html#section-2)).

```show
title: A NOTIFICATION closes the door with a reason
text: Step through r2 refusing an OPEN that names the wrong AS, from one VM run.
simplifies: r2 was set to expect AS 65009 from r1, which really is AS 65001. TCP segments are left out; times count from r1's OPEN.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-fsm-session, VM run with peer-as 65009 on r2, capture on r1 e1-1"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (expects 65009)"}]
simulate:
  - caption: "TCP is up, and r1 sends its OPEN: My AS 65001, Hold Time 90 s, BGP Identifier 10.255.0.1."
    send: [{from: r1, to: r2, label: "OPEN: I am AS 65001", time: "0 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}, tag: [My AS]}]
    mark: {r1: {text: "sent OPEN (OpenSent)", tone: info}}
  - caption: "r2 expected 65009. 6.3 ms later it answers with NOTIFICATION code 2 (OPEN Message Error), subcode 2 (Bad Peer AS), and closes TCP straight after it."
    send: [{from: r2, to: r1, label: "refused: Bad Peer AS (NOTIF 2/2)", time: "+6.3 ms", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Length: 21 bytes, Error code: 2 (OPEN Message Error), Subcode: 2 (Bad Peer AS)}, tag: [Error code, Subcode]}]
    mark: {r1: {text: "refused (Idle)", tone: bad}, r2: {text: "wrong AS (Idle)", tone: bad}}
  - caption: "Both ends log it. r1 records the NOTIFICATION it received, r2 the one it sent; SR Linux keeps the last of each with its time, code and subcode."
    mark: {r1: {text: "received: Bad Peer As", tone: bad}, r2: {text: "sent: Bad Peer As", tone: bad}}
  - caption: "A configuration error never fixes itself. In this run r1 tried again 29 s later and got the same answer."
    send:
      - {from: r1, to: r2, label: "OPEN: I am AS 65001", time: "+29.3 s", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "refused: Bad Peer AS (NOTIF 2/2)", time: "+29.3 s", color: "#c92a2a"}
```

```quiz
question: "What does an UPDATE with no withdrawn routes, no attributes and no NLRI mean?"
choices:
  - text: "End-of-RIB: the sender has finished sending its initial table"
    correct: true
    why: "This 23-byte UPDATE is the End-of-RIB marker of RFC 4724."
  - text: "Withdraw every route"
    why: "Withdrawals must list each prefix; an empty list withdraws nothing."
  - text: "A malformed UPDATE that triggers a NOTIFICATION"
    why: "It's legal and has a defined meaning."
```

```quiz
question: "Two prefixes share ORIGIN, AS_PATH and NEXT_HOP, but one carries a community and the other doesn't. How many UPDATEs are needed?"
choices:
  - text: "Two, because one UPDATE carries one set of path attributes for all its NLRI"
    correct: true
    why: "Prefixes are packed together only when every attribute matches."
  - text: "One, because the community is optional"
    why: "Optional or not, it's part of the attribute set, which must be identical."
  - text: "Three: one per prefix and one for the community"
    why: "Communities ride inside an UPDATE; they aren't sent separately."
```

## The six-state BGP Finite State Machine

Every BGP session moves through six states defined in RFC 4271 §8. Reading the current state tells
you immediately which layer is stuck.

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Connect: start / open TCP
  Connect --> Active: TCP fails (in practice)
  Active --> Connect: ConnectRetry expires
  Connect --> OpenSent: TCP up / send OPEN
  Active --> OpenSent: TCP up / send OPEN
  OpenSent --> OpenConfirm: valid OPEN / send KEEPALIVE
  OpenConfirm --> Established: rx KEEPALIVE
  OpenSent --> Idle: NOTIFICATION / error
  OpenConfirm --> Idle: NOTIFICATION / error
  Established --> Idle: NOTIFICATION / hold expired
```

The arrow from Connect to Active shows what SR Linux and FRR do. The RFC's own machine goes from Connect
to Idle when TCP fails, unless its optional DelayOpen timer, which holds back the OPEN message, is
running (RFC 4271 §8.2.2).

- **Idle:** BGP refuses incoming connections and waits for a start event (configuration, manual
  clear, or a restart timer after a max-prefix shutdown).
- **Connect:** The router initiates TCP to port `179` and starts the `ConnectRetry` timer (RFC 4271
  §10 suggests 120 seconds).
- **Active:** The outgoing TCP attempt failed (for example, the peer is unconfigured, firewalled,
  or unreachable), so the router listens passively for an incoming TCP connection until
  `ConnectRetry` expires and it retries. A session toggling between `Connect` and `Active` points to
  a Layer 3 reachability, source-address, Time to Live (TTL), or TCP port 179 problem.
- **OpenSent:** TCP is up. The router has sent `OPEN` and is waiting for the peer's `OPEN`. If
  the peer rejects the AS number or router ID, it replies with `NOTIFICATION` (Code `2`) and drops
  back to `Idle`.
- **OpenConfirm:** Both `OPEN` messages succeeded. The router has sent a `KEEPALIVE` and waits for
  the peer's `KEEPALIVE` to confirm the negotiated parameters.
- **Established:** Both sides confirmed. `UPDATE`, `KEEPALIVE`, and `ROUTE-REFRESH` messages now
  flow.

The state called OpenConfirm is named after a separate message that the KEEPALIVE later replaced.

<details class="deeper"><summary>Going deeper: the missing fifth message</summary>

Why does a KEEPALIVE, of all things, confirm an OPEN? BGP-1 had a fifth
message for that step, called Open Confirm, and a state of the same name. BGP-2 dropped the message in
1990 and let the KEEPALIVE confirm the OPEN instead
([RFC 1163, Appendix 2](https://www.rfc-editor.org/rfc/rfc1163.html#page-28)). The state kept its name.

</details>

<details class="deeper"><summary>Going deeper: the FSM's timers and what each state does with them</summary>

RFC 4271 §10 lists five timers: the state machine of §8 uses the first three, and the update
process of §9.2.1 the last two. Their suggested values (§10):

| Timer | Suggested value | Runs in | When it fires |
|---|---|---|---|
| ConnectRetry | 120 s | Connect, Active | try TCP again |
| Hold | 90 s (4 min while in OpenSent) | OpenSent, OpenConfirm, Established | send `NOTIFICATION` code 4 and drop the session |
| Keepalive | 30 s (one third of Hold) | OpenConfirm, Established | send a `KEEPALIVE` |
| Minimum Route Advertisement Interval (MRAI) | 30 s eBGP, 5 s iBGP | Established | allow the next `UPDATE` for the same prefix to this peer |
| MinASOriginationInterval | 15 s | Established | allow the next change to a route this AS originates |

RFC 4271 gives no reason for the "large" 4-minute hold timer in OpenSent. The lesson's reading is
that the peer's hold time isn't known yet; once both `OPEN`s are in, the negotiated value replaces it.

Implementations differ from the RFC in a few visible ways:

- **FRR:** ConnectRetry defaults to 30 s in its `traditional` profile (10 s in `datacenter`), not
  120. It sends `UPDATE`s with an MRAI of 0 s for both eBGP and iBGP by default. It shows reasons in
  brackets, such as `Idle (Admin)` for a shut-down peer or `Idle (PfxCt)` after maximum-prefix
  tripped.
- **SR Linux:** it keeps the RFC's 120 s ConnectRetry but uses a 5 s MRAI. It shows the session
  state per neighbor, and its neighbor detail reports the last error seen on the session.

After repeated failures a router may also back off. RFC 4271 calls this **DampPeerOscillations**:
an Idle hold time that grows when a session keeps flapping, so a broken peer can't keep the router
busy. The RFC only gives an example (10 flaps in 5 minutes raise the Idle hold time from 0 to
120 s, §8.1.1); the exact logic is up to each implementation.

</details>

```show
title: From Idle to Established, and a hold timer running out
text: Step through one eBGP session coming up and later failing silently, from two runs of the ebgp-fundamentals labs.
simplifies: Two runs joined. The first half is fsm-session (hold time 90 s); the second is timers-liveness, where r1's hold time was 9 s. TCP acknowledgments are left out.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals fsm-session and timers-liveness, VM runs, captures on r1 e1-1"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
start: {mark: {r1: {text: Connect, tone: warn}, r2: {text: "Active (listening)", tone: warn}}}
simulate:
  - caption: "r2 waits in Active, listening on port 179. r1, in Connect, opens a TCP connection to port 179 from a random source port, and r2 accepts."
    send:
      - {from: r1, to: r2, label: "SYN to port 179", time: "0 ms", color: "#1c7ed6", pdu: {proto: TCP SYN, Source port: 43237 (random), Dst port: "179"}, tag: [Dst port]}
      - {from: r2, to: r1, label: "SYN-ACK", time: "+2.4 ms", color: "#1c7ed6"}
    mark: {r1: {text: "TCP up", tone: info}, r2: {text: "TCP up", tone: info}}
  - caption: "TCP is up, so each router sends an OPEN with its AS number, BGP Identifier and proposed hold time, and moves to OpenSent."
    send:
      - {from: r1, to: r2, label: "OPEN: AS 65001, hold 90 s", time: "+7.7 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, Version: "4", My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}, tag: [My AS, Hold time]}
      - {from: r2, to: r1, label: "OPEN: AS 65002, hold 90 s", time: "+8.3 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, Version: "4", My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}, tag: [My AS, Hold time]}
    mark: {r1: {text: OpenSent, tone: warn}, r2: {text: OpenSent, tone: warn}}
  - caption: "Each OPEN is acceptable (the expected AS, different identifiers), so each router agrees on the smaller hold time, sends a KEEPALIVE and waits in OpenConfirm. When the peer's KEEPALIVE arrives, the session is Established."
    send:
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+9.6 ms", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+19.5 ms", color: "#2b8a3e"}
    mark: {r1: {text: Established, tone: ok}, r2: {text: Established, tone: ok}}
  - caption: "Now the second run, with a 9 s hold time and a KEEPALIVE every 3 s. r2's last KEEPALIVE restarts r1's hold timer. Then r2 goes silent with the link still up, so TCP notices nothing."
    send: [{from: r2, to: r1, label: "KEEPALIVE (the last one)", time: "0 s", color: "#2b8a3e"}]
    mark: {r2: {text: silent, tone: bad}}
  - caption: "r1 keeps sending KEEPALIVEs, and TCP keeps resending them, but nothing comes back."
    send: [{from: r1, to: r2, label: "KEEPALIVE, unanswered", time: "+3.0 s", color: "#868e96"}]
  - caption: "9.0 s after r2's last message, r1's hold timer expires. r1 sends NOTIFICATION code 4, Hold Timer Expired, closes the connection, drops what it learned from r2 and goes to Idle, then Connect to try again."
    send: [{from: r1, to: r2, label: "NOTIFICATION 4: hold timer", time: "+9.0 s", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 4 (Hold Timer Expired), Subcode: "0"}, new: [Error code]}]
    mark: {r1: {text: "Idle, then Connect", tone: bad}, r2: {text: silent, tone: bad}}
```

**Connection collision resolution (RFC 4271 §6.8):** If both routers try to connect to port
179 at the same time, two parallel TCP connections form. When a router receives an OPEN message while
another connection to the same peer is in `OpenConfirm`, it compares the 32-bit **BGP Identifiers**
(router IDs). The speaker with the **higher** router ID keeps the TCP
connection *it* initiated; the other connection is closed with `NOTIFICATION` Cease / Connection
Collision Resolution (Code `6`, Subcode `7`).

Collision resolution happens before either side sends routes, so it costs nothing but one closed
TCP connection. If two routers have the same BGP Identifier (legal across ASes since RFC 6286), the
connection opened by the router with the larger AS number survives instead. A capture of a healthy
session start can show exactly this: two SYNs, two `OPEN`s each way, and one connection closed
with Cease subcode 7. That is normal, not a fault.

The BGP Identifier is in the OPEN precisely so that collisions can be detected and settled. The
RFC calls "the higher one wins" a convention and gives no other reason for it. What matters is that
both routers can work out the same answer from the two OPENs, with no extra message.

<details class="deeper"><summary>Going deeper: where the collision rule came from</summary>

The first two versions of BGP had no rule for collisions. BGP-3 added the BGP
Identifier to the OPEN in 1991 precisely to detect and recover from them
([RFC 1267, Appendix 2](https://www.rfc-editor.org/rfc/rfc1267.html#page-30)).

</details>

**eBGP TTL = 1:** By default, eBGP sends TCP segments with an IP TTL of `1`
([RFC 7454 §5.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-5.2)), so sessions only form
across a directly connected link. Peering across multiple hops (such as between loopbacks)
requires explicitly raising the hop limit (`multihop`).

```quiz
question: "Both routers connect at once and both sessions reach OpenConfirm. r1 has router ID 10.255.0.1, r2 has 10.255.0.2. Which connection survives?"
choices:
  - text: "The one r2 initiated, because r2 has the higher router ID"
    correct: true
    why: "The speaker with the higher BGP Identifier keeps its own connection; the other is closed with Cease, Connection Collision Resolution."
  - text: "The one r1 initiated, because lower router IDs win"
    why: "Collision resolution favors the higher ID."
  - text: "Both, for redundancy"
    why: "BGP allows one session per peer pair; the duplicate is closed."
```

```quiz
question: "An eBGP session between two routers' loopbacks, one link apart, stays in Active. What's a likely cause?"
choices:
  - text: "eBGP sends with TTL 1 by default, so packets to the far loopback die after one hop; multihop is needed"
    correct: true
    why: "Reaching a loopback crosses a routing hop. Raising the hop limit lets TCP complete."
  - text: "Loopbacks can't run TCP"
    why: "They can; iBGP uses loopbacks all the time."
  - text: "The hold time is too short"
    why: "Active means TCP never completed; timers come later."
```

## Path attributes and their four categories

Every BGP path attribute carries a 1-byte **Flags** field (RFC 4271 §4.3) that tells a router
whether the attribute is mandatory and what to do if it does not recognize the type code:

| Category | Must appear in every `UPDATE`? | Pass on if unrecognized? | Examples |
|---|---|---|---|
| **Well-known mandatory** | Yes | N/A (every BGP-4 speaker knows them) | `ORIGIN` (1), `AS_PATH` (2), `NEXT_HOP` (3) |
| **Well-known discretionary** | No | N/A | `LOCAL_PREF` (5), `ATOMIC_AGGREGATE` (6) |
| **Optional transitive** | No | Yes (mark Partial bit `P=1`) | `AGGREGATOR` (7), `COMMUNITIES` (8), `EXTENDED_COMMUNITIES` (16), `LARGE_COMMUNITIES` (32) |
| **Optional non-transitive** | No | No (silently drop) | `MULTI_EXIT_DISC` / `MED` (4), `ORIGINATOR_ID` (9), `CLUSTER_LIST` (10), `MP_REACH_NLRI` (14), `MP_UNREACH_NLRI` (15) |

Notice why those categories matter. `COMMUNITIES` is **optional transitive**, so a tag you attach
crosses intermediate routers even if one router does not inspect it. `MP_REACH_NLRI` is
**optional non-transitive** so that a speaker that doesn't support the multiprotocol capabilities
ignores it and doesn't pass it on ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).
`ORIGINATOR_ID` is also optional non-transitive ([RFC 4456 §8](https://www.rfc-editor.org/rfc/rfc4456.html#section-8));
that RFC doesn't say why, and the lesson's reading is that it only matters inside one AS.

```show
title: Transitive or not, crossing an AS
text: Step through a community (optional transitive) and a MED (optional non-transitive) on their way across AS 65002.
simplifies: One router per AS; AS 65002 applies no policy to the route.
stage:
  nodes:
    a: {at: [40, 150], label: "AS 65001"}
    old: {at: [250, 150], label: "AS 65002"}
    c: {at: [460, 150], label: "AS 65003"}
  links: [a-old, old-c]
simulate:
  - caption: AS 65001 sends a route with a community (optional transitive) and a MED (optional non-transitive).
    send: [{from: a, to: old, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, COMMUNITY: "65001:100", MED: 50}, tag: [COMMUNITY, MED]}]
  - caption: The community crosses unchanged; it would even if AS 65002 never looked at it. The MED is non-transitive, so it never leaves the neighboring AS.
    send: [{from: old, to: c, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65001, COMMUNITY: "65001:100", MED: none}, tag: [COMMUNITY, MED]}]
```

```quiz
question: "A router receives an optional transitive attribute it doesn't recognize. What does it do?"
choices:
  - text: "Passes it on unchanged and sets the Partial bit"
    correct: true
    why: "Transitive means carry it onward; Partial records that someone along the way didn't understand it."
  - text: "Drops the whole route"
    why: "Only malformed well-known attributes cause trouble; unknown optional ones are tolerated."
  - text: "Silently removes the attribute"
    why: "That's what happens to optional non-transitive attributes."
```

```quiz
question: "Which attributes must appear in every UPDATE that announces routes?"
choices:
  - text: "ORIGIN, AS_PATH and NEXT_HOP, the well-known mandatory ones"
    correct: true
    why: "Every BGP-4 speaker must understand and expect these three."
  - text: "LOCAL_PREF and MED"
    why: "LOCAL_PREF is well-known discretionary and MED is optional; neither is required."
  - text: "COMMUNITIES"
    why: "Communities are optional transitive."
```

## The three-RIB pipeline and RFC 8212

A BGP router does not dump incoming routes straight into its forwarding table. RFC 4271 §3.2
splits BGP memory into **three logical Routing Information Bases (RIBs)** separated by policy
gates:

```mermaid
flowchart TD
  RX["Peer UPDATE"] --> ARI["Adj-RIB-In<br/>(per peer, raw received)"]
  ARI -->|"import policy"| P2["Phase 2: validity &amp;<br/>best-path selection"]
  P2 --> LOC["Loc-RIB<br/>(best active routes)"]
  LOC --> FIB["Router FIB<br/>(forwarding table)"]
  LOC -->|"export policy"| ARO["Adj-RIB-Out<br/>(per peer, to advertise)"]
  ARO --> TX["Peer UPDATE"]
```

1. **`Adj-RIB-In` (Adjacent RIB In):** One per peer. Holds the raw routes received from that peer
   before your inbound filter runs. Keeping it in memory lets the router re-evaluate inbound policy
   on the fly without dropping TCP (otherwise the router asks the peer to re-send using
   `ROUTE-REFRESH`, RFC 2918).
2. **`Loc-RIB` (Local RIB):** Holds the routes that passed import policy,
   passed Phase 2 validity checks (loop-free `AS_PATH` and reachable `NEXT_HOP`), and won best-path
   selection. Winners compete with static and IGP routes by **route preference / administrative
   distance** to enter the Forwarding Information Base (FIB).
3. **`Adj-RIB-Out` (Adjacent RIB Out):** One per peer. Holds the routes from `Loc-RIB` (and local
   origination) that passed export policy and will be sent to that peer in `UPDATE` messages.

**Keep a copy, or ask again?** When you change an import policy, the router needs the peer's routes as
they were before the old policy ran. A full copy costs memory and processing all the time, for
something that happens rarely: RFC 2918 says policies typically change no more than a couple of
times a day. Its alternative is ROUTE-REFRESH: don't keep the copy, and ask the peer to send its routes again
when you need them ([RFC 2918 §1](https://www.rfc-editor.org/rfc/rfc2918.html#section-1)).

Each choice has a price. The
stored copy works at once and without the peer's help, but takes memory. A refresh saves the memory,
but the peer has to support it and has to send everything again.

<details class="deeper"><summary>Going deeper: how real routers store the three RIBs</summary>

The three RIBs are a model, not a memory layout: RFC 4271 §3.2 leaves it open whether a router keeps
three copies of a route or one copy with pointers. Implementations trade memory against convenience:

- **Adj-RIB-In.** FRR keeps only what passed import policy unless you turn on *soft
  reconfiguration inbound* for a peer, which keeps a full pre-policy copy. Without it, changing an
  import policy makes FRR send a `ROUTE-REFRESH` asking the peer for everything again.

  If the peer doesn't support
  `ROUTE-REFRESH` either, FRR can't re-apply the new policy until the session restarts (FRR source,
  bgp_routemap.c). Holding a pre-policy copy of a full table from several transit peers costs real
  memory, and it is off by default. SR Linux counts routes its import policy rejected
  (`rejected-routes`), which you'll see in `bgp-ebgp-fundamentals-import-rfc8212`.

- **Loc-RIB.** Both keep every candidate path, not just the winner, so that when the best path is
  withdrawn the next one is ready without asking anyone. The `>` (FRR) or "best" flag (SR Linux)
  marks the winner.
- **Adj-RIB-Out.** FRR doesn't format updates separately for every peer when many peers share the
  same export policy: it groups such peers into **update groups** and builds each `UPDATE` once for
  the whole group (FRR BGP documentation, update-groups).
- **Into the forwarding table.** BGP's winner is offered to the router's main routing table, where
  it competes with static and IGP routes by preference. FRR gives eBGP routes an administrative
  distance of 20 and iBGP routes 200; SR Linux gives both a preference of 170. Lower wins on both.

</details>

**RFC 8212 default-deny on eBGP:** Historically, routers accepted and advertised every route on an
eBGP session with no policy attached, and RFC 8212 names software defects and operator
misconfiguration as contributors to route leaks.

RFC 8212 (2017) reversed the default: an eBGP peer without an explicit import policy rejects every incoming
route before `Loc-RIB`, and an eBGP peer without an explicit export policy advertises nothing into
`Adj-RIB-Out`. The RFC covers only eBGP sessions, so iBGP sessions stay open by default. It
doesn't say why; the lesson's reading is that both ends of an iBGP session belong to the same AS.

<details class="deeper"><summary>Going deeper: how FRR and SR Linux apply RFC 8212</summary>

Both lab platforms follow RFC 8212 out of the box. FRR enables it with `bgp ebgp-requires-policy`
(on by default in FRR's `traditional` profile and off in its `datacenter` profile, per the FRR
documentation; the source also turns it off for configurations older than 7.4) and marks a blocked eBGP peer with `(Policy)` in its summary where the
prefix counts would be.

SR Linux enables it with its eBGP default policy (`import-reject-all` and
`export-reject-all`, both `true` by default in its Yet Another Next Generation (YANG) data model), which rejects all imports and exports
until a policy is attached. RFC 8212 §1 explains why it was needed: many implementations then
accepted and announced everything by default.

</details>

```show
title: One route through the three RIBs
text: The same route, 192.168.2.0/24 from r2, on r1 in two runs of the ebgp-fundamentals labs, without and with an import policy.
simplifies: One route; each row is a separate run, one before the import policy exists and one after.
scene:
  type: lanes
  from: "bgp-ebgp-fundamentals-import-rfc8212, VM run before and after Task 1, r1 state"
  lanes: [{before: "no import policy"}, {after: "import-as65002"}]
  slots: [{in: "Adj-RIB-In"}, {imp: "import gate"}, {loc: "Loc-RIB"}, {fib: "route table"}]
simulate:
  - caption: "Without an import policy: r2's UPDATE lands in r1's Adj-RIB-In for 10.0.12.1, exactly as sent, path 65002."
    pins: {now: in}
    mark: {before.in: {text: "received, path 65002", tone: ok}}
  - caption: "RFC 8212's default, import-reject-all, rejects it. r1 keeps the rejected copy, with no flags and Invalid Reason Rejected_Route, so a later policy can be run on it."
    pins: {now: imp}
    mark: {before.imp: {text: "rejected (RFC 8212)", tone: bad}, before.loc: {text: "<>: not used", tone: muted}, before.fib: {text: absent, tone: muted}}
  - caption: "With import-as65002 attached, the same route passes the gate. It's the only path, so it is best: Best,Valid,Used."
    pins: {now: loc}
    mark: {after.in: {text: "received, path 65002", tone: ok}, after.imp: {text: accepted, tone: ok}, after.loc: {text: "u*> Best,Valid,Used", tone: ok}}
  - caption: "Only the Loc-RIB's best path reaches the route table: a bgp route, preference 170, out ethernet-1/1.0."
    pins: {now: fib}
    mark: {after.fib: {text: "bgp, pref 170", tone: ok}}
```

```quiz
question: "An eBGP session is Established and the peer sends 50 routes, but none reach the Loc-RIB. No import policy is configured. Why?"
choices:
  - text: "RFC 8212: with no import policy, an eBGP peer's routes are rejected by default"
    correct: true
    why: "The session is healthy; the block is the default-deny gate between Adj-RIB-In and Loc-RIB."
  - text: "The routes are waiting in the Adj-RIB-Out"
    why: "Adj-RIB-Out holds what you send, not what you receive."
  - text: "The session must be iBGP to accept routes"
    why: "eBGP accepts routes once an import policy permits them."
```

```quiz
question: "Why keep an Adj-RIB-In copy of what a peer sent?"
choices:
  - text: "So inbound policy can be re-run on the stored routes without asking the peer to resend or dropping the session"
    correct: true
    why: "Without the copy, the router needs `ROUTE-REFRESH` to get the routes again."
  - text: "It's the table used for forwarding"
    why: "Forwarding uses the FIB, fed from the Loc-RIB."
  - text: "It stores the best path"
    why: "Best paths live in the Loc-RIB."
```

## What goes wrong and how you see it

- **Stuck in `Active` / `Connect`:** TCP port 179 never completes. Look for a missing neighbor
  statement, wrong peer IP, wrong loopback `update-source`, eBGP TTL=1 across a hop, or a firewall.
- **Flapping between `OpenSent` and `Idle`:** TCP works, but `OPEN` fails. Inspect the last
  `NOTIFICATION` Error Code `2` (for example Subcode `2`, Bad Peer AS).
- **`Established` with zero active routes (`[Rx/Active/Tx]` = `[2/0/2]` or `[0/0/0]`):** The
  session is healthy, so the block is in the RIB pipeline. Check whether an eBGP import or export
  policy is missing (RFC 8212), or whether the prefix failed a prefix-set.
- **Drops right after `Established`:** `OPEN` succeeded, then `UPDATE` processing triggered a
  Cease `NOTIFICATION` (Code `6`), such as Maximum Number of Prefixes Reached (Subcode `1`).

```quiz
question: "A session flaps between OpenSent and Idle. Where do you look first?"
choices:
  - text: "The last NOTIFICATION: TCP works, so the OPEN is being refused, for example with Bad Peer AS (2/2)"
    correct: true
    why: "Reaching OpenSent proves TCP completed. The OPEN exchange is failing."
  - text: "The firewall on port 179"
    why: "A firewall would stop TCP, leaving the session in Active or Connect."
  - text: "The export policy"
    why: "Policy only matters once the session is Established."
```

## Seen in a running lab

The FRR version of the last fundamentals lab, `bgp-ebgp-fundamentals-import-rfc8212-frr`, starts
with the session up and both routers exporting, but no inbound policy yet. On `r1` (AS 65001):

```text
r1# show bgp summary

IPv4 Unicast Summary:
BGP router identifier 10.255.0.1, local AS number 65001 VRF default vrf-id 0
...
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        26        25        4    0    0 00:00:38     (Policy)        2 N/A
```

`V 4` is the BGP version. When the session is up, the `State/PfxRcd` column counts accepted prefixes;
FRR prints `(Policy)` instead when an eBGP neighbor has no inbound policy, the RFC 8212 default-deny.
Outbound, the export policy lets 2 prefixes out (`PfxSnt`). The neighbor detail, trimmed:

```text
r1# show bgp neighbors 10.0.12.1
BGP neighbor is 10.0.12.1, remote AS 65002, local AS 65001, external link
...
  BGP state = Established, up for 00:00:38
  Last read 00:00:02, Last write 00:00:02
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds
...
  Neighbor capabilities:
    4 Byte AS: advertised and received
...
    Route refresh: advertised and received
    Enhanced Route Refresh: advertised and received
    Address Family IPv4 Unicast: advertised and received
...
  Message statistics:
    Inq depth is 0
    Outq depth is 0
                         Sent       Rcvd
    Opens:                  2          1
    Notifications:          0          0
    Updates:                7          9
    Keepalives:            13         13
    Route Refresh:          3          3
    Capability:             0          0
    Total:                 25         26
...
  Inbound updates discarded due to missing policy
  0 accepted, 2 sent prefixes
...
Local host: 10.0.12.0, Local port: 179
Foreign host: 10.0.12.1, Foreign port: 45366
...
```

Here is how to read that output:

- `Established` is the last FSM state.
- The 9 s hold time and 3 s keepalive were set in this series' timers lab; FRR's defaults are 180 s
  and 60 s.
- Each capability line says whether both OPENs carried it.
- The message table counts the four message types plus route refresh and the dynamic capability
  message.
- The TCP lines show this session's connection: r2 opened it from an ephemeral port to r1's
  port 179.
- `Inbound updates discarded due to missing policy` is RFC 8212 again.

The routes did arrive. This peer group has soft reconfiguration on, so FRR keeps a copy of
Adj-RIB-In before policy:

```text
r1# show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
...
     Network          Next Hop            Metric LocPrf Weight Path
 *> 10.255.0.2/32    10.0.12.1                0             0 65002 ?
 *> 192.168.2.0/24   10.0.12.1                0             0 65002 ?

Total number of prefixes 2
```

Neither is in the Loc-RIB (`show bgp ipv4 unicast`) yet. After that lab's Task 1 attaches route-map
`import-as65002` inbound, the summary shows `2` instead of `(Policy)`, and both reach the Loc-RIB:

```text
r1# show bgp ipv4 unicast
...
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.12.0/31     0.0.0.0                  0         32768 ?
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  10.255.0.2/32    10.0.12.1                0             0 65002 ?
...
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.2.0/24   10.0.12.1                0             0 65002 ?
```

Next hop `0.0.0.0` with weight 32768 marks r1's own routes; the two from r2 carry AS path `65002`
and origin `?` (incomplete), because r2 injects them by redistribution.

Step through the four outputs again, with the part to read lit up each time:

```show
title: Reading four outputs, one question each
text: r1 in bgp-ebgp-fundamentals-import-rfc8212-frr, before and after its Task 1.
simplifies: The outputs above, trimmed further to the lines each step reads; headers and most counters are cut.
scene: {type: terminal, host: "r1 (FRR 10.4)", prompt: "r1#", from: "bgp-ebgp-fundamentals-import-rfc8212-frr, r1 before and after Task 1 (this lesson)"}
simulate:
  - caption: "Is the session up? The summary has one line per neighbor. Up/Down says how long it has been up; where you would expect a prefix count, FRR prints (Policy): routes arrived but no inbound policy lets them in (RFC 8212). 2 prefixes go out."
    run:
      cmd: show bgp summary
      out: |
        Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt
        10.0.12.1       4      65002        26        25        4    0    0 00:00:38     (Policy)        2
      hl: {"00:00:38": ok, "(Policy)": warn}
  - caption: "What did the two OPENs agree on? The neighbor detail gives the state, the timers in use (9 s hold, 3 s keepalive, set in the timers lab) and, per capability, whether both sides sent it."
    run:
      cmd: show bgp neighbors 10.0.12.1
      out: |
          BGP state = Established, up for 00:00:38
          Hold time is 9 seconds, keepalive interval is 3 seconds
            4 Byte AS: advertised and received
            Address Family IPv4 Unicast: advertised and received
      hl: {"Established": ok, "Hold time is 9 seconds, keepalive interval is 3 seconds": info, "advertised and received": ok}
  - caption: "Why are no routes used? Further down, the same detail says it in words, and counts 0 accepted against 2 sent. The TCP lines show r2 opened the connection: r1's side is port 179."
    run:
      cmd: ""
      out: |2
          Inbound updates discarded due to missing policy
          0 accepted, 2 sent prefixes
        Local host: 10.0.12.0, Local port: 179
        Foreign host: 10.0.12.1, Foreign port: 45366
      hl: {"Inbound updates discarded due to missing policy": warn, "Local port: 179": info}
  - caption: "Did the routes arrive at all? Yes: with soft reconfiguration on, FRR keeps Adj-RIB-In, the copy before policy. Both of r2's prefixes are there."
    run:
      cmd: show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
         *> 10.255.0.2/32    10.0.12.1                0             0 65002 ?
         *> 192.168.2.0/24   10.0.12.1                0             0 65002 ?
        Total number of prefixes 2
      hl: {"Total number of prefixes 2": ok}
  - caption: "After Task 1 adds the inbound route-map, the two routes from r2 are in the Loc-RIB, next hop 10.0.12.1, AS path 65002. r1's own routes show next hop 0.0.0.0 and weight 32768."
    run:
      cmd: show bgp ipv4 unicast
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
         *>  10.0.12.0/31     0.0.0.0                  0         32768 ?
         *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
         *>  10.255.0.2/32    10.0.12.1                0             0 65002 ?
         *>  192.168.1.0/24   0.0.0.0                  0         32768 ?
         *>  192.168.2.0/24   10.0.12.1                0             0 65002 ?
      hl: {"10.255.0.2/32    10.0.12.1": ok, "192.168.2.0/24   10.0.12.1": ok}
```

## Summary

- BGP runs over TCP port 179. TCP delivers and orders the messages, so BGP sends its whole table once
  and then only changes.
- Every message starts with a 19-byte header whose Length field marks where the message ends. RFC 4271
  defines four types: OPEN, UPDATE, NOTIFICATION and KEEPALIVE.
- The OPEN carries the sender's AS, its proposed Hold Time, its BGP Identifier and its capabilities. Both
  sides use the smaller Hold Time, and only the capabilities they share.
- One UPDATE carries one set of path attributes for all the prefixes in it. An empty UPDATE is the
  End-of-RIB marker.
- A NOTIFICATION gives an error code and subcode, then the session closes. Those two numbers say why it
  failed.
- The state shows what is stuck: Connect and Active mean TCP hasn't completed, OpenSent means the OPEN is
  still being judged, and Established means routes can flow.
- If two connections open at once, the one started by the router with the higher BGP Identifier survives.
- A route goes from Adj-RIB-In through import policy and best path to Loc-RIB, then through export policy
  to Adj-RIB-Out. Under RFC 8212, an eBGP session without a policy passes nothing in that direction.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Capability | An optional feature a router lists in its OPEN; it is used only if both sides list it | OPEN (Type 1): introducing yourself |
| BGP Identifier (router ID) | The 32-bit number that names a router, written like an IPv4 address | OPEN (Type 1): introducing yourself |
| Hold Time | The longest a router waits without a KEEPALIVE or UPDATE; both sides use the smaller proposal | KEEPALIVE (Type 4): the dead-man's switch |
| Network Layer Reachability Information (NLRI) | The prefixes an UPDATE announces, each as a length and a prefix | UPDATE (Type 2): announcing and withdrawing routes |
| End-of-RIB | An empty UPDATE that says the sender has finished its initial table | UPDATE (Type 2): announcing and withdrawing routes |
| Finite State Machine (FSM) | The six states a session moves through, from Idle to Established | The six-state BGP Finite State Machine |
| Active | The state in which TCP has failed and the router listens until it retries | The six-state BGP Finite State Machine |
| Connection collision | Two TCP connections opened at once for one session; one is closed | The six-state BGP Finite State Machine |
| Optional transitive attribute | An attribute that is passed on even by a router that doesn't recognize it | Path attributes and their four categories |
| Adj-RIB-In | The routes received from one peer, before import policy | The three-RIB pipeline and RFC 8212 |
| Loc-RIB | The routes that passed import policy and won best-path selection | The three-RIB pipeline and RFC 8212 |
| Adj-RIB-Out | The routes that passed export policy and will be sent to one peer | The three-RIB pipeline and RFC 8212 |

## Check your understanding

1. Router `r1` proposes a Hold Time of `15` seconds in `OPEN`, and `r2` proposes `90` seconds. What
   Hold Time and Keepalive Interval do both routers negotiate?

   <details class="deeper"><summary>Answer</summary>

   Both routers adopt the smaller Hold Time (`15` seconds) and scale their Keepalive Interval to
   one-third of it (`5` seconds).

   </details>

2. Both `r1` (`router-id 10.255.0.1`) and `r2` (`router-id 10.255.0.2`) initiate TCP port 179 to
   each other at the exact same moment. Which TCP connection survives?

   <details class="deeper"><summary>Answer</summary>

   The connection initiated by `r2`, because `10.255.0.2` is the higher 32-bit BGP Identifier. The
   other connection is closed with `NOTIFICATION` Code `6` (Cease), Subcode `7` (Connection
   Collision Resolution).

   </details>

3. An eBGP session shows `Established` with `received-routes 4`, `active-routes 0`, and
   `rejected-routes 4`. Where in the RIB pipeline are those four routes stopped, and what is the
   most likely cause?

   <details class="deeper"><summary>Answer</summary>

   They arrived in `Adj-RIB-In` and were blocked at the import-policy gate before `Loc-RIB`. Under
   RFC 8212, an eBGP session with no explicit import policy rejects all inbound routes by default.

   </details>

4. Why are `ORIGINATOR_ID` and `MP_REACH_NLRI` marked optional **non-transitive** instead of
   optional **transitive**?

   <details class="deeper"><summary>Answer</summary>

   For MP_REACH_NLRI, RFC 4760 says a speaker that doesn't support the multiprotocol capabilities
   ignores it and doesn't pass it on. For ORIGINATOR_ID the RFC states the category without a
   reason; the lesson's reading is that a route-reflection attribute has no use outside its own AS.

   </details>

## Where you'll see this

- `bgp-ebgp-fundamentals-fsm-session`: watching the six FSM states, `OPEN` capabilities, and TCP collision resolution.
- `bgp-ebgp-fundamentals-timers-liveness`: negotiating Hold Time and Keepalive Interval on one side only.
- `bgp-ebgp-fundamentals-export-rib`: building `Adj-RIB-Out` with scoped export policies and observing `UPDATE` packing.
- `bgp-ebgp-fundamentals-import-rfc8212`: lifting RFC 8212 inbound default-deny and moving routes from `Adj-RIB-In` into `Loc-RIB` and the FIB.
- `bgp-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 2328 §13.5, §13.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-13.5) and [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142.html): OSPF acknowledges and retransmits link-state advertisements; IS-IS update reliability (ISO 10589 §7.3.17)
- [IANA, Protocol Numbers](https://www.iana.org/assignments/protocol-numbers/protocol-numbers.xhtml): EGP is IP protocol 8
- [RFC 9293 §3.8.4](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.4): TCP keep-alives are optional and must default to off
- [RFC 4953 §2.2](https://www.rfc-editor.org/rfc/rfc4953.html#section-2.2): TCP resets as an attack on BGP sessions
- [RFC 7454 §5](https://www.rfc-editor.org/rfc/rfc7454.html#section-5): TCP MD5 and TCP Authentication Option, GTSM, and the usual TTL of 1 (§5.2)
- [RFC 1771 §4.1](https://www.rfc-editor.org/rfc/rfc1771.html#section-4.1): the Marker carried authentication information, and was all ones otherwise
- [RFC 3392](https://www.rfc-editor.org/rfc/rfc3392.html): obsoleted RFC 2842; itself obsoleted by RFC 5492
- [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP uses TCP as its transport and listens on port 179
- [RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): Adj-RIBs-In, Loc-RIB and Adj-RIBs-Out; three copies are not required
- [RFC 4271 §4.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.1): the 19-byte header: Marker, Length (19 to 4096), Type 1–4
- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): OPEN fields; Hold Time zero or at least 3 seconds
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): UPDATE layout, attribute flags (Optional, Transitive, Partial, Extended Length), NLRI encoding, AS_PATH segments
- [RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): KEEPALIVE is the header alone; one third of the Hold Time as a reasonable interval
- [RFC 4271 §4.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.5): NOTIFICATION error codes and subcodes
- [RFC 4271 §5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5): the four attribute categories; §5.1.4 MULTI_EXIT_DISC optional non-transitive
- [RFC 4271 §6.8](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.8): connection collision detection by BGP Identifier
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the finite state machine and its six states; a TCP failure in Connect (§8.2.2); the 4-minute Hold Timer in OpenSent
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): the Decision Process; §9.1.2 route resolvability and AS loop checks
- [RFC 4724 §2, §3](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): the End-of-RIB marker, recommended even without graceful restart; Graceful Restart capability code 64
- [RFC 4486 §3, §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease subcodes 1–8
- [RFC 6608 §3](https://www.rfc-editor.org/rfc/rfc6608.html#section-3): FSM Error subcodes 1–3
- [RFC 5492 §4, §5](https://www.rfc-editor.org/rfc/rfc5492.html#section-4): Capabilities Optional Parameter (type 2); Unsupported Capability subcode; [§3](https://www.rfc-editor.org/rfc/rfc5492.html#section-3): an unknown capability must be ignored
- [RFC 4760 §3, §4, §8](https://www.rfc-editor.org/rfc/rfc4760.html#section-3): MP_REACH_NLRI (14) and MP_UNREACH_NLRI (15), optional non-transitive; Multiprotocol capability code 1
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): Route Refresh capability (code 2) and the ROUTE-REFRESH message (type 5); the cost of storing a copy instead (§1)
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html): four-octet AS numbers, AS_TRANS 23456, capability code 65
- [RFC 8950 §4](https://www.rfc-editor.org/rfc/rfc8950.html#section-4): Extended Next Hop Encoding capability (code 5)
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): Additional Paths capability (code 69)
- [RFC 8654](https://www.rfc-editor.org/rfc/rfc8654.html): Extended Messages up to 65,535 bytes
- [RFC 9072](https://www.rfc-editor.org/rfc/rfc9072.html): extended Optional Parameters Length; capabilities may foreseeably exceed 255 octets (abstract)
- [RFC 6286 §2.1, §2.2](https://www.rfc-editor.org/rfc/rfc6286.html#section-2.1): the BGP Identifier only needs to be unique within an AS
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html), [RFC 4360](https://www.rfc-editor.org/rfc/rfc4360.html) and [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092.html): COMMUNITIES (8), EXTENDED_COMMUNITIES (16) and LARGE_COMMUNITY (32), optional transitive
- [RFC 4456 §8](https://www.rfc-editor.org/rfc/rfc4456.html#section-8): ORIGINATOR_ID (9) and CLUSTER_LIST (10), optional non-transitive
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies
- [RFC 5082](https://www.rfc-editor.org/rfc/rfc5082.html): the Generalized TTL Security Mechanism
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html): TCP MD5 signature option
- [RFC 8203](https://www.rfc-editor.org/rfc/rfc8203.html): BGP Administrative Shutdown Communication, obsoleted by [RFC 9003](https://www.rfc-editor.org/rfc/rfc9003.html), which extends it to Administrative Reset
- D. Mills, ["Exterior Gateway Protocol Formal Specification"](https://www.rfc-editor.org/rfc/rfc904.html), RFC 904, April 1984: sequence numbers on every command and reply, Poll and Update, retransmission timers, P2 = 2 min minimum between Polls received (Why BGP rides on TCP)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989: reliable transport removes fragmentation, retransmission, acknowledgment and sequencing; TCP because it is in virtually all commercial routers and hosts, VMTP perhaps more natural; whole table first, then incremental updates; TCP port 179 (§1, §2) (Why BGP rides on TCP, Introduction)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1163.html), RFC 1163, June 1990 (BGP-2): Open Confirm replaced by the KEEPALIVE (Appendix 2) (The six-state BGP Finite State Machine, Going deeper)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol 3 (BGP-3)"](https://www.rfc-editor.org/rfc/rfc1267.html), RFC 1267, October 1991: the BGP Identifier added to detect and recover from collisions (Appendix 2); the collision rule as a convention (§6.8) (The six-state BGP Finite State Machine, Going deeper)
- Y. Rekhter (editor), ["Experience with the BGP Protocol"](https://www.rfc-editor.org/rfc/rfc1266.html), RFC 1266, October 1991: the doubts about TCP, slow convergence on CA\*Net, and the fix (§9) (Introduction)
- [RFC 7313](https://www.rfc-editor.org/rfc/rfc7313.html): Enhanced Route Refresh; finding missing withdrawals was manual, offline work (§1); stale routes removed at the end of a refresh (§4)
- R. Chandra and J. Scudder, ["Capabilities Advertisement with BGP-4"](https://www.rfc-editor.org/rfc/rfc2842.html), RFC 2842, May 2000: unrecognized optional parameters ended the peering before capabilities (abstract)
- [RFC 4271 §7](https://www.rfc-editor.org/rfc/rfc4271.html#section-7) and [Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B): version negotiation by repeated attempts; the hold time negotiated so that both timers match
- [RFC 9774](https://www.rfc-editor.org/rfc/rfc9774.html): AS_SET deprecated; aggregation can blur the origin AS (§1); advertising prohibited unless configured (§3)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`, the RFC 8212 default and the `(Policy)` marker; Capability Negotiation (minimal common capabilities); update groups
- [FRR source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_vty.c): `BGP_EBGP_REQUIRES_POLICY` false before 7.4 and in `datacenter`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `ebgp-default-policy` `import-reject-all`/`export-reject-all` default true; keepalive rule, timer defaults (120 s ConnectRetry, 5 s MRAI), treat-as-withdraw counter, preference 170
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h): `BGP_DEFAULT_HOLDTIME 180`, `BGP_DEFAULT_KEEPALIVE 60`, `BGP_DEFAULT_CONNECT_RETRY 30`
- [RFC 4271 §8.1.1, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): the five timers, suggested values, DampPeerOscillations example
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP Authentication Option, obsoleting RFC 2385
- [RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): MP_REACH_NLRI and MP_UNREACH_NLRI are optional non-transitive so non-supporting speakers ignore and don't pass them on
- [RFC 7606](https://www.rfc-editor.org/rfc/rfc7606.html): revised UPDATE error handling (treat-as-withdraw); why session resets were a problem (§1), and the cost inside an AS (§6)
- [FRR source, bgpd/bgp_packet.c, bgp_routemap.c, bgp_attr.c, bgp_vty.h](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): keepalive = min(configured, hold/3); Bad Peer AS data; inbound policy change via soft-reconfiguration or `ROUTE-REFRESH`; RFC 7606 handling; ConnectRetry 30 s / 10 s per profile; `AS_PATH` always sent with `BGP_ATTR_FLAG_TRANS | BGP_ATTR_FLAG_EXTLEN` (bgp_attr.c)
- [FRR source, lib/frrdistance.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/frrdistance.h): eBGP distance 20, iBGP 200
- [RFC 6286 §2.3](https://www.rfc-editor.org/rfc/rfc6286.html): equal-identifier collision rule
- [Geoff Huston, BGP in 2025](https://ispcol.potaroo.net/2026-01/bgp2025.html): IPv4 default-free table size
- [RIPE Labs: Réseaux IP Européens and Duke University BGP Experiment](https://labs.ripe.net/author/erik/ripe-ncc-and-duke-university-bgp-experiment/): the August 2010 session resets
