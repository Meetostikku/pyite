# MPLS forwarding and the Label Distribution Protocol

In an Internet Protocol (IP) network, every router along a path opens the IP header and performs a longest-prefix match against its entire routing table. In a service provider backbone carrying the full Internet table plus every customer's routes, repeating that full lookup at every core hop is expensive and forces every core router to run the Border Gateway Protocol (BGP). **Multiprotocol Label Switching (MPLS)** (Request for Comments (RFC) 3031) lets the network's edge do the IP lookup once, stamp a short number onto the packet, and let every core router forward on that number alone.

This lesson explains the MPLS data plane and the **Label Distribution Protocol (LDP)** (RFC 5036) in depth: the exact wire format of a label, how routers build and populate their label tables, how LDP discovers peers and brings up sessions, why the second-to-last router usually strips the label early, and what happens when LDP and the Interior Gateway Protocol (IGP) fall out of step.

## The MPLS shim header on the wire

MPLS sits between Layer 2 (such as Ethernet) and Layer 3 (such as Internet Protocol version 4 (IPv4) or Internet Protocol version 6 (IPv6)), which is why engineers sometimes call it "Layer 2.5." When an edge router encapsulates an IPv4 packet in Ethernet plus MPLS, it changes the Ethernet header's EtherType field from `0x0800` (IPv4) to **`0x8847`** (MPLS unicast) and inserts one or more 32-bit (4-byte) **label stack entries** — often called the **shim header** (RFC 3032 §2.1) — immediately before the IP header.

```figure
type: header
title: "MPLS label stack entry, one label pushed on the ping"
note: "Layout from RFC 3032 §2.1 and RFC 5462."
fields:
  - {name: "Label", bits: 20, value: 21, highlight: true, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, value: 0, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, value: 1, highlight: true, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, value: 63, about: "counted down at each hop so loops die out"}
```

Every 4-byte entry has four fields:

| Field | Bits | Values and purpose |
|---|---|---|
| **Label** | 20 | Unsigned integer from `0` to `1,048,575` (`2^20 - 1`). Values `0`–`15` are reserved for special meanings; routers dynamically allocate labels starting at `16`. |
| **Traffic Class (TC)** | 3 | Carries Quality of Service (QoS) priority and Explicit Congestion Notification (ECN) markings across the MPLS core. Originally named **Experimental (EXP)** in RFC 3032 and renamed **TC** by RFC 5462. |
| **Bottom of Stack (`S`)** | 1 | Set to `1` on the innermost (last) label before the IP payload, and `0` on every outer label stacked above it. |
| **Time to Live (TTL)** | 8 | Loop-prevention counter decremented by `1` at every MPLS hop, just like the IP TTL. |

Consider a worked example. An 84-byte IPv4 Internet Control Message Protocol (ICMP) echo packet (20-byte IP header + 64-byte ICMP payload) sits inside a 14-byte Ethernet frame, totaling **98 bytes** on the wire. When an ingress router pushes one MPLS label (say Label `21`, `TC = 0`, `S = 1`, `TTL = 63`), the frame grows by 4 bytes to **102 bytes**, with EtherType `0x8847`. In hexadecimal, those 4 bytes are `0x0001513f`:

- top 20 bits: `0x00015` = decimal `21` (the label);
- next 3 bits: `000` = `0` (TC);
- next 1 bit: `1` (`S = 1`, bottom of stack);
- last 8 bits: `0x3f` = decimal `63` (TTL).

Because each label adds 4 bytes, a stack of two labels (as in Layer 3 Virtual Private Networks (L3VPNs)) adds **8 bytes**, turning a 98-byte ping into 106 bytes — and turning a full 1,500-byte IP packet into 1,508 bytes. Core links must allow headroom above 1,500 bytes, or full-sized customer packets will be dropped.

### Reserved labels (0–15)

RFC 3032 §2.1 reserves labels `0` through `15` for protocol signalling. Three appear constantly in operational cores:

- **Label 0 — IPv4 Explicit Null:** The penultimate router swaps the top label to `0` and **transmits it on the wire**. The egress router receives Label `0`, reads its TC bits for QoS, pops it, and forwards the IPv4 packet underneath.
- **Label 2 — IPv6 Explicit Null:** Identical to Label `0`, but signals an IPv6 payload underneath.
- **Label 3 — Implicit Null:** Never transmitted on the wire. An egress router advertises Label `3` in the control plane to tell its upstream neighbour: "pop the top label yourself and send me the remaining packet."

## Roles, actions, and the three forwarding tables

An MPLS domain has two router roles:

