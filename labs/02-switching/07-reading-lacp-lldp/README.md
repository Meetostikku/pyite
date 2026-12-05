# Link aggregation, hashing and LLDP

Spanning tree keeps a network loop-free, but it does so by blocking spare cables: if you wire two
10 Gbit/s links between two switches, one sits idle while you pay for both. Link aggregation solves
that by turning multiple physical cables into a single logical link, and neighbour discovery lets
switches confirm which cables actually plug into which ports. This lesson explains the Link
Aggregation Control Protocol (LACP), per-flow load balancing, and the Link Layer Discovery Protocol
(LLDP).

## Why bundle cables into a LAG

A **Link Aggregation Group (LAG)** — also called a **bond** in Linux or an **EtherChannel** /
**port-channel** on Cisco — combines several parallel physical links between the *same* two
devices into one logical interface.

Because the bridge sees one logical port instead of two separate ports:

- **No loop forms:** Spanning Tree Protocol (STP) sees a single link and blocks nothing. Both
  cables carry traffic at the same time.
- **Aggregate bandwidth:** two 10 Gbit/s cables provide 20 Gbit/s of combined capacity across many
  conversations.
- **Fast failover:** if one cable breaks, the switch simply removes that member from its hash
  table and shifts flows to the surviving members — typically in milliseconds when physical link
  carrier drops, or within 3 seconds in LACP fast mode if the link fails silently.

You *can* configure a **static** LAG with no control protocol, forcing both sides to bundle
unconditionally. That is dangerous: if a technician accidentally plugs one cable into the wrong
switch, or removes the LAG on one side during maintenance, the static side keeps sending traffic
into a loop or a black hole. LACP prevents that by checking both ends before a cable carries a
single user frame.

## How LACP works (IEEE 802.1AX)

The **Link Aggregation Control Protocol (LACP)** — originally Institute of Electrical and
Electronics Engineers (IEEE) 802.3ad, now IEEE 802.1AX-2020 — runs on every member port of a LAG.
Each switch sends small control frames called **Link Aggregation Control Protocol Data Units
(LACPDUs)** to the reserved Slow Protocols multicast Media Access Control (MAC) address
`01:80:c2:00:00:02` with EtherType `0x8809` and subtype `0x01`. Like Spanning Tree Bridge Protocol
Data Units (BPDUs), switches never forward Slow Protocols frames across a bridge.

### Actor, Partner and the matching rules

Inside every LACPDU, the sending switch describes itself (**Actor**) and what it last heard from
the far end (**Partner**) using Type-Length-Value (TLV) blocks:

```figure
type: stack
title: LACPDU frame layout (IEEE 802.1AX §6.4.2.2)
layers:
  - {name: Subtype & Ver, bytes: 2, note: "0x01 · 0x01", about: "Slow Protocols Subtype (0x01 = LACP) and Version Number (0x01)"}
  - {name: Actor TLV, bytes: 20, note: "Type 0x01", highlight: true, about: "Sending switch's own System ID, Key, Port and State"}
  - {name: Partner TLV, bytes: 20, note: "Type 0x02", highlight: true, about: "Last LACP information heard from the far-end switch"}
  - {name: Collector TLV, bytes: 16, note: "Type 0x03", about: "Collector Max Delay (2 bytes) + 12 reserved bytes"}
  - {name: Terminator + Pad, bytes: 52, note: "Type 0x00 · 50 B pad", about: "Terminator TLV (2 bytes) followed by 50 reserved zero bytes"}
```

