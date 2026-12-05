# OSPF packets, neighbor states and network types

Before two Open Shortest Path First (OSPF) routers ever trade a single route, they run a strict introduction over the link between them. They verify they belong to the same area, agree on timers and subnet rules, prove packets travel in both directions, check packet sizes, and on shared switches elect a spokesperson. This lesson walks through that whole bring-up mechanism step by step so every state, packet, and failure mode makes sense when you open the adjacency labs.

## How OSPF rides on the wire

OSPF does not use Transmission Control Protocol (TCP) or User Datagram Protocol (UDP). Instead, Open Shortest Path First version 2 (OSPFv2) sits directly inside Internet Protocol version 4 (IPv4) packets with **IP protocol number 89** (Request for Comments (RFC) 2328 §8.1). Because it has no transport layer beneath it, OSPF builds its own sequence numbers, acknowledgements, and retransmissions.

Almost all OSPF packets on a normal link use **Time to Live (TTL) = 1** so they can never be forwarded off the local wire. On Ethernet and point-to-point links, OSPF uses two well-known link-local multicast addresses:

- **`224.0.0.5` (AllSPFRouters):** every OSPF router on the link listens here. Hellos, point-to-point updates, and Designated Router floods go to this address.
- **`224.0.0.6` (AllDRouters):** only the Designated Router (DR) and Backup Designated Router (BDR) on a broadcast Local Area Network (LAN) listen here. Other routers send their updates to `.6` so the DR can rebroadcast them cleanly on `.5`.

Every OSPF packet opens with the same **24-byte common header** (RFC 2328 Appendix A.3.1), followed by a type-specific body.

```figure
type: header
title: OSPFv2 common header (RFC 2328 Appendix A.3.1), from a Hello sent by r2
fields:
  - {name: Version, bits: 8, value: 2, about: "OSPF version; 3 would be OSPFv3"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 is Hello"}
  - {name: Packet Length, short: Length, bits: 16, value: 48, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, value: "10.255.0.2", about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, value: "0x4a12", about: "Internet checksum over the packet, not counting Authentication"}
  - {name: AuType, bits: 16, value: 0, about: "Authentication type: 0 none, 1 simple password, 2 cryptographic"}
  - {name: Authentication, bits: 64, about: "Password or cryptographic data, as AuType says"}
```

| Field | Size | Worked example | What it tells the receiver |
|---|---|---|---|
| Version | 8 bits | `2` | OSPFv2 (IPv4); OSPFv3 sets this to `3` |
| Type | 8 bits | `1` | Which of the five OSPF packet types follows |
| Packet Length | 16 bits | `48` | Total OSPF packet length in bytes, including this 24-byte header |
| Router ID | 32 bits | `10.255.0.2` | The sender's unique 32-bit identity in dotted-quad form |
| Area ID | 32 bits | `0.0.0.0` | The OSPF area this link belongs to |
| Checksum | 16 bits | `0x4a12` | Standard 16-bit Internet checksum over the packet (excluding the Authentication field) |
| AuType | 16 bits | `0` | Authentication type: `0` none, `1` simple password, `2` cryptographic |
| Authentication | 64 bits | `0x0000...` | Password or cryptographic sequence metadata (matching `AuType`) |

OSPF defines exactly **five packet types** (RFC 2328 §7.1):

| Type | Name | Plain-English job |
|---|---|---|
| `1` | Hello | Discover neighbors, verify matching link settings, keep peers alive, and advertise DR/BDR |
| `2` | Database Description (DD) | Elect Leader/Follower, check Interface Maximum Transmission Unit (MTU), and exchange a table of contents (LSA headers) of each router's map |
| `3` | Link State Request | Ask a neighbor for the full body of specific Link-State Advertisements (LSAs) you are missing or hold older copies of |
| `4` | Link State Update (LSU) | Carry one or more full LSAs in response to a Link State Request or when flooding a topology change |
| `5` | Link State Acknowledgment (LSAck) | Confirm receipt of LSAs so hop-by-hop flooding is reliable without TCP |

## The Hello packet and what must match

A **Hello** packet (Type 1, RFC 2328 Appendix A.3.2) is a continuous roll call. Think of two pilots doing a radio check before sharing flight plans: both check they are on the same channel, agree on how long silence means a lost signal, and repeat each other's call sign back so neither talks into a broken microphone.

