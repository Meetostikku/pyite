# Link aggregation, hashing and LLDP

Spanning tree keeps a network loop-free, but it does so by blocking spare cables. If you wire two
10 Gbit/s links between two switches, one sits idle while you pay for both. Link aggregation solves
that by turning multiple physical cables into a single logical link. Neighbour discovery lets
switches confirm which cables actually plug into which ports. This lesson explains the Link
Aggregation Control Protocol (LACP), per-flow load balancing, and the Link Layer Discovery Protocol
(LLDP).

## Why bundle cables into a LAG

A **Link Aggregation Group (LAG)** combines several parallel physical links between the *same* two
devices into one logical interface. Linux calls it a **bond**; Cisco calls it an **EtherChannel**
or **port-channel**.

Because the bridge sees one logical port instead of two separate ports:

- **No loop forms:** Spanning Tree Protocol (STP) sees a single link and blocks nothing. Both
  cables carry traffic at the same time.
- **Aggregate bandwidth:** two 10 Gbit/s cables provide 20 Gbit/s of combined capacity across many
  conversations.
- **Fast failover:** if one cable breaks, the switch simply removes that member from its hash
  table and shifts flows to the surviving members. It does so as soon as it notices the carrier
  drop; how quickly depends on the platform and its link-monitoring settings. If the link fails
  silently, it does so after 3 missed LACP messages (3 × 1 s) in LACP fast mode.

You *can* configure a **static** LAG with no control protocol, forcing both sides to bundle
unconditionally. That is dangerous. A technician may plug one cable into the wrong switch by
accident, or remove the LAG on one side during maintenance. The static side then keeps sending
traffic into a loop or a black hole. LACP prevents that by checking both ends before a cable carries a
single user frame.

The stage draws each switch pair with one line, so the tables carry the two cables. Watch what
spanning tree does with two plain cables, and what changes once they're a LAG.

```show
title: Two cables, first as a loop and then as one LAG
text: sw1 and sw2 are joined by cable 1 and cable 2, both 10 Gbit/s. The two cables are drawn as one line.
simplifies: The two parallel cables share one drawn link; the tables show each cable's state. Spanning tree's timers are left out.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    pc2: {at: [40, 230], kind: host}
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    srv: {at: [680, 135], kind: host}
  links: [pc1-sw1, pc2-sw1, {sw1-sw2: 2 cables}, sw2-srv]
tables:
  "the two cables":
    columns: [cable, spanning tree sees, "carries traffic?"]
    rows:
      - [cable 1, "port of its own", "yes"]
      - [cable 2, "port of its own", "no: blocked"]
simulate:
  - caption: As two separate ports, the cables form a loop between sw1 and sw2, so spanning tree blocks one. You've paid for 20 Gbit/s and get 10.
    send: [{path: [pc1, sw1, sw2, srv], label: "all traffic on cable 1", color: "#e8590c"}]
  - caption: Bundle them into a LAG. Spanning tree now sees one logical port, lag1, on each switch. One link can't make a loop, so nothing is blocked.
    ports: {sw1:sw2: {text: "lag1 · fwd", tone: ok}, sw2:sw1: {text: "lag1 · fwd", tone: ok}}
    tables: {"the two cables": {set: [[cable 1, "member of lag1", "yes"], [cable 2, "member of lag1", "yes"]]}}
  - caption: Different conversations now spread over both cables, for up to 20 Gbit/s in total.
    send:
      - {path: [pc1, sw1, sw2, srv], label: "flow A · cable 1", color: "#e8590c"}
      - {path: [pc2, sw1, sw2, srv], label: "flow B · cable 2", color: "#c2255c", at: 0.3}
  - caption: Cable 1 breaks. sw1 removes it from the LAG and moves its flows to cable 2 as soon as it notices the link is down (how quickly depends on the platform and its link-monitoring settings). The LAG stays up and spanning tree never notices.
    tables: {"the two cables": {set: [[cable 1, "member of lag1", "no: down"]]}}
    ports: {sw1:sw2: {text: "lag1 · 1 of 2", tone: warn}}
    send: [{path: [pc1, sw1, sw2, srv], label: "flow A · cable 2", color: "#e8590c"}]
```

```quiz
question: "Why does spanning tree block nothing between sw1 and sw2 once their two cables form a LAG?"
choices:
  - text: "It sees the LAG as one logical port on each switch, and one link can't form a loop"
    correct: true
    why: "The bundle hides its members from spanning tree. Two separate cables would be a loop; one logical link isn't."
  - text: "LAG members are faster, so spanning tree prefers them"
    why: "Spanning tree doesn't choose between members at all; it never sees them individually."
  - text: "Spanning tree is turned off on switches with a LAG"
    why: "Spanning tree still runs and protects the rest of the network. It simply has nothing to block on this one link."
```