- **Label Edge Router (LER)** (called a **Provider Edge (PE)** router in service-provider networks): sits at the boundary of the MPLS core. An **ingress LER** classifies incoming IP packets into a **Forwarding Equivalence Class (FEC)** — a set of packets that follow the same path, typically one IP prefix such as `10.255.0.4/32` — and **pushes** a label. An **egress LER** **pops** the final label and delivers the IP packet.
- **Label Switching Router (LSR)** (called a **P** router in the core): receives a labelled frame, looks up only the top label, **swaps** it for the label the next router expects (or **pops** it on the second-to-last hop), and transmits it out the next interface.

Every label is **locally significant** to the router that allocated it. Router `p1` picks its own inbound label for `192.168.2.0/24` (for example, `21`) and tells its neighbours to send `21`. Router `p2` independently picks its own inbound label for the same prefix (say `30`). When `p1` forwards a packet to `p2`, it swaps `21 → 30`. Even if two routers happen to pick the same number by coincidence, they still execute a swap.

To connect IP routing to label switching, RFC 3031 §3.10–§3.15 defines three cooperating structures inside every router:

| Table / structure | What it holds | Role in forwarding |
|---|---|---|
| **Routing Information Base (RIB) / Forwarding Information Base (FIB)** | Best IP routes from the IGP (for example, Intermediate System to Intermediate System (IS-IS)). On an ingress LER, the **FEC-to-NHLFE (FTN)** map attaches an outgoing label push to each IP route. | Used by ingress LERs to decide which label to push onto unlabeled IP packets, and by all routers to know which neighbour is the active IGP next hop. |
| **Label Information Base (LIB)** | Every local label this router allocated, plus every remote label binding learned from *every* LDP neighbour for each FEC. | Control-plane warehouse. Holds both the active next hop's binding and backup bindings from non-next-hop neighbours. |
| **Label Forwarding Information Base (LFIB)** | Active data-plane label entries, mapping an **Incoming Label Map (ILM)** (inbound label) to a **Next Hop Label Forwarding Entry (NHLFE)** (action: swap or pop, outgoing interface, next-hop IP). | Used by transit LSRs and egress LERs to forward arriving MPLS frames at line rate without reading the IP header. |

The **Label Switched Path (LSP)** is the unidirectional chain of push, swap, and pop entries from ingress LER to egress LER. Notice the opposite directions of control and data: **labels propagate upstream** (from egress toward ingress), while **packets flow downstream** (from ingress toward egress).

Step through both directions on the `mpls-ldp` series topology. The label values are the ones the
`mpls-ldp-lib-lfib` lab measured for `192.168.2.0/24`: `pe1` pushed `21`, `p1` swapped `21 → 21`,
and `p2` popped because `pe2` had advertised implicit null.

```show
title: Labels flow upstream, packets flow downstream
text: Step through the bindings for 192.168.2.0/24 travelling from pe2 back to pe1, then h1's packet using them.
simplifies: One FEC only, and each Label Mapping drawn as one frame. Real routers advertise a binding for every FEC to every LDP peer, and the numbers above 15 depend on allocation order.
stage:
  nodes:
    h1: {at: [30, 140], kind: host, label: 192.168.1.10}
    pe1: {at: [210, 140], label: "LER · .1"}
    p1: {at: [400, 140], label: "LSR · .2"}
    p2: {at: [590, 140], label: "LSR · .3"}
    pe2: {at: [780, 140], label: "LER · .4"}
    h2: {at: [960, 140], kind: host, label: 192.168.2.10}
  links: [h1-pe1, pe1-p1, p1-p2, p2-pe2, pe2-h2]
tables:
  "192.168.2.0/24: bindings":
    columns: [router, local label, action out]
    rows: []
simulate:
  - caption: pe2 owns 192.168.2.0/24, so it advertises implicit null (label 3) to p2. "Don't put a label on it; I'll do the IP lookup."
    send:
      - {from: pe2, to: p2, label: "Mapping: imp-null", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, Label: "3 (implicit null)"}}
    tables: {"192.168.2.0/24: bindings": {set: [[pe2, "imp-null", "IP lookup"]]}}
  - caption: p2 picks its own local label, 21, and advertises it to p1. Its LFIB entry is "in 21, pop, out to pe2", because pe2 asked for no label.
    send:
      - {from: p2, to: p1, label: "Mapping: 21", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, Label: "21"}}
    tables: {"192.168.2.0/24: bindings": {set: [[p2, "21", "pop → pe2"]]}}
  - caption: p1 picks its own local label, also 21 by coincidence, and advertises it to pe1. Its LFIB entry is "in 21, swap to 21, out to p2".
    send:
      - {from: p1, to: pe1, label: "Mapping: 21", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, Label: "21"}}
    tables: {"192.168.2.0/24: bindings": {set: [[p1, "21", "swap 21 → p2"]]}}
  - caption: pe1 installs its FTN entry, "IP route 192.168.2.0/24, push 21, out to p1". The LSP is complete, built from the egress back to the ingress.
    tables: {"192.168.2.0/24: bindings": {set: [[pe1, "-", "push 21 → p1"]]}}
  - caption: Now data, the other way. h1 pings h2. pe1 does the only IP lookup, pushes 21 and sends it to p1.
    send:
      - {path: [h1, pe1, p1], label: "push 21", color: "#e8590c", pdu: {proto: MPLS + IPv4, Label: "21", S: "1", TTL: "63", Inner dst: 192.168.2.10}}
  - caption: p1 looks only at the label, swaps 21 for 21 (p2's label) and forwards. p2 pops, since pe2 asked for implicit null, and sends plain IPv4.
    send:
      - {path: [p1, p2], label: "swap → 21", color: "#e8590c"}
      - {path: [p2, pe2, h2], label: "IPv4", color: "#e8590c", at: 0.9}
```