```figure
type: header
title: OSPFv2 Hello body (RFC 2328 Appendix A.3.2), after the 24-byte common header
fields:
  - {name: Network Mask, bits: 32, about: "The interface's subnet mask"}
  - {name: HelloInterval, short: Hello Int., bits: 16, highlight: true, about: "Seconds between Hellos; must match"}
  - {name: DN, bits: 1, about: "Down bit: loop prevention for VPN routes"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signalling data follows"}
  - {name: "N/P", bits: 1, about: "N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, about: "External routing capable; 0 in a stub area or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported"}
  - {name: Router Priority, short: Priority, bits: 8, about: "DR election priority; 0 means ineligible"}
  - {name: RouterDeadInterval, short: Dead Interval, bits: 32, highlight: true, about: "Seconds of silence before a neighbor is declared dead; must match"}
  - {name: Designated Router, bits: 32, about: "Interface address of the current DR, or 0.0.0.0"}
  - {name: Backup Designated Router, short: Backup DR, bits: 32, about: "Interface address of the current BDR, or 0.0.0.0"}
  - {name: Neighbor, bits: var, about: "Router IDs heard recently, 32 bits each (zero or more)"}
```

Right after the 24-byte common header, the Hello body carries:

- **Network Mask (32 bits):** the interface's subnet mask, such as `255.255.255.0`.
- **HelloInterval (16 bits):** seconds between Hellos (`10` s by default on broadcast and point-to-point links; `30` s on Non-Broadcast Multi-Access (NBMA) and Point-to-Multipoint links).
- **Options (8 bits):** capability flags, notably the **`E`-bit** (External routing capable: `1` in a normal area, `0` in a Stub or Not-So-Stubby Area (NSSA)) and the **`N`-bit** (`1` in an NSSA).
- **Router Priority (8 bits):** `0`–`255` (default `1`), used in DR/BDR election; `0` means ineligible.
- **RouterDeadInterval (32 bits):** seconds to wait without a Hello before declaring a neighbor dead (`40` s by default on broadcast/point-to-point, `120` s on NBMA/Point-to-Multipoint — normally four times `HelloInterval`).
- **Designated Router (32 bits) and Backup Designated Router (32 bits):** the interface IPv4 addresses of the current DR and BDR on the link, or `0.0.0.0` if none is elected.
- **Neighbor list (32 bits each):** the Router IDs of every neighbor from which this router has heard a valid Hello within the last `RouterDeadInterval`.

Per RFC 2328 §10.5, a router silently drops any incoming Hello if any of these **must-match** rules fail:

1. **Area ID** in the common header must match the receiving interface's area.
2. **Authentication type and key** must match.
3. **HelloInterval** and **RouterDeadInterval** must match exactly (unlike Intermediate System to Intermediate System (IS-IS), where each side advertises its own hold time).
4. **Network Mask** must match on multi-access networks (broadcast and NBMA); it is not checked on point-to-point or virtual links.
5. **Options `E`-bit and `N`-bit** (area type) must match so normal, stub, and NSSA routers never mix databases.
6. **Router ID must be unique** — a router ignores a Hello carrying its own Router ID.

Notice what does **not** have to match in Hellos: Router Priority and Interface Maximum Transmission Unit (MTU). Priority decides who wins DR; MTU is not even in the Hello packet — it is checked later in ExStart.

## The neighbor state machine: Down to Full

Once two routers accept each other's Hellos, OSPF walks each neighbor through a deterministic **finite state machine (FSM)** (RFC 2328 §10.1–§10.3). Every state answers a specific question before advancing to the next.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Attempt: NBMA poll sent
  Attempt --> Init: Hello received
  Down --> Init: Hello received
  Init --> TwoWay: Own Router ID in Hello
  TwoWay --> ExStart: AdjOK? (DR/BDR or P2P)
  ExStart --> Exchange: Leader/Follower + MTU OK
  Exchange --> Loading: DD summary swap done
  Loading --> Full: All LSRs answered