```quiz
question: "Why is a static LAG (no LACP) dangerous if a technician plugs cable 2 into the wrong switch?"
choices:
  - text: "The static side keeps sending traffic down cable 2 regardless, into a loop or a black hole, because nothing checks the far end"
    correct: true
    why: "A static LAG bundles whatever is plugged in. LACP would notice the different partner and keep cable 2 out of the bundle."
  - text: "The static LAG stops working entirely"
    why: "That would be safer. The danger is that it keeps working on the wrong cable and silently misdelivers traffic."
  - text: "Spanning tree blocks the whole LAG"
    why: "Spanning tree sees one logical port and may not notice anything is wrong. That's why LACP's checks matter."
```

## How LACP works (IEEE 802.1AX)

**LACP** runs on every member port of a LAG. It was originally Institute of Electrical and
Electronics Engineers (IEEE) 802.3ad, and is now IEEE 802.1AX-2020. Each switch sends small control
frames called **Link Aggregation Control Protocol Data Units (LACPDUs)**. They go to the reserved
Slow Protocols multicast Media Access Control (MAC) address `01:80:c2:00:00:02`, with EtherType
`0x8809` and subtype `0x01`. Switches never forward Slow Protocols frames across a bridge, just as
they never forward spanning tree's Bridge Protocol Data Units (BPDUs).

### Actor, Partner and the matching rules

Inside every LACPDU, the sending switch describes itself (**Actor**) and what it last heard from
the far end (**Partner**) using Type-Length-Value (TLV) blocks:

```figure
type: stack
title: LACPDU frame layout
note: "Layout from IEEE 802.1AX §6.4.2.2."
layers:
  - {name: Subtype & Ver, bytes: 2, note: "0x01 · 0x01", about: "Slow Protocols Subtype (0x01 = LACP) and Version Number (0x01)"}
  - {name: Actor TLV, bytes: 20, note: "Type 0x01", highlight: true, about: "Sending switch's own System ID, Key, Port and State"}
  - {name: Partner TLV, bytes: 20, note: "Type 0x02", highlight: true, about: "Last LACP information heard from the far-end switch"}
  - {name: Collector TLV, bytes: 16, note: "Type 0x03", about: "Collector Max Delay (2 bytes) + 12 reserved bytes"}
  - {name: Terminator + Pad, bytes: 52, note: "Type 0x00 · 50 B pad", about: "Terminator TLV (2 bytes) followed by 50 reserved zero bytes"}
```

```figure
type: header
title: LACPDU Actor Information TLV, healthy fast active member
note: "Layout from IEEE 802.1AX §6.4.2.2."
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
| **System Priority** | 2 bytes | Tie-breaker for which switch decides which ports are active when members exceed the limit (lower wins; `32768` on most switches, `65535` on a Linux bond) | `32768` (`0x8000`) |
| **System MAC** | 6 bytes | Base MAC address of the switch; together with System Priority it forms the **System ID** | `1a:d2:02:ff:00:00` |
| **Operational Key** | 2 bytes | Identifies which LAG bundle this port belongs to (must match across all members of the same bundle) | `1` (for `lag1`) |
| **Port Priority & Port Number** | 4 bytes | Identifies this physical port on the switch (the default priority varies by vendor: `32768` on Cisco, `255` on a Linux bond) | `1` (`ethernet-1/1`) |
| **State** | 1 byte | 8 bit flags showing LACP mode, timer and readiness | `0x3f` (Active, Short, Agg, Sync, Coll, Dist) |

Two cables can join the **same** active bundle only if both cables see the **same Partner System
ID** and the **same Partner Operational Key**. Both must also run at the same speed and duplex.
Suppose cable 2 was accidentally plugged into `sw3` instead of `sw2`. Then `sw1` sees a different
Partner System ID on cable 2 and refuses to aggregate it with cable 1.

Here is that miscabling, played out with the Partner System ID each cable reports.

```show
title: LACP keeps a miscabled member out of the bundle
text: sw1 has two cables in lag1, key 1. Cable 1 goes to sw2; cable 2 was plugged into sw3 by mistake.
simplifies: Slowed down; LACPDUs repeat every second in fast mode and only the first exchange is drawn. System IDs are shortened.
stage:
  nodes:
    sw1: {at: [80, 135], kind: switch, label: "system 8000.…:01"}
    sw2: {at: [400, 40], kind: switch, label: "system 8000.…:02"}
    sw3: {at: [400, 230], kind: switch, label: "system 8000.…:03"}
  links: [{sw1-sw2: cable 1}, {sw1-sw3: cable 2}]
