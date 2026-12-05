# BGP sessions, messages, and the RIB pipeline

Before a Border Gateway Protocol (BGP) router can forward a single packet to another network, two
routers must establish a reliable session, agree on what features they support, and pass every
route through a strict pipeline of tables and policies. This lesson takes that machinery apart,
from the bytes on the wire to the three Routing Information Bases (RIBs) inside each router.

## Why BGP rides on TCP

Interior Gateway Protocols (IGPs) such as Open Shortest Path First (OSPF) and Intermediate System
to Intermediate System (IS-IS) send multicast packets directly over Internet Protocol (IP) or
Ethernet and build their own retransmission and sequencing machinery. BGP takes the opposite
design choice: it runs on top of **Transmission Control Protocol (TCP)** port **179** (Request for
Comments (RFC) 4271 §1).

That choice solves three problems at once. First, TCP handles segmentation, ordering, and
retransmission, so BGP can send a full Internet table of a million routes without inventing its
own reliability layer. Second, BGP peers do not have to be directly connected; any two routers
with IP reachability can open a TCP connection. Third, once the table is synchronized, BGP stays
silent until something changes — no periodic flooding.

The trade-off is that TCP itself is blind to a silent link failure when no data is moving, and two
routers trying to peer with each other simultaneously can open two competing TCP connections. BGP
adds its own liveness timers, state machine, and collision rules to handle both.

## The 19-byte BGP header and four messages

Every BGP message starts with the exact same **19-byte common header** (RFC 4271 §4.1):

```figure
type: header
title: BGP common header (RFC 4271 §4.1), the start of every BGP message
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, about: "Total message length in bytes, header included", highlight: true}
  - {name: Type, bits: 8, about: "Message type: 1 OPEN, 2 UPDATE, 3 NOTIFICATION, 4 KEEPALIVE"}
```

| Field | Size | Purpose |
|---|---|---|
| **Marker** | 16 bytes | All ones (`0xff` repeated 16 times) for framing and legacy authentication compatibility |
| **Length** | 2 bytes | Total message length in bytes, including the 19-byte header (19 to 4,096 bytes; up to 65,535 with Extended Messages, RFC 8654) |
| **Type** | 1 byte | `1` = BGP OPEN Message (`OPEN`), `2` = `UPDATE`, `3` = `NOTIFICATION`, `4` = `KEEPALIVE` (`5` = `ROUTE-REFRESH`, RFC 2918) |

Because TCP is a byte stream with no message boundaries, the **Length** field tells the receiver
where one BGP message ends and the next begins.

### OPEN (Type 1): introducing yourself

Right after the TCP three-way handshake finishes, each peer sends an **`OPEN`** message (RFC 4271
§4.2) carrying five fields after the common header:

```figure
type: header
title: BGP OPEN message body (RFC 4271 §4.2), sent by r1
fields:
  - {name: Version, bits: 8, value: 4, about: "BGP protocol version, always 4"}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65001, about: "The sender's AS number (23456 if it needs 4 bytes)"}
  - {name: Hold Time, bits: 16, value: 90, about: "Seconds the sender proposes to wait between messages", highlight: true}
  - {name: BGP Identifier, bits: 32, value: "10.255.0.1", about: "The sender's router ID"}
  - {name: Optional Parameters Length, short: Opt Parm Len, bits: 8, about: "Length in bytes of the optional parameters"}
  - {name: Optional Parameters, bits: var, about: "Capabilities the sender supports, as type-length-value entries"}
```

- **Version (1 byte):** Always `4` for BGP-4.
- **My Autonomous System (2 bytes):** The sender's Autonomous System Number (ASN). If the sender
  uses a 4-byte ASN (such as `4200000001`), this 2-byte field carries the placeholder **`23456`**
  (`AS_TRANS`), and the real 32-bit ASN travels inside an Optional Parameter (RFC 6793).
- **Hold Time (2 bytes):** Proposed maximum seconds between messages (`0`, or `3` to `65535`).
- **BGP Identifier (4 bytes):** The sender's 32-bit router ID, formatted like an IPv4 address
  (for example, `10.255.0.1`). Both peers must have distinct router IDs.
- **Optional Parameters (variable):** Type-Length-Value (TLV) entries, almost always **Capabilities**
  (Parameter Type `2`, RFC 5492).