```

1. **Down:** No Hello has been heard within `RouterDeadInterval`. On a normal link, the router simply sends Hellos to `224.0.0.5` and waits.
2. **Attempt:** Used only on manually configured NBMA links where Hellos are sent unicast to a configured neighbor before any reply arrives.
3. **Init:** A valid Hello arrived from the neighbor, but our own Router ID is **not** yet in its Neighbor list. Unidirectional reachability works (we hear them), but we do not know if they hear us. We add their Router ID to our next Hello.
4. **2-Way:** A Hello arrived listing **our own Router ID** in its Neighbor list. Bidirectional communication is now proven! On a broadcast LAN, the router runs the `AdjOK?` decision (RFC 2328 §10.4): if *neither* side is DR or BDR, both routers deliberately stay in **`2-Way`** forever. Stopping at `2-Way` between two non-DR routers is normal and healthy.
5. **ExStart:** The two routers have decided to form a full adjacency and synchronize their Link-State Databases (LSDBs). Before swapping summaries, they exchange empty **Database Description (DD)** packets to settle two things:
   - **Who leads the exchange:** Both start with the `I` (Init), `M` (More), and `M/S` (Master/Slave — updated to **Leader/Follower** in RFC 9454) flags set and pick an initial 32-bit `DD Sequence Number`. The router with the **higher Router ID** becomes **Leader** and controls the sequence number; the Follower echoes the Leader's sequence number with `I=0, M/S=0`.
   - **Interface MTU check (RFC 2328 §10.6):** Every DD packet carries the sender's 16-bit **Interface MTU** (for example `1500`). If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router rejects the packet!
6. **Exchange:** The Leader and Follower trade DD packets listing the 20-byte **LSA headers** in their LSDBs — like comparing library catalogues before shipping books. Each router notes any LSA it lacks or holds an older copy of on its **Link State Request List**.
7. **Loading:** If the Request List is not empty, the router sends **Link State Request** packets for those specific LSAs. The neighbor answers with **Link State Update (LSU)** packets carrying the full LSA bodies, and the receiver confirms with **Link State Acknowledgment (LSAck)**. (If both databases already matched during Exchange, the neighbor skips Loading and jumps straight to Full.)
8. **Full:** The Request List is empty and both routers hold identical LSDBs for the area. The adjacency is now advertised in Router-LSAs and used by Shortest Path First (SPF).

```mermaid
sequenceDiagram
  participant R1 as r1 (RID 10.255.0.1)
  participant R2 as r2 (RID 10.255.0.2)
  R1->>R2: Hello (Neighbors: [])
  Note over R2: Init
  R2->>R1: Hello (Neighbors: [10.255.0.1])
  Note over R1: 2-Way -> ExStart
  R1->>R2: DD (Init, More, Leader, Seq=100, MTU=1500)
  R2->>R1: DD (Init, More, Leader, Seq=500, MTU=1500)
  Note over R1,R2: r2 has higher RID -> r2 is Leader
  R1->>R2: DD (Follower, Seq=500, LSA headers)
  R2->>R1: DD (Leader, Seq=501, LSA headers)
  R1->>R2: LS Request (missing LSAs)
  R2->>R1: LS Update (full LSAs)
  R1->>R2: LS Ack -> Full