tables:
  "sw1: lag1 members":
    columns: [cable, partner system ID, partner key, state]
    rows:
      - [cable 1, "-", "-", detached]
      - [cable 2, "-", "-", detached]
simulate:
  - caption: Both cables come up, and sw1 sends an LACPDU on each, describing itself as Actor, system 8000.…:01, key 1.
    send:
      - {from: sw1, to: sw2, label: "LACPDU actor …:01 key 1", color: "#1c7ed6"}
      - {from: sw1, to: sw3, label: "LACPDU actor …:01 key 1", color: "#1c7ed6"}
  - caption: Each far switch answers with its own Actor details. sw1 records them as the Partner on each cable.
    send:
      - {from: sw2, to: sw1, label: "actor …:02 key 1", color: "#1c7ed6"}
      - {from: sw3, to: sw1, label: "actor …:03 key 7", color: "#1c7ed6"}
    tables: {"sw1: lag1 members": {set: [[cable 1, "8000.…:02", "1", attached], [cable 2, "8000.…:03", "7", attached]]}}
  - caption: Members of one bundle must see the same Partner System ID and key. Cable 2's partner is a different switch, so sw1 refuses to bundle it with cable 1; it stays out on its own and carries no lag1 traffic.
    ports: {sw1:sw3: {text: not bundled, tone: bad}}
    tables: {"sw1: lag1 members": {set: [[cable 2, "8000.…:03", "7", "individual, not in lag1"]]}}
  - caption: Cable 1 reaches Synchronization, Collecting and Distributing, state 0x3f, and carries all of lag1's traffic. No frame was ever sent into sw3 by mistake.
    ports: {sw1:sw2: {text: "lag1 · 0x3f", tone: ok}}
    tables: {"sw1: lag1 members": {set: [[cable 1, "8000.…:02", "1", "collecting + distributing"]]}}
```

Two timing settings decide how fast a silent failure is caught. This card runs a fast, active member
through one.

```show
title: Active meets passive, then a silent failure in fast mode
text: sw1 is LACP Active with a short timeout; sw2 is Passive.
simplifies: One member cable, slowed down. A silent failure here means the cable stays up but LACPDUs stop arriving.
stage:
  nodes:
    sw1: {at: [80, 135], kind: switch, label: active · fast}
    sw2: {at: [420, 135], kind: switch, label: passive}
  links: [{sw1-sw2: cable 1}]
tables:
  "sw1: cable 1 state bits":
    columns: [moment, state byte, meaning]
    rows: [[link up, "0x03", "active, short timeout"]]
simulate:
  - caption: sw1 is Active, so it sends an LACPDU as soon as the link is up. Its Timeout bit says short, which asks sw2 to send one every second.
    send: [{from: sw1, to: sw2, label: "LACPDU · active · fast", color: "#1c7ed6"}]
  - caption: sw2 is Passive, so it was silent until now, but it answers what it hears. If both ends were Passive, nobody would speak first and the bundle would never form.
    send: [{from: sw2, to: sw1, label: "LACPDU · passive", color: "#1c7ed6"}]
  - caption: The Partner details match, so the port goes in sync and starts collecting and distributing. The state byte reaches 0x3f.
    tables: {"sw1: cable 1 state bits": {set: [[in use, "0x3f", "aggregating, in sync, collecting, distributing"]]}}
    ports: {sw1:sw2: {text: "0x3f", tone: ok}}
  - caption: Something in the path fails in one direction; the cable's carrier stays up, but sw2's LACPDUs stop arriving. After 3 missed LACPDUs, 3 seconds in fast mode, sw1 marks the partner expired and stops using the cable. In slow mode it would take 90 seconds.
    send: [{from: sw2, to: sw1, label: LACPDU, color: "#c92a2a", drop: "lost"}]
    ports: {sw1:sw2: {text: "expired · 0x80…", tone: bad}}
    tables: {"sw1: cable 1 state bits": {set: [[after 3 s, "Expired set", "partner timed out; not distributing"]]}}
```

```quiz
question: "sw1's two cables in lag1 report Partner System IDs 8000.…:02 and 8000.…:03. What does LACP do?"
choices:
  - text: "Keeps them apart: only cables with the same Partner System ID and key can share one bundle"
    correct: true
    why: "Different partner IDs mean the cables lead to different switches. Bundling them could send traffic into a loop or the wrong switch, so LACP refuses."
  - text: "Bundles them anyway, because both are configured in lag1"
    why: "Configuration says what you intended; LACP checks what is really on the other end. A different partner keeps the cable out."
  - text: "Shuts down both cables until the problem is fixed"
    why: "The correctly cabled member keeps working. Only the mismatched one is left out of the bundle."