## How LDP discovers neighbours and builds a session

LDP does not run Shortest Path First (SPF) or build a topology map. It rides on top of the IGP: the IGP picks the best next hop for every prefix, and LDP distributes the labels that match those paths. Bringing up an LDP peering takes two distinct phases (RFC 5036 §2.4–§2.5).

### Phase 1: Basic Discovery over UDP port 646

Every LDP-enabled interface periodically multicasts a **Link Hello** inside a User Datagram Protocol (UDP) datagram to destination port **`646`** and the all-routers link-local multicast address **`224.0.0.2`** (Ethernet Media Access Control (MAC) `01:00:5e:00:00:02`). RFC 5036 §3.5.2 sets the default Link Hello hold time to **15 seconds**; the RFC recommends sending Hellos at most every third of the hold time, and FRR sends one every **5 seconds** (`ldpd/ldp.h`), so a single lost Hello never drops a neighbour (§3.5.2.1).

Each Hello carries two critical identifiers inside Type-Length-Value (TLV) fields:

- **LDP Identifier (6 bytes):** a 4-byte **LSR ID** (usually the router's `/32` loopback address) plus a 2-byte **Label Space ID**. A Label Space ID of `:0` (for example, `10.255.0.1:0`) means **per-platform label space**: the same label has the same meaning on every interface of that router.
- **IPv4 Transport Address TLV:** the IP address the router wants to use for the Transmission Control Protocol (TCP) session that comes next. Best practice is always the router's `/32` loopback address. If two routers share two parallel links and one link flaps, a loopback-anchored TCP session stays up over the second link; an interface-IP session would tear down and drop every binding.

Modern implementations also support the **Generalized TTL Security Mechanism (GTSM)** (RFC 6720). A router signals support with the `G` flag in its Link Hellos. When both neighbours set it, every packet of their session is sent with IP TTL `255`, and each side drops any session packet arriving with a lower TTL. A packet from a router even one hop farther away arrives with at most `254`, so an attacker elsewhere in the network cannot inject packets into the LDP session.

### Phase 2: Active/Passive TCP session and the 5-state machine

Once two routers hear each other's Hellos and confirm they have an IGP route to the peer's transport address, they must open a **single** TCP connection on port **`646`**. To prevent both sides from colliding with simultaneous connections, RFC 5036 §2.5.2 compares the two transport addresses as unsigned 32-bit integers:

- the router with the **higher** transport address takes the **Active** role and initiates TCP (`SYN` to peer's port `646`);
- the router with the **lower** transport address takes the **Passive** role and listens on port `646`.

For example, between `10.255.0.1` and `10.255.0.2`, `10.255.0.2` is higher, so it initiates TCP from an ephemeral source port to `10.255.0.1:646`. Once TCP is established, the session walks through the five-state **Finite State Machine (FSM)** (RFC 5036 §2.5.4):

```mermaid
stateDiagram-v2
  [*] --> NonExistent
  NonExistent --> Initialized: TCP established
  Initialized --> OpenSent: Active sends Initialization
  OpenSent --> OpenRec: rx acceptable Init, send KeepAlive
  Initialized --> OpenRec: Passive rx Init, sends Init + KeepAlive
  OpenRec --> Operational: rx KeepAlive
  OpenSent --> NonExistent: error or timeout
  OpenRec --> NonExistent: error or timeout
  Operational --> NonExistent: KeepAlive timeout or Notification
```

1. **NonExistent:** No TCP connection exists yet.
2. **Initialized:** TCP is up. The Active peer immediately sends an **Initialization** message proposing session parameters — including the **KeepAlive hold time** (default **180 seconds**, with KeepAlives sent every **60 seconds**; the smaller proposed value wins) and the label advertisement mode — and moves to **OpenSent**.
3. **OpenRec (Passive side):** The Passive peer receives the Active peer's Initialization, checks the parameters, sends its own **Initialization** followed by a **KeepAlive**, and waits in **OpenRec**.
4. **OpenSent → OpenRec (Active side):** The Active peer receives the Passive peer's acceptable Initialization, sends its own **KeepAlive**, and moves to **OpenRec**.
5. **OpenRec → Operational (both sides):** Each peer, waiting in OpenRec, enters **Operational** when the other side's KeepAlive arrives. An unacceptable Initialization (for example, a different label advertisement mode the peer won't accept) instead triggers a **Notification** with an error code and the session falls back to NonExistent.

### Address and Label Mapping messages

The moment a session reaches `Operational`, two message exchanges populate the forwarding tables (RFC 5036 §3.5.5, §3.5.7):

```mermaid
sequenceDiagram
  participant PE1 as pe1 (10.255.0.1 · Passive)
  participant P1 as p1 (10.255.0.2 · Active)
  PE1->>P1: UDP/646 Link Hello (224.0.0.2)
  P1->>PE1: UDP/646 Link Hello (224.0.0.2)
  P1->>PE1: TCP SYN → port 646 (Active: .2 > .1)
  P1->>PE1: Initialization
  PE1->>P1: Initialization + KeepAlive
  P1->>PE1: KeepAlive (both OPERATIONAL)
  P1->>PE1: Address (10.0.1.1, 10.0.2.0, 10.255.0.2)
  PE1->>P1: Address (10.0.1.0, 192.168.1.1, 10.255.0.1)
  P1->>PE1: Label Mapping (FEC → local label)
  PE1->>P1: Label Mapping (FEC → local label)
```

<details class="deeper"><summary>Going deeper: the LDP message format</summary>

Every LDP packet, UDP Hello or TCP session data, starts with a 10-byte **LDP Protocol Data Unit (PDU) header** (RFC 5036 §3.1): Version (2 bytes, always `1`), PDU Length (2 bytes), and the 6-byte LDP Identifier (`10.255.0.2:0`). One or more **messages** follow. Each message has a 1-bit Unknown flag, a 15-bit Message Type, a 2-byte Length, a 4-byte Message ID and then a list of Type-Length-Value (TLV) parameters.

| Message | Type | Key TLVs | Sent when |
|---|---|---|---|
| Notification | `0x0001` | Status (error code, fatal or not) | an error, or a graceful shutdown |
| Hello | `0x0100` | Common Hello Parameters (hold time, Targeted and Request flags), IPv4 Transport Address | discovery, every 5 s |
| Initialization | `0x0200` | Common Session Parameters (KeepAlive time, advertisement mode, max PDU length, receiver's LDP ID) | once, at session start |
| KeepAlive | `0x0201` | none | every 60 s if nothing else was sent |
| Address / Address Withdraw | `0x0300` / `0x0301` | Address List | session up, interface added or removed |
| Label Mapping | `0x0400` | FEC (prefix), Generic Label (20-bit value) | a binding is created |
| Label Request | `0x0401` | FEC | Downstream on Demand only |
| Label Withdraw | `0x0402` | FEC, optional label | the binding is no longer valid |
| Label Release | `0x0403` | FEC, optional label | the receiver no longer needs the binding |

So the line "for `10.255.0.4/32`, use label 22" is a Label Mapping message with a FEC TLV (`0x0100`) holding a Prefix element for `10.255.0.4/32` and a Generic Label TLV (`0x0200`) holding `22`. Implicit null is the same message with label `3`.

</details>

<details class="deeper"><summary>Going deeper: Targeted LDP, between routers that aren't neighbours</summary>

Link Hellos only reach routers on the same wire. Some designs need an LDP session between routers several hops apart: pseudowires between two PEs (RFC 4447), and Remote Loop-Free Alternate (LFA) fast reroute, where a router needs the label a far-away node uses for a destination (`mpls-isis-rlfa-remote-lfa`). **Extended discovery** (RFC 5036 §2.4.2) sends **Targeted Hellos** by unicast to UDP port 646 on the remote router's address, with the Targeted flag set and a default hold time of **45 seconds**. The TCP session that follows is identical to a link session.

Targeted sessions are also used for **session protection**, a vendor feature (Cisco Internetwork Operating System (IOS): `mpls ldp session protection`): a targeted Hello adjacency runs alongside the link adjacency between two directly connected neighbours, so that if their link fails, the session (and every binding learned over it) survives over another path and doesn't have to be rebuilt when the link returns.

</details>

Why is the **Address** message essential? LDP identifies peers by their loopback LSR ID (`10.255.0.2`), whereas the IGP installs interface IP next hops in the RIB (such as `10.0.1.1`). Without the Address message telling `pe1` that `10.0.1.1` belongs to LDP peer `10.255.0.2`, `pe1` could never match the IGP next hop to `p1`'s label bindings, and the LFIB would stay empty.

## LDP distribution, retention, and control modes

RFC 5036 §2.6 defines three independent design choices that govern how an LSR advertises, stores, and chains label bindings:

| Dimension | Option A | Option B | Typical default |
|---|---|---|---|
| **Label Advertisement** | **Downstream Unsolicited (DU):** advertise a local label to every peer proactively without being asked. | **Downstream on Demand (DoD):** allocate and send a label only when an upstream peer sends a Label Request. | **DU** (FRR, Cisco, Juniper, Nokia) |
| **Label Retention** | **Liberal:** keep every remote binding in the LIB, even from peers that are not the current IGP next hop. | **Conservative:** keep only the binding from the current IGP next hop; discard all others. | **Liberal** (fast failover when IGP reconverges) |
| **Label Distribution Control** | **Independent:** advertise a local label for any IGP prefix immediately, without waiting for a downstream label. | **Ordered:** advertise a local label only if this router is the egress for the FEC, *or* already holds a downstream next-hop binding. | **Independent** (FRR, Cisco Internetwork Operating System (IOS)); **Ordered** (Junos, optional in FRR) |

This is `p1`'s real LIB entry for the `p2–pe2` link prefix in `mpls-ldp-lib-lfib`: two bindings
kept, one used.

```mermaid
flowchart LR
  subgraph LIB["p1's LIB for 10.0.3.0/31 (liberal retention)"]
    b1["from p2 (10.255.0.3): imp-null · In Use yes"]
    b2["from pe1 (10.255.0.1): 17 · In Use no"]
  end
  RIB["IS-IS: 10.0.3.0/31 via 10.0.2.1 (p2)"] --> b1
  b1 --> LFIB["p1's LFIB: in 18 → pop, via 10.0.2.1"]
  b2 -. "kept, ready if the IGP next hop changes to pe1" .-> LFIB
```

Liberal retention uses slightly more memory in the LIB, but the payoff is immediate convergence: if the primary link fails and IS-IS switches to a backup neighbour, the backup neighbour's label is already sitting in the LIB (`In Use = no`) and can be promoted into the LFIB without waiting for a new LDP exchange.

<details class="deeper"><summary>Going deeper: the lifecycle of one binding (Mapping, Withdraw, Release)</summary>

A binding lives as long as the route behind it. When `pe2`'s loopback `10.255.0.4/32` disappears from `p2`'s routing table, `p2` sends a **Label Withdraw** for that FEC to every peer it had sent the Mapping to. Each peer removes the binding from its LIB and LFIB and answers with a **Label Release**, telling `p2` that the label number is free to reuse. Only then does `p2` put the label back in its pool. This handshake prevents a nasty race: if `p2` reused label 30 for a new FEC while `p1` still had "swap to 30" installed, `p1` would send traffic for the old destination down the new LSP.

Under liberal retention the router also keeps a peer's bindings when the peer is *not* the next hop, so a Withdraw from a non-next-hop peer changes the LIB but not the LFIB. Only bindings marked "in use" change forwarding.

</details>

Ordered versus Independent control is a classic operational trade-off. Under **Independent Control**, if LDP breaks on the last hop `p2–pe2` while IS-IS stays up, `p2` and `p1` still hand labels to `pe1`. `pe1` happily pushes labels into a broken LSP, silently blackholing VPN traffic. Under **Ordered Control**, `p2` refuses to advertise a label to `p1` until `pe2` gives `p2` a binding, and if `p2–pe2` loses LDP, `p2` sends a **Label Withdraw** upstream to `p1`, which withdraws from `pe1` — building and tearing down LSPs strictly egress-to-ingress. That is the behaviour RFC 5036 §2.6.1.2 describes; implementations can fall short of it, and in `mpls-ldp-ordered-control` you will see FRR 10.4's `p1` keep its label advertised to `pe1` after `p2` withdraws.

## Penultimate Hop Popping versus Explicit Null

When an egress LER (`pe2`) owns a directly connected prefix, it has to perform an IP lookup to find the local host or customer interface. If the penultimate router (`p2`) sent a normal MPLS label to `pe2`, `pe2` would have to perform **two** lookups per packet: an LFIB lookup to pop the label, followed by a FIB lookup on the IP destination.

**Penultimate Hop Popping (PHP)** (RFC 3031 §3.16) eliminates that extra lookup. `pe2` advertises **Implicit Null (Label 3)** for its directly connected prefixes. When `p2` receives a packet for `pe2`, `p2` pops the top label itself and forwards the underlying packet (plain IPv4, or an inner VPN label in L3VPN) to `pe2`, which then does only one lookup.

PHP has one drawback: popping the outer MPLS header one hop early also destroys its **3-bit TC (QoS) field** before the egress PE sees it. In provider cores running the DiffServ **Pipe** model (RFC 3270) — where core QoS markings live in MPLS TC bits rather than overwriting the customer's inner IP Differentiated Services Code Point (DSCP), and the egress PE queues on those TC bits towards the customer — losing TC one hop early breaks the design. (The **Short-Pipe** model avoids the problem by having the egress PE queue on the customer's DSCP instead, which is why it pairs naturally with PHP.)

```show
title: Penultimate hop popping, then explicit null
text: Step through the last two hops of a packet marked TC 5, first with implicit null, then with explicit null.
simplifies: One label and the last two routers only. TC 5 is an example marking; the queueing at pe2 is described, not shown.
stage:
  nodes:
    p1: {at: [60, 120], label: "LSR · .2"}
    p2: {at: [380, 120], label: "penultimate · .3"}
    pe2: {at: [700, 120], label: "egress · .4"}
    h2: {at: [940, 120], kind: host, label: 192.168.2.10}
  links: [p1-p2, p2-pe2, pe2-h2]
simulate:
  - caption: A packet arrives at p2 with label 21 and Traffic Class 5, the core's marking for a priority class.
    send:
      - {path: [p1, p2], label: "21 · TC 5", color: "#e8590c", pdu: {proto: MPLS, Label: "21", TC: "5", S: "1"}}
  - caption: With implicit null, p2 pops the label and sends plain IPv4. pe2 does one IP lookup, but the TC 5 marking was thrown away one hop early.
    send:
      - {path: [p2, pe2], label: "IPv4 (no TC)", color: "#e8590c", pdu: {proto: IPv4, Dst address: 192.168.2.10, MPLS TC: "gone"}}
    ports: {pe2:p2: {text: "no TC to read", tone: warn}}
  - caption: With explicit null, pe2 advertised label 0. p2 swaps 21 for 0 and keeps the TC bits.
    send:
      - {path: [p2, pe2], label: "0 · TC 5", color: "#e8590c", pdu: {proto: MPLS, Label: "0 (IPv4 explicit null)", TC: "5", S: "1"}}
    ports: {pe2:p2: {text: "reads TC 5", tone: ok}}
  - caption: pe2 reads TC 5 for its queueing towards the customer, pops label 0 and forwards the IPv4 packet. The cost is a second lookup and 4 bytes on the last link.
    send:
      - {path: [pe2, h2], label: "IPv4", color: "#e8590c"}
```

**Explicit Null (Label 0 for IPv4, Label 2 for IPv6)** solves this: `pe2` advertises Label `0`, `p2` swaps the top label to `0` while copying the TC bits, and `pe2` reads TC, pops Label `0`, and forwards. Originally RFC 3032 allowed Explicit Null only at the bottom of the stack (`S=1`), which blocked its use over L3VPNs; **RFC 4182** removed that restriction so Label `0` can sit on top of an inner VPN label (`S=0`).

## Seen in a running lab

In `mpls-ldp-lib-lfib`, `p1` has found its two LDP neighbours with Hellos and opened a session to
each:

```text
p1# show mpls ldp discovery
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.1      Link     eth1                   15
ipv4 10.255.0.3      Link     eth2                   15

p1# show mpls ldp neighbor
AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.1      OPERATIONAL 10.255.0.1      00:00:23
ipv4 10.255.0.3      OPERATIONAL 10.255.0.3      00:00:22
```

Both are link Hellos (`Type Link`) with the 15-second hold time, and both sessions are
`OPERATIONAL`, with the LDP router ID as transport address. The LIB and the LFIB for `h2`'s subnet
then show liberal retention at work:

```text
p1# show mpls ldp binding 192.168.2.0/24
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.1      21          21                no
ipv4 192.168.2.0/24       10.255.0.3      21          19               yes

p1# show mpls table
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
...
 21             LDP   10.0.2.1  19

p1$ ip -f mpls route
...
21 as to 19 via inet 10.0.2.1 dev eth2 proto 193
```

The binding table is the LIB: `p1`'s own label `21` for the prefix, and one remote label from
each neighbour, `pe1`'s `21` and `p2`'s `19`. Only `p2` is the IS-IS next hop, so only its
binding is `In Use`; `pe1`'s is kept in case the IGP ever moves the next hop there. The LFIB
(`show mpls table`, and the kernel's MPLS table under it) holds just the used one: in `21`, out `19`.
In this run `p1` swaps `21 → 19`, not `21 → 21` as in the step-through above: label numbers depend
on the order each router allocated them.

## What goes wrong: LDP–IGP desynchronization

Because LDP follows the IGP, the most notorious MPLS core outage happens when **the IGP converges faster than LDP** — for example, when a failed link comes back up, IS-IS brings its adjacency `Up` in milliseconds and starts routing transit traffic over the link, while LDP is still finishing its 5-second Hello discovery and TCP handshake. During that gap, transit routers receive MPLS or L3VPN packets for a next hop with no outgoing label and silently drop them.

The same blackhole happens if an engineer forgets to enable LDP on one side of a core link: IS-IS stays `Up` with a low metric, attracts all traffic onto that link, and drops every VPN packet.

**LDP–IGP Synchronization (RFC 5443)** closes this window by letting LDP hold the IGP back. Until an interface's LDP session reaches `Operational` and finishes exchanging bindings, IS-IS advertises that link with the **maximum wide metric `16,777,214` (`0xFFFFFE`)** (RFC 5305 §3 — one less than `0xFFFFFF`, which means unreachable). Transit traffic therefore rides any healthy backup path instead of blackholing, and only shifts onto the link once LDP is synchronized. If you ever see a core link suddenly carrying metric `16,777,214` in your IGP while the link and IS-IS adjacency are `Up`, LDP–IGP Synchronization is doing its job: look for why LDP failed to reach `Operational` on that link rather than disabling synchronization.

```show
title: A link comes back, and LDP-IGP sync holds traffic off it
text: Step through p1's direct link to pe2 recovering, with synchronization on.
simplifies: A small example ring, not a lab topology; metrics are example values and each step stands for seconds of protocol exchanges.
stage:
  nodes:
    pe1: {at: [60, 140], label: ingress}
    p1: {at: [300, 140]}
    p2: {at: [560, 260]}
    pe2: {at: [820, 140], label: egress}
  links:
    - pe1-p1
    - {p1-pe2: metric 10}
    - {p1-p2: metric 10}
    - {p2-pe2: metric 10}
start:
  links: {p1:pe2: down}
simulate:
  - caption: The p1-pe2 link is down, so VPN traffic takes the longer path through p2, labelled all the way.
    send:
      - {path: [pe1, p1, p2, pe2], label: "labelled", color: "#e8590c"}
  - caption: The link comes back. IS-IS forms its adjacency within moments, but LDP still needs Hellos, a TCP session and label exchange. Sync makes IS-IS advertise the link at metric 16,777,214.
    links: {p1:pe2: up}
    ports: {p1:pe2: {text: "metric 16777214", tone: warn}}
    send:
      - {from: p1, to: pe2, label: IS-IS Hello, color: "#1c7ed6"}
  - caption: Traffic stays on the path through p2. Without sync, the cheaper link would attract it now and p1 would have no label for pe2, dropping VPN packets.
    send:
      - {path: [pe1, p1, p2, pe2], label: "labelled", color: "#e8590c"}
  - caption: LDP reaches Operational and the bindings arrive. IS-IS restores metric 10, and traffic moves onto the direct link, labelled.
    send:
      - {from: pe2, to: p1, label: "Label Mapping", color: "#1c7ed6"}
      - {path: [pe1, p1, pe2], label: "labelled", color: "#e8590c", at: 1}
    ports: {p1:pe2: {text: "metric 10", tone: ok}}
```

## Reference

- [RFC 3031 §3](https://www.rfc-editor.org/rfc/rfc3031#section-3): MPLS architecture, FEC, ILM, NHLFE, FTN, PHP (§3.16)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): label stack entry and reserved labels
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462): EXP renamed Traffic Class
- [RFC 5036 §2.4–2.6, §3](https://www.rfc-editor.org/rfc/rfc5036#section-2.5.4): LDP discovery, session FSM, modes, message formats, hold times (§3.5.2)
- [RFC 6720](https://www.rfc-editor.org/rfc/rfc6720): GTSM for LDP
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182): explicit null anywhere in the stack
- [RFC 3270](https://www.rfc-editor.org/rfc/rfc3270): Differentiated Services over MPLS, Pipe and Short-Pipe
- [RFC 5443](https://www.rfc-editor.org/rfc/rfc5443): LDP–IGP synchronization
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305#section-3): IS-IS wide metrics and the maximum link metric
- [RFC 5036 §2.4.2, §3.5.2](https://www.rfc-editor.org/rfc/rfc5036#section-3.5.2): extended discovery; Hello hold times (15 s link, 45 s targeted) and the one-third interval
- [RFC 4447 §5](https://www.rfc-editor.org/rfc/rfc4447#section-5): pseudowire PEs use LDP extended discovery
- [RFC 6720 §2](https://www.rfc-editor.org/rfc/rfc6720#section-2): GTSM for LDP
- [RFC 3270 §2.6](https://www.rfc-editor.org/rfc/rfc3270#section-2.6): Pipe "operates only without PHP"; Short Pipe works with PHP
- [Cisco IOS: MPLS LDP Session Protection](https://www.cisco.com/en/US/docs/ios-xml/ios/mp_ldp/configuration/15-1mt/mp-ldp-sessn-prot.html): targeted adjacency alongside the link adjacency
- [FRR source ldpd/ldp.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h): 5 s Hello interval

## Check your understanding

1. Two routers enable LDP on a shared link. Router A has transport address `10.255.0.1` and Router B has `10.255.0.4`. Which router initiates the TCP connection to port `646`, and why doesn't LDP let both initiate?

   <details class="deeper"><summary>Answer</summary>

   Router B (`10.255.0.4`) takes the Active role and initiates TCP to `10.255.0.1:646` because its transport address is numerically higher. Picking one deterministic Active peer avoids duplicate simultaneous TCP sessions between the same pair of routers.

   </details>

2. Why must an LDP peer send an `Address` message listing all of its local interface IP addresses right after the session enters `Operational`?

   <details class="deeper"><summary>Answer</summary>

   LDP identifies peers by their loopback LSR ID (such as `10.255.0.2`), while the IGP installs interface IPs (such as `10.0.1.1`) as route next hops. The Address message maps each interface IP to its owning LDP peer so the router can match IGP next hops to remote label bindings when building the LFIB.

   </details>

3. What is the difference on the wire between Implicit Null (Label `3`) and IPv4 Explicit Null (Label `0`), and when would an operator choose Explicit Null?

   <details class="deeper"><summary>Answer</summary>

   Implicit Null (Label `3`) never appears on the wire: the penultimate router pops the label and sends plain IP (or the inner VPN label). Explicit Null (Label `0`) is transmitted on the wire as a 4-byte MPLS header so the 3-bit Traffic Class (QoS) field reaches the egress PE intact, which the DiffServ Pipe model needs (it "operates only without PHP", RFC 3270 §2.6); the Short-Pipe model queues on the inner DSCP and works with PHP.

   </details>

4. A core link has an `Up` IS-IS adjacency, yet traffic is taking a longer backup path and the link's IS-IS metric shows `16,777,214`. What mechanism caused this, and what should you investigate first?

   <details class="deeper"><summary>Answer</summary>

   LDP–IGP Synchronization (RFC 5443) inflated the link's IS-IS wide metric to `0xFFFFFE` (`16,777,214`) because LDP is not synchronized on that link. You should investigate why the LDP session is down or missing on one or both ends of the link, rather than disabling synchronization.

   </details>

## Where you'll see this

- `mpls-ldp-discovery` (and the `mpls-ldp` series): LDP discovery and Active/Passive FSM, LIB vs LFIB, push/swap/pop, PHP vs Explicit Null, Ordered Control, label filtering, TTL propagation, MTU, and LDP–IGP sync.
- `mpls-l3vpn-bgp-free-core` (and the `mpls-l3vpn` series): loopback-only LDP transport LSPs (`host-routes`) carrying two-label L3VPN stacks across a BGP-free core.
- `mpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `srmpls-segment-routing-srgb-adj-sids`: replacing LDP with Segment Routing labels advertised directly inside IS-IS.