```figure
type: header
title: LACPDU Actor Information TLV (IEEE 802.1AX §6.4.2.2), healthy fast active member
fields:
  - {name: TLV Type, short: Type, bits: 8, value: "0x01", about: "0x01 = Actor Information (0x02 = Partner Information, identical layout)"}
  - {name: Actor Information Length, short: Len, bits: 8, value: 20, about: "Length of this TLV in bytes (always 20)"}
  - {name: Actor System Priority, short: Sys Prio, bits: 16, value: 32768, about: "Tie-breaker priority for which switch controls port selection (lower wins)"}
  - {name: Actor System, short: System MAC, bits: 48, about: "6-byte base MAC address of the sending switch"}
  - {name: Actor Key, short: Key, bits: 16, value: 1, about: "Operational key identifying which LAG bundle this port belongs to"}
  - {name: Actor Port Priority, short: Port Prio, bits: 16, about: "Port tie-breaker priority within the LAG"}
  - {name: Actor Port, short: Port, bits: 16, about: "Physical port number on the sending switch"}
  - {name: Expired, short: E, bits: 1, value: 0, about: "Receive machine is in Expired state (partner timed out)"}
  - {name: Defaulted, short: D, bits: 1, value: 0, about: "Using default Partner values (no LACPDUs heard)"}
  - {name: Distributing, short: Di, bits: 1, value: 1, highlight: true, about: "Transmitting user frames on this member"}
  - {name: Collecting, short: C, bits: 1, value: 1, highlight: true, about: "Accepting incoming user frames on this member"}
  - {name: Synchronization, short: S, bits: 1, value: 1, about: "Link is IN_SYNC with the aggregator"}
  - {name: Aggregation, short: Ag, bits: 1, value: 1, about: "Link is aggregatable (not Individual)"}
  - {name: LACP Timeout, short: T, bits: 1, value: 1, about: "1 = Short/fast (1 s / 3 s), 0 = Long/slow (30 s / 90 s)"}
  - {name: LACP Activity, short: Ac, bits: 1, value: 1, about: "1 = Active (sends LACPDUs), 0 = Passive (replies only)"}
  - {name: Reserved, bits: 24, value: 0, about: "Reserved; set to zero"}
```

| Field | Size | Purpose | Worked example (`sw1` → `sw2`) |
|---|---|---|---|
| **System Priority** | 2 bytes | Tie-breaker for which switch decides which ports are active when members exceed the limit (lower wins; default `32768`) | `32768` (`0x8000`) |
| **System MAC** | 6 bytes | Base MAC address of the switch; together with System Priority it forms the **System ID** | `1a:d2:02:ff:00:00` |
| **Operational Key** | 2 bytes | Identifies which LAG bundle this port belongs to (must match across all members of the same bundle) | `1` (for `lag1`) |
| **Port Priority & Port Number** | 4 bytes | Identifies this physical port on the switch (default priority `32768` or `128` depending on vendor) | `1` (`ethernet-1/1`) |
| **State** | 1 byte | 8 bit flags showing LACP mode, timer and readiness | `0x3f` (Active, Short, Agg, Sync, Coll, Dist) |

Two cables can join the **same** active bundle only if both cables see the **same Partner System
ID** and the **same Partner Operational Key** (and both run at the same speed and duplex). If
cable 2 was accidentally plugged into `sw3` instead of `sw2`, `sw1` sees a different Partner
System ID on cable 2 and refuses to aggregate it with cable 1.

### Active vs Passive and Fast vs Slow timers

Two bits in the 1-byte **State** field control how and when LACPDUs are sent:

- **LACP Activity (bit 0):** **Active** sends LACPDUs unconditionally; **Passive** stays silent
  until it hears an LACPDU from the far end, then replies. At least one end must be Active —
  Passive + Passive never forms a bundle. Best practice is Active on both ends.
- **LACP Timeout (bit 1):** **Short (fast)** requests the partner to send an LACPDU every **1
  second** and times out after **3 seconds** (3 missed frames). **Long (slow)** sends every **30
  seconds** and times out after **90 seconds**. Notice that each side's timeout flag tells its
  *partner* how fast to send.

The remaining state bits track the port's lifecycle from idle to forwarding:

```mermaid
stateDiagram-v2
  [*] --> Detached: link up, send Actor LACPDU
  Detached --> Attached: Partner System ID & Key match
  Attached --> InSync: Aggregation & Synchronization set
  InSync --> Collecting: ready to receive frames
  Collecting --> CollectingDistributing: partner also InSync (Distributing set)
  CollectingDistributing --> Detached: link down or 3× LACP timeout
```

When a port is healthy and passing traffic in fast active mode, six bits are set: Activity
(`0x01`), Short Timeout (`0x02`), Aggregation (`0x04`), Synchronization (`0x08`), Collecting
(`0x10`) and Distributing (`0x20`) — hex **`0x3f`**. If you ever see `Defaulted` (`0x40`) or
`Expired` (`0x80`), the switch has not heard valid LACPDUs from the partner.

### What goes wrong with LACP

- **Mismatched partner or missing member config:** one cable isn't added to the LAG on the far
  end. On Linux bonding, that member stays in its own separate **Aggregator ID** with Partner MAC
  `00:00:00:00:00:00`, so the bundle runs on half its capacity silently — users don't notice until
  the other cable fails.
- **Passive-Passive deadlock:** both ends wait for the other to speak first; neither sends an
  LACPDU, and the LAG never comes up.

## Per-flow hashing: how a LAG shares traffic

Once both cables are **Collecting** and **Distributing**, how does the switch decide which cable
carries each frame?