```

```quiz
question: "Both ends of a LAG are set to LACP Passive. What happens?"
choices:
  - text: "The LAG never comes up: Passive only answers LACPDUs, so nobody sends the first one"
    correct: true
    why: "At least one end has to be Active. Best practice is Active on both, so either side can start the exchange."
  - text: "It comes up in slow mode instead of fast mode"
    why: "Passive and Active is about who speaks first; fast and slow is about how often. Two Passive ends never speak at all."
  - text: "It falls back to a static LAG"
    why: "LACP doesn't fall back to static bundling; that would bring back the danger LACP exists to prevent."
```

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

<details class="deeper"><summary>Going deeper: which ports become active, and LAGs to two switches</summary>

**Selecting members.** A LAG may have more candidate cables than the platform will use at once.
The limit depends on the platform, and extra members can wait in reserve as "hot standby". The two
ends must agree which members carry traffic, or one side would send on a cable the other ignores.
LACP settles it without a vote. The switch with the better **System ID** (lower System Priority,
then lower MAC) decides, ranking its ports by Port Priority then Port Number. The other side
follows.

**Aggregators.** Inside a switch, each port is attached to an **aggregator**, the logical interface
that collects the members. Ports whose Actor Key, Partner System ID and Partner Key all match end up
on the same aggregator. A port may match nothing: a wrong partner, or a far end that isn't in LACP
mode. Depending on the platform, it is then either left **Individual**, forwarding as a plain port,
or held down. A Linux bond with several aggregators picks one to use (its `ad_select` setting). So
a miscabled member is silently left out instead of joining.

**One LAG, two switches.** Servers often need a LAG whose two cables go to *two different*
switches, so a whole switch can fail. LACP only accepts members with the same Partner System ID,
so the two switches must pretend to be one. They send the **same System ID and key** and coordinate
over a link between them. Vendors call this Multi-Chassis LAG (MLAG), virtual port-channel (vPC) or
Ethernet Virtual Private Network (EVPN) multihoming with an Ethernet Segment. To the server it is an
ordinary LAG. The hard part is keeping MAC tables and failure handling consistent across two boxes,
and that is the vendors' job.

</details>

### What goes wrong with LACP

- **Mismatched partner or missing member config:** one cable isn't added to the LAG on the far
  end. On Linux bonding, that member stays in its own separate **Aggregator ID** with Partner MAC
  `00:00:00:00:00:00`. The bundle silently runs on half its capacity, and users don't notice until
  the other cable fails.
- **Passive-Passive deadlock:** both ends wait for the other to speak first; neither sends an
  LACPDU, and the LAG never comes up.

## Per-flow hashing: how a LAG shares traffic

Once both cables are **Collecting** and **Distributing**, how does the switch decide which cable
carries each frame?

The obvious idea is to alternate frames round-robin: frame 1 on cable A, frame 2 on cable B. That
breaks real networks. Slightly different queue depths or cable lengths make frame 2 arrive before frame
1. Transmission Control Protocol (TCP) interprets out-of-order packets as packet loss, triggers
fast retransmit, and slashes throughput.

Instead, IEEE 802.1AX requires **per-conversation (per-flow) distribution**. For every outgoing
frame, the switch feeds selected header fields that never change within a flow into a **hash
function**. It takes the result modulo the number of active members, and sends the frame out that
member:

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
| **Layer 2** (`layer2`) | Source & destination MAC | Many hosts talking across a pure Layer 2 switch | Two routers or two servers talking to each other (only one pair of MACs) |
| **Layer 2+3** (`layer2+3`) | MACs + source & destination Internet Protocol (IP) | Routed traffic between many IP subnets | One pair of hosts running many parallel connections |
| **Layer 3+4** (`layer3+4`) | Source & destination IP + TCP or User Datagram Protocol (UDP) source & destination ports | Multiple connections between even two hosts (e.g. 8 UDP flows with different source ports) | One single massive flow (one TCP backup stream) |

Two important consequences follow from hashing:

1. **Each direction hashes independently.** `sw2` chooses which cable carries `sw2 -> sw1` traffic
   using `sw2`'s hash policy; `sw1` chooses for `sw1 -> sw2` using `sw1`'s policy. They do not need
   to match.
2. **The single-flow ceiling.** A single TCP or UDP flow between one pair of ports can *never*
   exceed the speed of one member cable. Two 10 Gbit/s cables give 20 Gbit/s aggregate across many
   flows, and 10 Gbit/s for any single flow.

<details class="deeper"><summary>Going deeper: hash details that surprise people in production</summary>

**Linux's hash.** A Linux bond in 802.3ad mode defaults to `layer2`. It combines the source and
destination MAC addresses (and the EtherType) with an exclusive OR, and takes the result modulo the
number of active members. `layer3+4` folds in the IP addresses and the TCP or UDP ports. IP
fragments carry no port numbers after the first, so for them it falls back to the addresses only. The policy chooses only
the *outgoing* member; the partner chooses for the other direction.

**Rehashing on failure.** With plain modulo hashing, losing one member of four changes the result
for most flows, not just the ones on the dead cable. Flows on healthy members briefly move and may
reorder. Some switches offer **resilient hashing**, which moves only the flows that were on the
failed member and leaves the rest where they were.

**Polarisation.** Suppose every switch in a path uses the same hash on the same fields. A flow that
hashed to "member 0" at the first switch then hashes to "member 0" at every switch after it, and the
other members stay idle. Cisco documents this for equal-cost routes as "Cisco Express Forwarding
(CEF) polarization". It mixes a per-router seed into the hash to avoid it.

**What a LAG can't fix.** Two big flows can land on the same member by chance while another member
sits idle; hashing balances *on average*, over many flows. Monitoring each member's utilisation,
not just the LAG's, is how you spot it.

</details>

Step through the three hash policies with the same traffic, and see where each one puts it.

```show
title: The same flows under three hash policies
text: pc1 and pc2 send traffic to srv across a two-member LAG. Each row is one flow.
simplifies: The hash results are illustrative, not computed. The two members share one drawn link; the table shows which one each flow uses.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    pc2: {at: [40, 230], kind: host}
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    srv: {at: [680, 135], kind: host}
  links: [pc1-sw1, pc2-sw1, {sw1-sw2: lag1}, sw2-srv]