```


## Broadcast LANs, DR/BDR election and network types

Suppose 10 routers share one Ethernet switch. If every router formed a `Full` adjacency with every other router, that single LAN would carry `10 × 9 / 2 = 45` adjacencies, and every topology change would flood across the same switch 45 times. In general, `N` routers need `N × (N − 1) / 2` full-mesh adjacencies.

OSPF solves this on broadcast LANs by electing one **Designated Router (DR)** and one **Backup Designated Router (BDR)** (RFC 2328 §7.2, §9.4). Think of a meeting with a chair (DR) and a deputy (BDR): instead of everyone talking over everyone else, every participant reports to the chair and deputy, and the chair broadcasts each update once to the room.

- Every other router (**DROther**) forms `Full` adjacencies **only** with the DR and BDR, reducing adjacencies to `2N − 3` (only 17 instead of 45 for 10 routers).
- Two DROthers stop in **`2-Way`**.
- When a DROther has a new LSA, it sends the LSU to **`224.0.0.6`** (AllDRouters). The DR receives it and floods it once to **`224.0.0.5`** (AllSPFRouters) so every router on the LAN receives a single copy.
- The DR also originates a **Type 2 Network-LSA** representing the LAN itself as a single hub in the topology graph.

How the election works (RFC 2328 §9.4):

1. **Wait Timer (`RouterDeadInterval`, 40 s):** When an interface first comes up on a broadcast LAN and hears no existing DR or BDR, it waits 40 seconds before electing itself, giving neighbors time to send Hellos. If it hears a Hello already advertising a DR or BDR, it cancels the Wait Timer immediately.
2. **Priority and tie-breaker:** Routers with `priority 0` are ineligible. Among eligible routers (`1`–`255`, default `1`), the **highest priority** wins; the **highest Router ID** breaks ties.
3. **BDR first, then DR:** The algorithm elects the BDR first, then the DR. If no router has declared itself DR yet, the newly elected BDR promotes immediately to DR and a second pass elects a new BDR.
4. **Non-preemptive:** Once a DR and BDR are elected, a new router joining later with a higher priority (say `priority 255`) **cannot** preempt the live DR. Preempting a working DR would tear down adjacencies across the LAN and force every router to withdraw and rebuild the Type 2 Network-LSA. The BDR is already `Full` with every router, so if the DR fails, the BDR promotes instantly with zero 40-second wait.

On a link with only **two** routers (a direct cable or `/31` transit link), DR election and the 40-second Wait Timer are pure overhead. That is why OSPF defines **network types**:

| Network type | DR/BDR elected? | Default Hello / Dead | Multicast or Unicast | Typical use |
|---|---|---|---|---|
| **Broadcast** | Yes | `10 s` / `40 s` | Multicast (`.5` / `.6`) | Shared Ethernet LANs (default on Ethernet) |
| **Point-to-Point** | No | `10 s` / `40 s` | Multicast (`.5` only) | Direct two-router transit links |
| **NBMA** | Yes | `30 s` / `120 s` | Unicast (static neighbors) | Legacy Frame Relay / Asynchronous Transfer Mode (ATM) hubs |
| **Point-to-Multipoint** | No | `30 s` / `120 s` | Multicast (`.5`) | Hub-and-spoke Wide Area Networks (WANs) without DR |

## What goes wrong and how you see it

Because each check lives at a specific stage of the state machine, the stuck state in a router's neighbor table points straight at the fault:

- **No neighbor entry at all (stuck in `Down`):** Hellos are being dropped before the FSM even starts. Check Area ID, Hello/Dead intervals, Network Mask (on broadcast links), Stub/NSSA options (`E`/`N` bits), authentication, passive interface settings, or a duplicate Router ID. Packet captures show Hellos arriving from both sides with the disagreeing field in plain sight.
- **Stuck in `Init`:** One-way traffic. One router hears Hellos, but its replies are lost (a broken fiber direction, an Access Control List (ACL), or a Layer 2 filter), so its Router ID never appears in the neighbor's Hello.
- **Stuck in `2-Way`:** Healthy between two DROthers! Only a problem if *every* router on the LAN has `priority 0`, leaving no DR or BDR elected.
- **Stuck in `ExStart` or `Exchange`:** Classic **Interface MTU mismatch**. The router with the smaller MTU drops the larger router's DD packets (`Bad MTUs` counter climbs), while the larger router accepts the smaller DD packet (`smaller <= larger`) yet cannot finish Leader/Follower negotiation and retransmits empty `I|M|M/S` DD packets every 5 seconds.
- **`Full` adjacency, yet zero routes across the link:** Classic **network-type mismatch** (`broadcast` on one end, `point-to-point` on the other). Both use `10 s / 40 s` timers, so Hellos match and the adjacency reaches `Full` — yet the `broadcast` side describes the link as a Transit Network waiting for a Type 2 Network-LSA while the `point-to-point` side describes a Point-to-Point link to a Router ID. SPF cannot match the two halves of the edge, so it silently installs no routes.

## Check your understanding

1. Two routers on an Ethernet link have `r1` at `Hello 10 / Dead 40` and `r2` at `Hello 5 / Dead 20`. Which state will each router show for the other?

   <details class="deeper"><summary>Answer</summary>

   Neither router will show the other at all (`Down` / empty neighbor table). RFC 2328 §10.5 drops Hellos with mismatched Hello or Dead intervals before the neighbor state machine even enters `Init`.

   </details>

2. On a shared LAN, `r2` is already DR with `priority 50`, and `r4` is a DROther with `priority 0`. `r1` boots up later with `priority 100`. Who ends up as DR and BDR?

   <details class="deeper"><summary>Answer</summary>

   `r2` stays DR because OSPF DR election is non-preemptive. Because there was no BDR (`r4` has `priority 0`), `r1` takes the open BDR slot immediately.

   </details>

3. `r1` (MTU 1400, Router ID `10.255.0.1`) and `r2` (MTU 1500, Router ID `10.255.0.2`) peer over a point-to-point link. Which router drops incoming DD packets, and why do both get stuck in `ExStart`?

   <details class="deeper"><summary>Answer</summary>

   Only `r1` drops `r2`'s DD packets, because `1500 > 1400`. `r2` accepts `r1`'s `1400 <= 1500` DD packets, but because `r2` has the higher Router ID, `r2` is Leader and waits for `r1` to echo its DD sequence number. Because `r1` never accepts `r2`'s DD packets, neither can leave `ExStart`.

   </details>

4. Why does a `broadcast` ↔ `point-to-point` mismatch still reach `Full` yet fail to install routes?

   <details class="deeper"><summary>Answer</summary>

   Both network types default to `10 s` Hello and `40 s` Dead timers, so Hellos and DD packets succeed. Once `Full`, the `broadcast` router advertises a Transit Network link while the `point-to-point` router advertises a Point-to-Point link, so SPF cannot verify a two-way edge between them in the LSDB.

   </details>

## Where you'll see this

- `ospf-adjacencies-hellos`: mismatched Hello/Dead intervals and walking the neighbor state machine to `Full`.
- `ospf-adjacencies-dr-bdr`: non-preemptive DR/BDR election, `2-Way/DROther`, and multicast `224.0.0.5` vs `224.0.0.6`.
- `ospf-adjacencies-p2p`: switching a `/31` transit link from `broadcast` to `point-to-point` to skip the Wait Timer and DR election.
- `ospf-adjacencies-mtu-exstart`: diagnosing an Interface MTU mismatch stuck in `ExStart` from DD captures and `Bad MTUs` counters.
- `ospf-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