The obvious idea — alternate frames round-robin (frame 1 on cable A, frame 2 on cable B) — breaks
real networks. Slightly different queue depths or cable lengths make frame 2 arrive before frame
1. Transmission Control Protocol (TCP) interprets out-of-order packets as packet loss, triggers
fast retransmit, and slashes throughput.

Instead, IEEE 802.1AX requires **per-conversation (per-flow) distribution**. For every outgoing
frame, the switch feeds selected immutable header fields into a **hash function**, takes the
result modulo the number of active members, and sends the frame out that member:

```mermaid
flowchart LR
  F["Outgoing frame"] --> H["Hash selected fields<br/>(MACs, IPs, ports)"]
  H --> M{"hash mod 2"}
  M -- "0" --> C1["Member 1 (eth1)"]
  M -- "1" --> C2["Member 2 (eth2)"]
```

Because every packet in the same flow carries the exact same addresses and port numbers, every
packet in that flow hashes to the **same cable** and arrives in order.

| Hash policy | Fields hashed | When it spreads well | When it lumps onto one cable |
|---|---|---|---|
| **Layer 2** (`layer2`) | Source & destination MAC | Many hosts talking across a pure L2 switch | Two routers or two servers talking to each other (only one pair of MACs) |
| **Layer 2+3** (`layer2+3`) | MACs + source & destination Internet Protocol (IP) | Routed traffic between many IP subnets | One pair of hosts running many parallel connections |
| **Layer 3+4** (`layer3+4`) | Source & destination IP + TCP/UDP source & destination ports | Multiple connections between even two hosts (e.g. 8 User Datagram Protocol (UDP) flows with different source ports) | One single massive flow (one TCP backup stream) |

Two important consequences follow from hashing:

1. **Each direction hashes independently.** `sw2` chooses which cable carries `sw2 -> sw1` traffic
   using `sw2`'s hash policy; `sw1` chooses for `sw1 -> sw2` using `sw1`'s policy. They do not need
   to match.
2. **The single-flow ceiling.** A single TCP or UDP flow between one pair of ports can *never*
   exceed the speed of one member cable. Two 10 Gbit/s cables give 20 Gbit/s aggregate across many
   flows, and 10 Gbit/s for any single flow.

## Link Layer Discovery Protocol (LLDP, IEEE 802.1AB)

A LAG works even if two cables are crossed (`sw1 e1-1` plugged into `sw2 eth2`, and `sw1 e1-2`
plugged into `sw2 eth1`). Everything passes traffic until maintenance night, when someone pulls
the wrong cable because the spreadsheet didn't match the rack.

**LLDP** (IEEE 802.1AB-2016) lets every directly connected device introduce itself periodically.
Every **30 seconds** (`msgTxInterval`), each LLDP-enabled port transmits one **Link Layer Discovery
Protocol Data Unit (LLDPDU)** to the reserved **Nearest Bridge** multicast MAC address **`01:80:c2:00:00:0e`** with
EtherType **`0x88cc`**. Because switches never forward frames sent to `01:80:c2:00:00:0e`, an LLDP
frame never travels more than **one physical hop**.

### TLV frame layout

An LLDPDU is a chain of **Type-Length-Value (TLV)** blocks. Each TLV starts with a 2-byte header:
a 7-bit **Type** and a 9-bit **Length** (in bytes), followed by the **Value**:

```figure
type: stack
title: LLDPDU TLV sequence (IEEE 802.1AB-2016 §8.2)
layers:
  - {name: Chassis ID TLV, note: "Type 1 · mandatory", highlight: true, about: "Uniquely identifies the neighbour device (usually its base MAC)"}
  - {name: Port ID TLV, note: "Type 2 · mandatory", highlight: true, about: "Identifies the exact far-end port (e.g. eth2 or port MAC)"}
  - {name: TTL TLV, bytes: 4, note: "Type 3 · 120 s", about: "How long the receiver keeps this neighbour record"}
  - {name: Optional TLVs, note: "Types 4–8", about: "Port Description, System Name, System Description, Capabilities, Management Address"}
  - {name: End of LLDPDU, bytes: 2, note: "Type 0 · Len 0", about: "Marks the end of the LLDPDU"}
```

```figure
type: header
width: 16
title: LLDP TLV format (IEEE 802.1AB-2016 §8.4.1)
fields:
  - {name: TLV Type, short: Type, bits: 7, highlight: true, about: "Identifies the TLV (0 = End, 1 = Chassis ID, 2 = Port ID, 3 = TTL, 4–8 = optional)"}
  - {name: TLV Information String Length, short: Length, bits: 9, about: "Length of the value field in bytes (0–511)"}
  - {name: TLV Information String, short: Value, bytes: var, about: "Payload bytes for this TLV (omitted when Length is 0)"}
```