tables:
  "sw1: member chosen per flow":
    columns: [flow, layer2, layer3+4]
    rows: []
simulate:
  - caption: pc1 opens two connections to srv, from source ports 40001 and 40002. Under the layer2 policy only MACs are hashed, and both flows have the same pair of MACs, so both land on the same member.
    send:
      - {path: [pc1, sw1, sw2, srv], label: "pc1 :40001", color: "#e8590c"}
      - {path: [pc1, sw1, sw2, srv], label: "pc1 :40002", color: "#e8590c", at: 0.4}
    tables: {"sw1: member chosen per flow": {set: [["pc1 :40001", eth1, eth1], ["pc1 :40002", eth1, eth2]]}}
  - caption: Under layer3+4 the ports are hashed too, so the second connection can pick the other member, as the table's last column shows. Two connections between the same two hosts can now use both cables.
  - caption: pc2 sends one large backup stream. Whatever the policy, every packet of it carries the same addresses and ports, hashes the same way, and stays on one member, so it can never exceed one cable's speed.
    send: [{path: [pc2, sw1, sw2, srv], label: "backup stream", color: "#c2255c"}]
    tables: {"sw1: member chosen per flow": {set: [["pc2 backup", eth2, eth1]]}}
  - caption: srv's replies are hashed by sw2, with sw2's own policy. The two directions of one connection may well use different members, and that's fine; order only matters within each direction.
    send: [{path: [srv, sw2, sw1, pc1], label: "reply", color: "#2b8a3e"}]
```

```quiz
question: "Why does a LAG hash each flow onto one member instead of sending frames round-robin across both?"
choices:
  - text: "Round-robin could deliver a flow's packets out of order, which TCP treats as loss and slows down for"
    correct: true
    why: "Two cables never have exactly the same delay. Keeping each flow on one member keeps its packets in order."
  - text: "Round-robin needs both switches to use the same hash policy"
    why: "Round-robin uses no hash at all. The problem it causes is reordering, not a policy mismatch."
  - text: "Hashing gives every flow exactly half the LAG's bandwidth"
    why: "Hashing does the opposite: each flow gets at most one member. It's many flows together that use the whole LAG."
```

```quiz
question: "Two routers exchange all their traffic across a LAG using the layer2 hash policy. Why does it all end up on one cable?"
choices:
  - text: "There is only one pair of MACs (the two routers'), so every frame hashes the same way"
    correct: true
    why: "layer2 hashes only MAC addresses. Between two routers every frame carries the same two MACs, whatever hosts are behind them. layer3+4 would spread them."
  - text: "Routers can only use one LAG member"
    why: "Routers can use every member. The hash policy decides, and layer2 gives it nothing to tell flows apart."
  - text: "LACP puts router traffic on the first member"
    why: "LACP decides which cables are in the bundle; the hash decides which member each frame uses."