Capabilities let modern BGP add features without bumping the protocol version past `4`. Common
capabilities you will see in captures include Multiprotocol Extensions (Code `1`, RFC 4760), Route
Refresh (Code `2`, RFC 2918), Extended Next Hop (Code `5`, RFC 8950), Graceful Restart (Code `64`,
RFC 4724), 4-Octet ASN (Code `65`, RFC 6793), and Additional Paths (Code `69`, RFC 7911).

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

### UPDATE (Type 2): announcing and withdrawing routes

An **`UPDATE`** message (RFC 4271 §4.3) carries routing changes in three sections:

```figure
type: header
title: BGP UPDATE message body (RFC 4271 §4.3)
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
   `AS_PATH`, `NEXT_HOP`, `LOCAL_PREF`, `MED`, communities, and so on).
3. **Network Layer Reachability Information (NLRI):** One or more `(length, prefix)` pairs that
   share that exact bundle of path attributes.

Because path attributes appear once per `UPDATE`, BGP **packs** multiple prefixes that share
identical attributes into a single message. Advertising `10.255.0.1/32` and `192.168.1.0/24` with
the same `ORIGIN`, `AS_PATH`, and `NEXT_HOP` takes one `UPDATE`, not two. If you attach a
different community or Multi-Exit Discriminator (MED) to one prefix, BGP must split it into a
separate `UPDATE`.

An empty `UPDATE` with zero withdrawn routes, zero path attributes, and zero NLRI (23 bytes total)
serves as the **End-of-RIB (EoR)** marker (RFC 4724 §2): "I have finished sending my initial
table."

### NOTIFICATION (Type 3): closing the door with a reason

When something goes wrong, a speaker sends a **`NOTIFICATION`** message (RFC 4271 §4.5) carrying
a 1-byte **Error Code**, a 1-byte **Error Subcode**, and optional diagnostic data, then closes TCP
immediately.

| Error Code | Name | Common Subcodes (RFC 4271 §4.5 / RFC 4486) |
|---|---|---|
| `1` | Message Header Error | `1` Not Synchronized, `2` Bad Length, `3` Bad Type |
| `2` | `OPEN` Message Error | `1` Unsupported Version, `2` Bad Peer AS, `3` Bad BGP Identifier, `6` Unacceptable Hold Time |
| `3` | `UPDATE` Message Error | `1` Malformed Attribute List, `3` Missing Well-Known Attribute, `11` Malformed `AS_PATH` |
| `4` | Hold Timer Expired | `0` (no `KEEPALIVE` or `UPDATE` arrived in time) |
| `5` | Finite State Machine Error | `0` (unexpected message for the current state) |
| `6` | Cease (RFC 4486) | `1` Maximum Number of Prefixes Reached, `2` Admin Shutdown, `4` Admin Reset, `7` Connection Collision Resolution |

## The six-state BGP Finite State Machine

Every BGP session moves through six states defined in RFC 4271 §8. Reading the current state tells
you immediately which layer is stuck.

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Connect: start / open TCP
  Connect --> Active: TCP fails
  Active --> Connect: ConnectRetry expires
  Connect --> OpenSent: TCP up / send OPEN
  Active --> OpenSent: TCP up / send OPEN
  OpenSent --> OpenConfirm: valid OPEN / send KEEPALIVE
  OpenConfirm --> Established: rx KEEPALIVE
  OpenSent --> Idle: NOTIFICATION / error
  OpenConfirm --> Idle: NOTIFICATION / error
  Established --> Idle: NOTIFICATION / hold expired
```

- **Idle:** BGP refuses incoming connections and waits for a start event (configuration, manual
  clear, or a restart timer after a max-prefix shutdown).
- **Connect:** The router initiates TCP to port `179` and starts the `ConnectRetry` timer (RFC 4271
  §10 suggests 120 seconds).
- **Active:** The outgoing TCP attempt failed (for example, the peer is unconfigured, firewalled,
  or unreachable), so the router listens passively for an incoming TCP connection until
  `ConnectRetry` expires and it retries. A session toggling between `Connect` and `Active` is
  almost always a Layer 3 reachability, source-address, Time to Live (TTL), or TCP port 179
  problem.