Every valid LLDPDU must begin with three **mandatory TLVs** in order — Chassis ID, Port ID and Time
to Live (TTL) — and end with Type 0:

| TLV Type | Name | Mandatory? | What it tells you |
|---|---|---|---|
| `1` | **Chassis ID** | Yes | Uniquely identifies the neighbour device (usually its base MAC address) |
| `2` | **Port ID** | Yes | Identifies the exact far-end port (interface name like `eth2`, or port MAC) |
| `3` | **Time to Live (TTL)** | Yes | How long the receiver should keep this record before expiring it (typically **120 s** in 802.1AB-2005/`lldpd`, or `(30 × 4) + 1 = 121 s` in 802.1AB-2016; `0` means "forget me now") |
| `4` | **Port Description** | Optional | Human-configured description of the far-end port |
| `5` | **System Name** | Optional | The neighbour's hostname (e.g. `sw2`) |
| `6` | **System Description** | Optional | Operating system and version (e.g. `SRLinux-v25.10.1` or Linux kernel version) |
| `7` | **System Capabilities** | Optional | Whether the neighbour is a bridge, router, phone, or access point |
| `8` | **Management Address** | Optional | IP address used to manage the neighbour |
| `0` | **End of LLDPDU** | Yes | Length 0; marks the end of the TLV list |

### What goes wrong with LLDP

- **Information leak on access ports:** because LLDP advertises device model, exact OS version and
  management IP, leaving it enabled on untrusted desk ports hands an attacker free reconnaissance.
  Disable LLDP (or restrict transmitted TLVs) on user-facing ports.
- **Wrong port ID subtype:** some daemons default to advertising a port's MAC address instead of
  its interface name (`eth2`), making cabling audits harder until configured to send `ifname`.
- **Cisco Discovery Protocol (CDP):** Cisco's older proprietary equivalent does the same job over
  multicast `01:00:0c:cc:cc:cc`, but only between Cisco devices; LLDP works across every vendor.

## Check your understanding

1. Two switches are connected by two cables. `sw1` is configured for LACP **Passive**, and `sw2`
   is also configured for LACP **Passive**. Will the LAG form?

   <details class="deeper"><summary>Answer</summary>

   No. A Passive port only responds to incoming LACPDUs and never initiates them. At least one end
   must be **Active** (and best practice is Active on both ends).

   </details>

2. `pc2` opens eight simultaneous UDP streams to `pc1` using eight different source ports, all
   crossing a two-cable LAG configured with the `layer2` hash policy. How will the traffic split
   across the two cables?

   <details class="deeper"><summary>Answer</summary>

   All eight streams will land on **one** cable. The `layer2` policy hashes only source and
   destination MAC addresses, which are identical for all eight streams between `pc2` and `pc1`.
   Switching to `layer3+4` includes the UDP source ports in the hash and spreads the flows across
   both cables.

   </details>

3. A technician accidentally plugs the second cable of a two-link LAG on `sw1` into `sw3` instead
   of `sw2`. How does LACP protect the network?

   <details class="deeper"><summary>Answer</summary>

   `sw1` reads the Partner System ID in the LACPDUs arriving on each cable. Because cable 2 reports
   `sw3`'s System ID instead of `sw2`'s, LACP refuses to bundle cable 2 with cable 1, preventing a
   loop or black hole.

   </details>

4. Why does an LLDP frame sent by `sw2` never appear in `pc1`'s LLDP neighbour table on the far
   side of `sw1`?

   <details class="deeper"><summary>Answer</summary>

   LLDP frames are sent to the Nearest Bridge multicast address `01:80:c2:00:00:0e`. Standard
   802.1D/802.1Q bridges are required never to forward frames to that address, so LLDP is strictly
   link-local.

   </details>

## Where you'll see this

- `switching-lacp-lldp-lag`: building a live 802.3ad / LACP bundle between Nokia SR Linux and a
  Linux bridge and watching partner negotiation.
- `switching-lacp-lldp-hashing`: measuring single-cable saturation under `layer2`, switching to
  `layer3+4` to spread eight UDP flows, and pulling a cable to verify sub-second failover.
- `switching-lacp-lldp-lldp`: running `lldpd` to catch crossed cables inside a working LAG and
  correcting port descriptions.
- `switching-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