```

## Link Layer Discovery Protocol (LLDP, IEEE 802.1AB)

A LAG works even if two cables are crossed (`sw1 e1-1` plugged into `sw2 eth2`, and `sw1 e1-2`
plugged into `sw2 eth1`). Everything passes traffic until maintenance night, when someone pulls
the wrong cable because the spreadsheet didn't match the rack.

**LLDP** (IEEE 802.1AB-2016) lets every directly connected device introduce itself periodically.
Every **30 seconds** (`msgTxInterval`), each LLDP-enabled port transmits one **Link Layer Discovery
Protocol Data Unit (LLDPDU)**. It goes to the reserved **Nearest Bridge** multicast MAC address
**`01:80:c2:00:00:0e`**, with EtherType **`0x88cc`**. Switches never forward frames sent to
`01:80:c2:00:00:0e`, so an LLDP frame never travels more than **one physical hop**.

### TLV frame layout

An LLDPDU is a chain of **Type-Length-Value (TLV)** blocks. Each TLV starts with a 2-byte header:
a 7-bit **Type** and a 9-bit **Length** (in bytes), followed by the **Value**:

```figure
type: stack
title: LLDPDU TLV sequence
note: "Layout from IEEE 802.1AB-2016 §8.2."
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
title: LLDP TLV format
note: "Layout from IEEE 802.1AB-2016 §8.4.1."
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
| `3` | **Time to Live** | Yes | How long the receiver should keep this record before expiring it (typically **120 s** in 802.1AB-2005/`lldpd`, or `(30 × 4) + 1 = 121 s` in 802.1AB-2016; `0` means "forget me now") |
| `4` | **Port Description** | Optional | Human-configured description of the far-end port |
| `5` | **System Name** | Optional | The neighbour's hostname (e.g. `sw2`) |
| `6` | **System Description** | Optional | Operating system and version (e.g. `SRLinux-v25.10.1` or Linux kernel version) |
| `7` | **System Capabilities** | Optional | Whether the neighbour is a bridge, router, phone, or access point |
| `8` | **Management Address** | Optional | IP address used to manage the neighbour |
| `0` | **End of LLDPDU** | Yes | Length 0; marks the end of the TLV list |

<details class="deeper"><summary>Going deeper: organisation-specific TLVs and LLDP-MED</summary>

Beyond types 0–8, type **127** is the **organisationally specific** TLV: a 3-byte Organizationally
Unique Identifier (OUI) and a subtype say who defined the contents. The IEEE 802.1 and 802.3
working groups use it to carry facts that catch real cabling and configuration errors, including
virtual local area network (VLAN) settings:

| Defined by | Subtype | Carries | Catches |
|---|---|---|---|
| IEEE 802.1 | 1 | Port VLAN ID (the native VLAN) | native VLAN mismatches |
| IEEE 802.1 | 3 | VLAN names | a trunk missing a VLAN |
| IEEE 802.3 | 3 | link aggregation status and aggregated port ID (the subtype lldpd sends) | a cable that should be in a LAG but isn't |
| IEEE 802.3 | 1 | speed and duplex, auto-negotiation | a duplex mismatch |
| IEEE 802.3 | 4 | maximum frame size | a jumbo frame mismatch |

**LLDP-MED** (Media Endpoint Discovery, Telecommunications Industry Association standard TIA-1057)
adds TLVs for IP phones. The switch tells a phone which VLAN to tag its voice traffic with and what
priority to mark. That is how a phone plugged into any desk port lands in the voice VLAN without
configuration.

**Timing.** A new neighbour is answered quickly (a short "fast start" burst of four frames, one a
second), then every 30 s. When a port shuts down cleanly, LLDP sends a final frame with TTL 0, telling the
neighbour to forget it now rather than after 120 s.

</details>

### What goes wrong with LLDP

- **Information leak on access ports:** LLDP advertises the device model, the exact operating system
  version and the management IP. Leaving it enabled on untrusted desk ports hands an attacker free
  reconnaissance. Disable LLDP (or restrict transmitted TLVs) on user-facing ports.
- **Wrong port ID subtype:** some daemons default to advertising a port's MAC address instead of
  its interface name (`eth2`). That makes cabling audits harder until they are configured to send
  `ifname`.
- **Cisco Discovery Protocol (CDP):** Cisco's older proprietary equivalent does the same job over
  multicast `01:00:0c:cc:cc:cc`, but only between Cisco devices; LLDP works across every vendor.

Here is LLDP catching two crossed cables, and stopping at the first hop.