- **OpenSent:** TCP is up. The router has sent `OPEN` and is waiting for the peer's `OPEN`. If
  the peer rejects the AS number or router ID, it replies with `NOTIFICATION` (Code `2`) and drops
  back to `Idle`.
- **OpenConfirm:** Both `OPEN` messages succeeded. The router has sent a `KEEPALIVE` and waits for
  the peer's `KEEPALIVE` to confirm the negotiated parameters.
- **Established:** Both sides confirmed. `UPDATE`, `KEEPALIVE`, and `ROUTE-REFRESH` messages now
  flow.

**Connection collision resolution (RFC 4271 §6.8):** Both routers usually try to connect to port
179 at the same time, creating two TCP sessions. When both reach `OpenConfirm`, they compare their
32-bit **BGP Identifiers** (router IDs). The speaker with the **higher** router ID keeps the TCP
connection *it* initiated; the other connection is closed with `NOTIFICATION` Cease / Connection
Collision Resolution (Code `6`, Subcode `7`).

**External BGP (eBGP) TTL = 1:** By default, eBGP sends TCP segments with an IP TTL of `1` so
sessions only form across a directly connected link. Peering across multiple hops (such as between
loopbacks) requires explicitly raising the hop limit (`multihop`).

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
crosses intermediate routers even if one router does not inspect it. `MP_REACH_NLRI` and
`ORIGINATOR_ID` are **optional non-transitive**, so a router that does not understand IPv6 or
route reflection never blindly forwards them into a neighboring Autonomous System (AS).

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
2. **`Loc-RIB` (Local RIB):** One per address family. Holds the routes that passed import policy,
   passed Phase 2 validity checks (loop-free `AS_PATH` and reachable `NEXT_HOP`), and won best-path
   selection. Winners compete with static and IGP routes by **route preference / administrative
   distance** to enter the Forwarding Information Base (FIB).
3. **`Adj-RIB-Out` (Adjacent RIB Out):** One per peer. Holds the routes from `Loc-RIB` (and local
   origination) that passed export policy and will be sent to that peer in `UPDATE` messages.

**RFC 8212 default-deny on eBGP:** Historically, routers accepted and advertised every route on an
eBGP session with no policy attached, which turned routine typos into global route leaks. RFC 8212
(2017) reversed the default: an eBGP peer without an explicit import policy rejects every incoming
route before `Loc-RIB`, and an eBGP peer without an explicit export policy advertises nothing into
`Adj-RIB-Out`. Internal BGP (iBGP) sessions remain open by default because both ends belong to the
same organization.

## What goes wrong and how you see it

- **Stuck in `Active` / `Connect`:** TCP port 179 never completes. Look for a missing neighbor
  statement, wrong peer IP, wrong loopback `update-source`, eBGP TTL=1 across a hop, or a firewall.
- **Flapping between `OpenSent` and `Idle`:** TCP works, but `OPEN` fails. Inspect the last
  `NOTIFICATION` Error Code `2` (most often Subcode `2`, Bad Peer AS).
- **`Established` with zero active routes (`[Rx/Active/Tx]` = `[2/0/2]` or `[0/0/0]`):** The
  session is healthy, so the block is in the RIB pipeline. Check whether an eBGP import or export
  policy is missing (RFC 8212), or whether the prefix failed a prefix-set.
- **Drops right after `Established`:** `OPEN` succeeded, then `UPDATE` processing triggered a
  Cease `NOTIFICATION` (Code `6`), such as Maximum Number of Prefixes Reached (Subcode `1`).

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

   A router that does not understand them must drop them rather than blindly passing them on;
   otherwise an internal route-reflection attribute could leak across ASes, or an IPv4-only router
   could forward IPv6 reachability it cannot route.

   </details>

## Where you'll see this

- `bgp-ebgp-fundamentals-fsm-session`: watching the six FSM states, `OPEN` capabilities, and TCP collision resolution.
- `bgp-ebgp-fundamentals-timers-liveness`: negotiating Hold Time and Keepalive Interval on one side only.
- `bgp-ebgp-fundamentals-export-rib`: building `Adj-RIB-Out` with scoped export policies and observing `UPDATE` packing.
- `bgp-ebgp-fundamentals-import-rfc8212`: lifting RFC 8212 inbound default-deny and moving routes from `Adj-RIB-In` into `Loc-RIB` and the FIB.
- `bgp-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