```show
title: LLDP reveals crossed cables and goes only one hop
text: Cable plan says sw1 e1-1 goes to sw2 eth1. On the stage, sw1 e1-1 really lands on sw2 eth2.
simplifies: One of the two cables is drawn; LLDPDUs repeat every 30 seconds and only one round is shown.
stage:
  nodes:
    sw1: {at: [60, 135], kind: switch}
    sw2: {at: [340, 135], kind: switch}
    sw3: {at: [620, 135], kind: switch}
  links:
    - {a: sw1, b: sw2, a_if: e1-1, b_if: eth2}
    - {a: sw2, b: sw3, a_if: eth3, b_if: eth1}
tables:
  "sw1: LLDP neighbours":
    columns: [local port, system name, remote port, TTL]
    rows: []
simulate:
  - caption: sw2 sends an LLDPDU out of every port to the Nearest Bridge address 01:80:c2:00:00:0e. Out of the port facing sw1 it says Chassis ID sw2's MAC, Port ID eth2, TTL 120, System Name sw2.
    send: [{from: sw2, to: sw1, label: "LLDP · sw2 · eth2", color: "#1c7ed6"}]
    tables: {"sw1: LLDP neighbours": {set: [[e1-1, sw2, eth2, "120 s"]]}}
  - caption: sw1's neighbour table now says its e1-1 lands on sw2's eth2, not eth1 as the plan said. You catch the crossed cable before maintenance night, not during it.
    ports: {sw1:e1-1: {text: "plan said eth1", tone: warn}}
  - caption: sw1 sends its own LLDPDU, which sw2 reads and keeps. A bridge never forwards frames sent to 01:80:c2:00:00:0e, so sw3 never sees sw1's announcement; LLDP only ever describes direct neighbours.
    send:
      - {from: sw1, to: sw2, label: "LLDP · sw1 · e1-1", color: "#1c7ed6"}
      - {from: sw2, to: sw3, label: "sw1's LLDPDU", color: "#c92a2a", at: 0.8, drop: "never forwarded"}
  - caption: If sw2 goes quiet, sw1 keeps the entry for its TTL, 120 seconds, then removes it. A device shutting down cleanly can send TTL 0 to be forgotten at once.
    tables: {"sw1: LLDP neighbours": {del: [e1-1]}}
```

```quiz
question: "sw3 is two hops from sw1, with sw2 between them. Does sw3's LLDP table list sw1?"
choices:
  - text: "No: frames to the Nearest Bridge address are never forwarded, so LLDP only sees direct neighbours"
    correct: true
    why: "sw2 reads sw1's LLDPDU and stops it there. That's what makes LLDP useful for cabling: every entry is a real cable on that port."
  - text: "Yes, with a TTL reduced by one hop"
    why: "LLDP's TTL is a hold time in seconds, not a hop count, and the frame isn't passed on at all."
  - text: "Yes, if sw2 is a switch and not a router"
    why: "Even a plain switch never forwards frames to 01:80:c2:00:00:0e. LLDP stays on one link whatever the device is."
```

```quiz
question: "Why might you turn LLDP off, or trim what it sends, on desk ports?"
choices:
  - text: "It tells anyone plugged in the switch's model, software version and management address, free reconnaissance for an attacker"
    correct: true
    why: "Those optional TLVs are handy for engineers and equally handy for attackers. On untrusted ports, send less or nothing."
  - text: "LLDP frames can form a loop on desk ports"
    why: "LLDP frames are never forwarded, so they can't loop. The concern is the information they carry."
  - text: "PCs crash when they receive LLDP"
    why: "PCs simply ignore LLDP or record it. The reason is what the frames reveal, not harm to the PC."
```

## Seen in a running lab

In `switching-lacp-lldp-lag`, sw2 is a Linux switch whose bond driver runs LACP against the SR
Linux switch sw1. Once the bond is up, the kernel's bonding status file lists each member. For each
one it shows the Actor and Partner fields from the LACPDU figures above: system priority, system
MAC, key, port priority, port number and the state bits.

```text
sw2# cat /proc/net/bonding/bond0
Bonding Mode: IEEE 802.3ad Dynamic link aggregation
Transmit Hash Policy: layer2 (0)
...
802.3ad info
LACP active: on
LACP rate: fast
...
System priority: 65535
System MAC address: 02:00:00:00:0b:21
Active Aggregator Info:
	Aggregator ID: 1
	Number of ports: 2
	Actor Key: 15
	Partner Key: 32768
	Partner Mac Address: 1a:d7:02:ff:00:00

Slave Interface: eth1
...
Aggregator ID: 1
...
details actor lacp pdu:
    system priority: 65535
    system mac address: 02:00:00:00:0b:21
    port key: 15
    port priority: 255
    port number: 1
    port state: 63
details partner lacp pdu:
    system priority: 32768
    system mac address: 1a:d7:02:ff:00:00
    oper key: 32768
    port priority: 32768
    port number: 2
    port state: 63
...
```

The top block is the bond as a whole: `LACP rate: fast` (LACPDUs every second), and one aggregator
(ID 1) holding both ports, with sw1 (`1a:d7:02:ff:00:00`) as its partner. Each member then shows the two
halves of the LACPDU it exchanges. The actor is sw2 itself: system priority 65535 (Linux's default) and
key 15, which Linux computes from the link's speed and duplex. The partner is sw1: priority 32768 and
key 32768. sw2's `eth1` is sw1's port 2: the cables cross, which LACP doesn't mind, since it matches
ports by system and key, not by number. Both state values are 63.

Read each member's state value bit by bit with the state field of the Actor Information figure. A
healthy fast, active, in-sync, collecting and distributing member has six bits set: Activity,
Timeout, Aggregation, Synchronization, Collecting and Distributing. Defaulted and Expired are clear.

In `switching-lacp-lldp-lldp`, the same two switches announce themselves with LLDP, and lldpd on
sw2 shows what each port has heard:

```text
sw2# lldpcli show neighbors
-------------------------------------------------------------------------------
LLDP neighbors:
-------------------------------------------------------------------------------
Interface:    eth2, via: LLDP, RID: 1, Time: 0 day, 00:00:40
  Chassis:
    ChassisID:    mac 1a:e4:02:ff:00:00
    SysName:      sw1
    SysDescr:     SRLinux-v25.10.1-399-g90c1dbe35ef sw1 6.8.0-151-generic ...
    Capability:   Router, on
  Port:
    PortID:       ifname ethernet-1/1
    PortDescr:    sw2 eth2
    TTL:          120
-------------------------------------------------------------------------------
Interface:    eth1, via: LLDP, RID: 1, Time: 0 day, 00:00:40
  Chassis:
    ChassisID:    mac 1a:e4:02:ff:00:00
    SysName:      sw1
    ...
  Port:
    PortID:       ifname ethernet-1/2
    PortDescr:    sw2 eth1
    TTL:          120
-------------------------------------------------------------------------------
```

Each block is what one of sw2's ports heard. Both name the same chassis (`ChassisID`, sw1's MAC, and
`SysName: sw1`), and `RID: 1` is lldpd's number for that neighbour, so sw2 knows both cables reach one
switch. The `PortID` is sw1's port name at the far end of each cable: `eth1` lands on `ethernet-1/2` and
`eth2` on `ethernet-1/1`, the crossed cabling the LACP output above implied. `PortDescr` is the
description configured on sw1's port. `TTL: 120` tells sw2 to drop the entry if 120 seconds pass with no
new LLDP frame from that port.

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

   `sw1` reads the Partner System ID in the LACPDUs arriving on each cable. Cable 2 reports `sw3`'s
   System ID instead of `sw2`'s. So LACP refuses to bundle cable 2 with cable 1, preventing a loop or
   black hole.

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
  `layer3+4` to spread eight UDP flows, and pulling a cable to check that no ping is lost.
- `switching-lacp-lldp-lldp`: running `lldpd` to catch crossed cables inside a working LAG and
  correcting port descriptions.
- `switching-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [Linux bonding documentation](https://docs.kernel.org/networking/bonding.html): `ad_actor_sys_prio` default 65535, `actor_port_prio` default 255, `xmit_hash_policy` formulas (System ID table; Going deeper: hash details)
- [Cisco: Troubleshoot EtherChannels on Catalyst 9000 Switches](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html): LACP system and port priority 32768 in Cisco output (System ID table)
- [Cisco Catalyst 2950 command reference, `lacp system-priority`](https://manualslib.com/manual/1203180/Cisco-Catalyst-2950.html?page=194): default 32768; with equal priorities the system MAC decides which switch is in control (Going deeper: which ports become active)
- [Linux kernel `drivers/net/bonding/bond_3ad.c`](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c): 1 s / 30 s LACPDU periods, three-period timeouts, operational key from speed and duplex (Fast failover; Going deeper)
- [Extreme Networks ExtremeXOS: Resilient Hashing](https://documentation.extremenetworks.com/exos_30.6/GUID-430BF50A-3EBB-49FF-B0E2-31628164C118.shtml): only the failed link's flows are redistributed (Going deeper: hash details)
- [Cisco: CEF Polarization](https://www.cisco.com/c/en/us/support/docs/ip/express-forwarding-cef/116376-technote-cef-00.html): same hash everywhere leaves paths idle; per-router universal ID as seed (Going deeper: hash details)
- [lldpd `src/daemon/lldp-tlv.h`](https://github.com/lldpd/lldpd/blob/master/src/daemon/lldp-tlv.h): IEEE 802.1 subtypes 1 (PVID) and 3 (VLAN name); IEEE 802.3 subtypes 1 (MAC/PHY), 3 (link aggregation), 4 (maximum frame size); LLDP-MED OUI (Going deeper: organisation TLVs)
- [IEEE LLDP-V2-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt): `txFastInit` 4, `msgFastTx` 1 s, interval 30 s, TTL 120 s (Going deeper: organisation TLVs)
- [lldpd `src/daemon/protocols/lldp.c`](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c): the shutdown LLDPDU with TTL 0 (Going deeper: organisation TLVs)
