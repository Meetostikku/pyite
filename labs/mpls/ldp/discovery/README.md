# LDP discovery and the session state machine

## Introduction

**The problem.** In a plain Internet Protocol (IP) core, every router looks up each packet's destination in a large routing table. Without labels, routers inside a network that carries transit traffic need the Border Gateway Protocol (BGP) routes too, or some other way to deliver that traffic between the border routers ([Request for Comments (RFC) 3031 §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-4.6)).

**The answer: labels.** Multiprotocol Label Switching (MPLS) does that hard lookup once, at the
edge, and writes the answer on the packet as a short label; the core routers forward on the label
alone. The **Label Distribution Protocol (LDP)** (RFC 5036) is the protocol that hands out those
labels, hop by hop, along the paths the Interior Gateway Protocol (IGP) already chose. Before two
routers can trade a single label, they have to find each other and open a session. That first step
is this lab.

**Where it came from.** The module's first lesson, `mpls-primer`, tells how MPLS grew out of rival
proposals in the 1990s, and `mpls-reading-mpls-and-ldp` tells LDP's own story. MPLS was first
expected to be faster too, but by the time it shipped, fast IP lookup was largely a solved problem
([Davie, 2022](https://www.theregister.com/2022/03/02/mpls_history/)). What lasted is the division
of work: the edge classifies, the core only switches labels.

**Where it's used today.** The label paths LDP builds are the transport under MPLS services. A
BGP/MPLS IP Virtual Private Network (VPN) needs a label path to each Provider Edge (PE) router's
loopback ([RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5)), which is what the
`mpls-l3vpn` series builds on a core like this one. Pseudowires, which carry a customer's layer-2
traffic across the core, are set up with LDP itself ([RFC 8077](https://www.rfc-editor.org/rfc/rfc8077.html)).
And Segment Routing can hand out the same labels without LDP
([RFC 8402](https://www.rfc-editor.org/rfc/rfc8402.html)), as the `srmpls` module shows.

**Where this lab fits.** This is the first hands-on lab of the MPLS and Layer 3 VPN (L3VPN) module and the first of
eight in the `mpls-ldp` series. You bring up one LDP session, between `pe1` and `p1`, and watch it
being discovered and established. The next lab, `mpls-ldp-lib-lfib`, extends LDP across the whole
core and follows one label through the tables; the later labs of the series build on that path.

## Before you start

- `isis-fundamentals-wide-metrics-steering`: how Intermediate System to Intermediate System (IS-IS) routers form Level 2 adjacencies and choose paths by metric, and how to read an IPv4 routing table on FRR.
- General networking: what a loopback address, a multicast address and a port number are, and how a Transmission Control Protocol (TCP) connection opens.

## Scenario

Four FRRouting (FRR) routers form a linear service-provider core (`pe1 — p1 — p2 — pe2`) linking two Local Area Networks (LANs): `h1` (`192.168.1.0/24`) and `h2` (`192.168.2.0/24`). Level 2 IS-IS already runs across all four routers so `h1` can ping `h2` over plain Internet Protocol version 4 (IPv4), but no Multiprotocol Label Switching (MPLS) control plane is running yet. In this lab you bring up the first **Label Distribution Protocol (LDP)** session between `pe1` and `p1` and watch discovery and Transmission Control Protocol (TCP) role selection in action.

| Node | Role | Loopback (`lo`) | Core Interface |
|------|------|-----------------|----------------|
| `pe1` | Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |

`p2` (`10.255.0.3/32`) and `pe2` (`10.255.0.4/32`) run IS-IS and will join LDP in the next lab.

## Concepts for this lab

For the full background on MPLS forwarding and LDP before touching the routers, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### Why MPLS and LDP exist

**The fix.** MPLS (RFC 3031) does the hard lookup once, at the edge. As an analogy (ours, not from a source), think of an airport baggage tag. At check-in, an agent reads your full itinerary once and prints a short tag; handlers along the way only read that tag. Unlike a baggage tag, though, each MPLS hop swaps the label for a new one chosen by the next router.

In MPLS terms, the ingress edge router sorts each packet into a **Forwarding Equivalence Class (FEC)**: a group of packets that are all forwarded the same way, such as everything for one destination IPv4 prefix. It attaches a short 20-bit label for that FEC, and the core routers forward on the label alone. **LDP** (RFC 5036) is the protocol that hands out those labels, hop by hop, along the paths the Interior Gateway Protocol (IGP) already chose.

**What it buys and what it costs.** The core routers no longer need the outside world's routes, only labels toward the edge routers ([RFC 3031 §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-4.6)). In exchange you run one more protocol, and a labeled packet gets through only if every router on the path has a label for it.

```show
title: "Classify once at the edge, then forward on labels"
text: Simulated, and a preview of where this series is going. In this lab only the pe1–p1 session comes up; the next lab finishes the path.
simulate:
  - caption: h1 sends a plain IPv4 packet, source 192.168.1.10, destination 192.168.2.10. pe1, the ingress Label Edge Router, does one longest-prefix match and finds the FEC 192.168.2.0/24.
    send:
      - {from: h1, to: pe1, label: "IPv4", color: "#e8590c", pdu: {proto: IPv4, source address: 192.168.1.10, destination: 192.168.2.10, TTL: 64}}
  - caption: pe1 pushes the label its downstream neighbor p1 asked for. From here the core routers look only at the 20-bit label, never at the IP destination.
    send:
      - {from: pe1, to: p1, label: "[label] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "p1's label for FEC", S: 1, TTL: 63}}
  - caption: Each Label Switching Router swaps the incoming label for the one its own downstream neighbor advertised. LDP is the protocol that tells every router those labels.
    send:
      - {path: [p1, p2], label: "[label] IPv4", color: "#e8590c"}
```

### Two phases: discovery over UDP, then a session over TCP

Before two routers trade labels, they must find each other and open a reliable connection (RFC 5036 §2.4–§2.5). That happens in two phases.

The split has a reason. Discovery exists so that nobody has to configure each router with a list of its label neighbors ([RFC 5036 §2.4](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.4)). You can't open a TCP connection to someone you haven't met, so the first phase is a shout on the link. The RFC states that correct LDP operation needs reliable, in-order delivery of messages, so LDP uses TCP for everything except discovery ([RFC 5036 §1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2)).

**Phase 1: Basic Discovery.** Every 5 seconds, each LDP interface sends a **Link Hello** to User Datagram Protocol (UDP) port 646. It is multicast to `224.0.0.2` (Media Access Control (MAC) address `01:00:5e:00:00:02`), so every LDP router on the link hears it. If no Hello arrives from a neighbor for 15 seconds (the hold time), the router forgets that neighbor. Each Hello carries two things:

- The router's 6-byte **LDP Identifier**, written `<LSR ID>:<label space>`. The first 4 bytes are the router ID. The last 2 bytes name the label space; `:0` means one label space for the whole router (per-platform).
- An **IPv4 Transport Address** Type-Length-Value (TLV) field: the address the session will use. Here it is the `/32` loopback, so a single link flap does not drop the session when another IGP path exists.

**Phase 2: Session Establishment.** Once both routers hear Hellos, and each has an IGP route to the other's transport address, they open a TCP connection on port 646. Only one side opens it. The router with the **higher transport address** is **Active** and connects to port `646`. The **lower** one is **Passive** and listens on port `646` (RFC 5036 §2.5.2).

The RFC compares the two addresses as unsigned integers and does not say why. The lesson's own reading: the session needs one TCP connection, and both routers already know both addresses from the Hellos, so each can do the same comparison and reach the same answer with no extra message. This is also why a router must advertise the same transport address in all its Hellos for a label space: two routers joined by several links then keep the same roles on every one of them ([RFC 5036 §2.5.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.2)).

Over TCP, the session walks through a five-state **Finite State Machine (FSM)** (RFC 5036 §2.5.4):

```mermaid
stateDiagram-v2
  [*] --> NonExistent
  NonExistent --> Initialized: TCP up
  Initialized --> OpenSent: Active sends Init
  OpenSent --> OpenRec: rx Init, tx KeepAlive
  Initialized --> OpenRec: Passive rx Init, tx Init + KA
  OpenRec --> Operational: rx KeepAlive
```

Two message types drive it. An **Initialization** proposes the session's settings. A **KeepAlive** accepts them, and later keeps the session from timing out when a router has nothing else to send ([RFC 5036 §2.5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.3) and [§2.5.6](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.6)). Read the diagram as a short handshake:

1. The Active side speaks first with its Initialization (`OPENSENT`).
2. The Passive side answers with its own Initialization and a KeepAlive (`OPENREC`).
3. The Active side, having now heard acceptable parameters, sends a KeepAlive and joins `OPENREC`.
4. Each side declares the session `OPERATIONAL` when the other side's KeepAlive arrives.

Any error along the way (unacceptable parameters, a timeout) makes the detecting side send a **Notification** and close TCP, and the pair starts again from `NON EXISTENT` after a back-off.

That back-off is there to stop two misconfigured routers from rejecting each other in an endless loop. After a rejected Initialization, the Active side waits at least 15 seconds, and the wait grows to a maximum that must be at least 2 minutes ([RFC 5036 §2.5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.3)). FRR uses exactly those two values ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h)). So after you fix a mismatch, give the session a moment before deciding the fix didn't work.

<details class="deeper"><summary>Going deeper: what the Hello and Initialization messages carry</summary>

The **Hello** (message type `0x0100`, RFC 5036 §3.5.2) has two TLVs you'll see in the capture:

| TLV | Fields | This lab |
|---|---|---|
| Common Hello Parameters (`0x0400`) | Hold Time (2 bytes), `T` flag (Targeted), `R` flag (request targeted Hellos back), `G` flag (Generalized TTL Security Mechanism (GTSM), RFC 6720) | Hold Time 15, T=0, R=0, G=1 |
| IPv4 Transport Address (`0x0401`) | 4-byte address the session will use | `10.255.0.1` on pe1 |

A Hold Time of `0` in a Link Hello means "use the default, 15 seconds"; each side uses the *smaller* of the two hold times proposed ([RFC 5036 §3.5.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.2)). (The lesson's own reading: the router that wants faster detection gets it.)

That rule has a dark side. Hellos aren't authenticated, so a forged Hello with a tiny hold time makes the receiver expect Hellos faster than the real neighbor sends them. The adjacency times out, and the session can go with it ([RFC 5036 §5.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-5.1)).

Every LDP packet, Hello or not, starts with the same 10-byte Protocol Data Unit (PDU) header, then one or more messages,
and each message carries TLVs (RFC 5036 §3.1, §3.5). `pe1`'s Link Hello, laid out:

```figure
type: header
title: pe1's Link Hello on eth1, from PDU header to transport address
note: "PDU header from RFC 5036 §3.1, Hello message from §3.5.2. Sent to 224.0.0.2, UDP port 646."
fields:
  - {name: Version, bits: 16, value: 1}
  - {name: PDU Length, bits: 16, about: "bytes after this field"}
  - {name: LSR ID, bits: 32, value: 10.255.0.1, highlight: true, about: "first 4 bytes of the LDP Identifier: the router ID"}
  - {name: Label Space ID, short: Space, bits: 16, value: 0, about: "last 2 bytes: 0 means one platform-wide label space"}
  - {name: Unknown bit, short: U, bits: 1, value: 0}
  - {name: Message Type, short: Type, bits: 15, value: "0x0100 (Hello)"}
  - {name: Message Length, bits: 16}
  - {name: Message ID, bits: 32}
  - {name: Common Hello Parameters TLV, short: Common Hello Parameters, bytes: 8, about: "type 0x0400: hold time and flags, drawn below"}
  - {name: IPv4 Transport Address TLV, short: Transport Address, bytes: 8, value: 10.255.0.1, highlight: true, about: "type 0x0401, length 4: where p1 will connect over TCP"}
  - {name: Other optional TLVs, short: Other TLVs, bytes: var, about: "anything else the implementation adds"}
```

```figure
type: header
title: The Common Hello Parameters TLV in pe1's Link Hello
note: "Layout from RFC 5036 §3.5.2; the G flag from RFC 6720 §2.1."
fields:
  - {name: Unknown bit, short: U, bits: 1, value: 0}
  - {name: Forward bit, short: F, bits: 1, value: 0}
  - {name: TLV Type, short: Type, bits: 14, value: "0x0400"}
  - {name: Length, bits: 16, value: 4}
  - {name: Hold Time, bits: 16, value: 15, highlight: true, about: "seconds; 0 means the default, 0xffff infinite"}
  - {name: Targeted, short: T, bits: 1, value: 0, about: "0: a Link Hello"}
  - {name: Request targeted, short: R, bits: 1, value: 0}
  - {name: GTSM, short: G, bits: 1, value: 1, about: "supports the TTL security check"}
  - {name: Reserved, bits: 13, value: 0}
```

The LDP Identifier in the PDU header is the `10.255.0.1:0` that `show mpls ldp discovery` prints;
the transport address in the TLV is what the TCP session will use, and here both are the loopback.

The **Initialization** (type `0x0200`, §3.5.3) carries the Common Session Parameters TLV (`0x0500`):

- Protocol Version (`1`) and KeepAlive Time (FRR proposes 180 s).
- The `A` bit: 0 = Downstream Unsolicited, where a router advertises labels without being asked; 1 = Downstream on Demand, where it waits for a request.
- The `D` bit (loop detection, off) and the Path Vector Limit.
- Max PDU Length (255 or less means the default, 4,096 bytes).
- The **Receiver LDP Identifier**: the LDP ID the sender believes it is talking to.

If that ID doesn't match, the receiver rejects the session with a "Session Rejected/No Hello" Notification. The RFC says this ID, with the sender's ID in the PDU header, lets the receiver match the Initialization to one of its Hello adjacencies.

</details>

<details class="deeper"><summary>Going deeper: Hello adjacencies versus the session</summary>

LDP keeps two kinds of state. A **Hello adjacency** exists per interface (or per targeted peer): "I hear 10.255.0.2:0 on eth1". The **session** exists once per pair of LDP Identifiers, no matter how many links join them. If pe1 and p1 shared two links, `show mpls ldp discovery` would list two adjacencies and `show mpls ldp neighbor` one session. The session stays up as long as *at least one* Hello adjacency to that peer survives (RFC 5036 §2.5.5), which is why anchoring the transport address on the loopback lets the session ride out the loss of one link.

When the last adjacency's hold timer expires, the router tears the session down and deletes every label learned over it. The number to relearn is one binding per FEC the peer advertised, so it grows with the size of the IGP table (one per prefix by default, one per loopback with host-route filtering); on a large core that is a lot of state to rebuild at once. The lesson's own reasoning: that cost is what session protection with targeted Hellos is meant to avoid.

</details>

Labels alone aren't enough yet. LDP knows its peer by a router ID, while the routing table knows it by an interface address, and somebody has to connect the two. Right after reaching `OPERATIONAL`, each router sends an **Address** message listing its local interface IPs so peers can match IGP interface next hops (`10.0.1.1`) to LDP peer IDs (`10.255.0.2`), followed by **Label Mapping** messages binding each FEC to a local label.

```show
title: "From Hello to OPERATIONAL, message by message"
text: "A real run of this lab, captured on pe1's eth1 while Task 1's solution went in. Step through the discovery (UDP) and the session (TCP), and watch which side opens the connection."
scene:
  - type: ladder
    parties: [{pe1: "pe1 (10.255.0.1)"}, {p1: "p1 (10.255.0.2)"}]
    from: "mpls-ldp-discovery, tshark on pe1:eth1 port 646 during Task 1"
  - type: table
    from: "session states: RFC 5036 §2.5.4 (they are not on the wire)"
simplifies: "The capture also has TCP ACKs, a second Hello from p1 at once, and more Label Mappings 6 s later; those are left out. The session states are the RFC's names for what each side does, not captured values."
tables:
  "session state":
    columns: [router, role, state]
    rows:
      - [pe1, "—", NON EXISTENT]
      - [p1, "—", NON EXISTENT]
simulate:
  - caption: "Discovery. Each router sends a Hello out of eth1 to 224.0.0.2 on UDP port 646, every 5 seconds. A Hello says who is talking and how long to wait before giving up on it (15 s)."
    send:
      - {from: p1, to: pe1, label: "Hello (UDP 646)", color: "#1c7ed6", pdu: {proto: LDP Hello, source address: 10.0.1.1, destination: 224.0.0.2, LDP ID: "10.255.0.2:0", hold time: 15 s}, tag: [LDP ID]}
      - {from: pe1, to: p1, label: "Hello (UDP 646)", at: 0.4, color: "#1c7ed6", pdu: {proto: LDP Hello, source address: 10.0.1.0, destination: 224.0.0.2, LDP ID: "10.255.0.1:0", hold time: 15 s}, tag: [LDP ID]}
  - caption: "5.04 s later: 10.255.0.2 is higher than 10.255.0.1, so p1 is the Active side. It opens TCP from a random (ephemeral) port, 33667, to pe1's port 646. pe1 is Passive: it only listens."
    send:
      - {from: p1, to: pe1, label: "TCP SYN 33667 → 646", color: "#2b8a3e", pdu: {proto: TCP SYN, source address: 10.255.0.2, destination: 10.255.0.1, source port: 33667, destination port: 646}, tag: [source port, destination port]}
      - {from: pe1, to: p1, label: "SYN-ACK", at: 0.4, color: "#2b8a3e"}
    tables: {"session state": {set: [[pe1, Passive, INITIALIZED], [p1, Active, INITIALIZED]]}}
  - caption: "p1 proposes the session settings in an Initialization message: protocol version 1, KeepAlive time 180 s, and the LDP ID it thinks it reached (10.255.0.1). It now waits for pe1's answer."
    send:
      - {from: p1, to: pe1, label: "Initialization", color: "#2b8a3e", pdu: {proto: LDP Initialization, version: 1, KeepAlive time: 180, receiver LSR ID: 10.255.0.1, label space: 0}, tag: [KeepAlive time, receiver LSR ID]}
    tables: {"session state": {set: [[p1, Active, OPENSENT]]}}
  - caption: "pe1 accepts. It sends its own Initialization and a KeepAlive in the same TCP segment, then waits for p1's KeepAlive."
    send:
      - {from: pe1, to: p1, label: "Initialization + KeepAlive", color: "#2b8a3e", pdu: {proto: LDP Initialization + KeepAlive, version: 1, KeepAlive time: 180, receiver LSR ID: 10.255.0.2}}
    tables: {"session state": {set: [[pe1, Passive, OPENREC]]}}
  - caption: "p1 answers with a KeepAlive, and in the same segment its Address message: the list of its interface addresses. Both sides are OPERATIONAL."
    send:
      - {from: p1, to: pe1, label: "KeepAlive + Address", color: "#2b8a3e"}
    tables: {"session state": {set: [[pe1, Passive, OPERATIONAL], [p1, Active, OPERATIONAL]]}}
  - caption: "pe1 sends its Address message, then both send Label Mappings, one per prefix. After this run pe1 counted 16 Mappings sent and 13 received."
    send:
      - {from: pe1, to: p1, label: "Address", color: "#e8590c"}
      - {from: p1, to: pe1, label: "Label Mapping ×6", at: 0.4, color: "#e8590c"}
      - {from: pe1, to: p1, label: "Label Mapping ×6", at: 0.8, color: "#e8590c"}
```

### Reading `show mpls ldp` output

- **`show mpls ldp discovery`:** `ID` is the peer's LSR ID, `Type` is `Link` (Basic Discovery), `Source` is the local interface receiving Hellos, and `Holdtime` is the negotiated Link Hello hold timer (`15` s).
- **`show mpls ldp neighbor detail`:** one block per session.
  - `TCP connection` prints `<local>:<port> - <remote>:<port>`. The side with port `646` is **Passive**; the side with a random (ephemeral) port is **Active**.
  - `State: OPERATIONAL; Downstream-Unsolicited` confirms the FSM state and the advertisement mode: each side sends its labels without being asked.
  - `Session Holdtime` is the negotiated KeepAlive hold time. If no LDP message of any kind arrives for that long, the session is torn down. `KeepAlive interval` is a third of it.
  - `Messages sent/rcvd` counts each message type in each direction. Expect one Address message each way, and one Label Mapping per FEC (prefix) that each side advertised. With FRR's default independent control, each router advertises a label for every IPv4 prefix in its routing table. So the counts grow with the IS-IS table, not just with the routers' own subnets.

## Bring up the first session, pe1–p1

In this Part you turn LDP on at both ends of one link and watch the two phases happen: Hellos find the neighbor, then a TCP session comes up. Afterwards you read the result in `show` output and in **Capture**.

<details class="deeper"><summary>Going deeper: Hello timers and GTSM off-link protection</summary>

In `Initialization` messages, both peers negotiate the KeepAlive holdtime (the smaller proposed value wins; FRR defaults to 180 s holdtime and 60 s KeepAlive interval) and the label advertisement mode. FRR also sets the **GTSM** flag (`G=1`, RFC 6720) in Link Hellos by default. When both sides set it, they send every session packet with Time to Live (TTL) `255` and drop any that arrive with less, so a spoofed packet from a router that isn't directly attached can't reach the session.

The trick works because every router on the way lowers the TTL, and nobody can start higher than 255. The flag is negotiated: a router that doesn't know it ignores it, and the check stays off, which the RFC says keeps it backward compatible ([RFC 6720 §2.2](https://www.rfc-editor.org/rfc/rfc6720.html#section-2.2)). It has a limit, though. It is no substitute for authentication, since an attacker already on the link can send TTL 255 too ([RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1)).

The two timers protect different things. The 15 s Hello hold time decides whether a *neighbor on a link* is still there; the 180 s session hold time decides whether the *TCP session* is still alive. A link that stops carrying Hellos drops its adjacency after 15 s, and the session goes with it if that was the last adjacency, long before the 180 s KeepAlive timer would notice.

</details>

Step through the whole start-up between `pe1` and `p1` once more, this time as the routers in this lab will run it after Task 1:

```show
title: LDP Basic Discovery and Session FSM on pe1–p1
text: Step through discovery and the session coming up on pe1–p1. After Task 1, start the card to see the real UDP/646 Link Hellos.
live: {link: "pe1:eth1", filter: "udp port 646", match: "Hello", label: "LDP Hello", color: "#1c7ed6"}
simulate:
  - caption: "Discovery. pe1 and p1 each send Link Hellos out of eth1 to UDP port 646. Each Hello carries the sender's LDP ID and the transport address it will use for the session, its loopback."
    send:
      - {from: pe1, to: p1, label: "UDP/646 Hello (10.255.0.1)", color: "#1c7ed6", pdu: {proto: LDP Hello, LDP ID: "10.255.0.1:0", transport addr: 10.255.0.1, hold time: 15 s}, tag: [transport addr]}
      - {from: p1, to: pe1, label: "UDP/646 Hello (10.255.0.2)", at: 0.4, color: "#1c7ed6", pdu: {proto: LDP Hello, LDP ID: "10.255.0.2:0", transport addr: 10.255.0.2, hold time: 15 s}, tag: [transport addr]}
  - caption: Both now know each other. The router with the higher transport address plays Active. 10.255.0.2 is higher than 10.255.0.1, so p1 opens the TCP connection to pe1's port 646, and pe1 listens.
    send:
      - {from: p1, to: pe1, label: "TCP SYN (Active: .2 > .1)", color: "#2b8a3e", pdu: {proto: TCP SYN, Source IP: 10.255.0.2, Destination IP: 10.255.0.1, Destination port: 646}, tag: [Destination port]}
  - caption: p1 sends an Initialization message proposing its session parameters, such as the KeepAlive time, and moves to OPENSENT.
    send:
      - {from: p1, to: pe1, label: "Initialization (OPENSENT)", color: "#2b8a3e", pdu: {proto: LDP Initialization, LDP ID: "10.255.0.2:0", KeepAlive time: 180 s}, tag: [KeepAlive time]}
    ports: {p1:eth1: {text: OPENSENT, tone: info}}
  - caption: pe1 accepts the parameters, answers with its own Initialization and a KeepAlive, and moves to OPENREC.
    send:
      - {from: pe1, to: p1, label: "Init + KeepAlive (OPENREC)", color: "#2b8a3e", pdu: {proto: LDP Initialization + KeepAlive, LDP ID: "10.255.0.1:0", KeepAlive time: 180 s}}
    ports: {pe1:eth1: {text: OPENREC, tone: info}}
  - caption: p1's KeepAlive completes the handshake. Both sides are OPERATIONAL.
    send:
      - {from: p1, to: pe1, label: "KeepAlive (OPERATIONAL)", color: "#2b8a3e", pdu: {proto: LDP KeepAlive, LDP ID: "10.255.0.2:0"}}
    ports: {pe1:eth1: {text: OPERATIONAL, tone: ok}, p1:eth1: {text: OPERATIONAL, tone: ok}}
  - caption: Now the useful part starts. Each router lists its interface addresses in an Address message, then sends a Label Mapping for each prefix it has a label for.
    send:
      - {from: p1, to: pe1, label: "Address + Label Mapping", color: "#e8590c", pdu: {proto: LDP Address + Label Mapping, LDP ID: "10.255.0.2:0"}}
```

**Predict:** The cards above showed `p1` as the Active side. In `show mpls ldp neighbor detail` on `pe1`, which end of the `TCP connection` line will carry port `646`, the local address `10.255.0.1` or the remote `10.255.0.2`, and what will the other end's port look like?

**Task 1.** Enable LDP on `pe1` (`eth1`) and `p1` (`eth1`) with router-ids and IPv4 transport addresses set to their `/32` loopbacks:

```on:pe1
configure terminal
mpls ldp
 router-id 10.255.0.1
 address-family ipv4
  discovery transport-address 10.255.0.1
  interface eth1
  exit
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    mpls label protocol ldp
    mpls ldp router-id Loopback0 force
    interface GigabitEthernet1
     mpls ip
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/mpls/b-mpls/m_mp-ldp-overview.html
sros:
  cmd: |
    configure router ldp
      interface-parameters
        interface "to-p1"
          no shutdown
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-10-01/7750_SR_OS_MPLS_Guide/LDPcli.html
```

```on:p1
configure terminal
mpls ldp
 router-id 10.255.0.2
 address-family ipv4
  discovery transport-address 10.255.0.2
  interface eth1
  exit
 exit-address-family
exit
end
```

Verify the discovery adjacency and full session details on `pe1`:

```on:pe1
show mpls ldp discovery
show mpls ldp neighbor detail
```

```vendors
ios-xe:
  cmd: show mpls ldp neighbor detail
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: show router ldp session detail
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

You should see an `OPERATIONAL` session to `10.255.0.2:0` over a TCP socket anchored at `10.255.0.1:646`:

```text
Peer LDP Identifier: 10.255.0.2:0
  TCP connection: 10.255.0.1:646 - 10.255.0.2:33893
  Authentication: none
  Session Holdtime: 180 secs; KeepAlive interval: 60 secs
  State: OPERATIONAL; Downstream-Unsolicited
  Messages sent/rcvd:
   - Keepalive Messages: 1/1
   - Address Messages: 1/1
   - Label Mapping Messages: 16/12
```

The source port is ephemeral and the message counts depend on timing, so yours will differ; FRR's output also lists the other message types, at `0/0`.

Open **Capture** on `pe1–p1` with Berkeley Packet Filter (BPF) `udp port 646` to inspect the Link Hellos. Confirm these fields in `p1`'s Hello: destination address `224.0.0.2`, `Label Space ID: 0`, `Hold Time: 15`, the Generalized TTL Security Mechanism (GTSM) `Flag: Set`, and `IPv4 Transport Address: 10.255.0.2`.

### What happened

Because `10.255.0.2 > 10.255.0.1`, `p1` took the Active role. It used an ephemeral source port (`33893` in the sample above) and opened TCP to `pe1:646`, the Passive side. `Initialization` and `KeepAlive` then moved both sides to `OPERATIONAL`. Right after that, each router sent an `Address` message tying its link IP (`10.0.1.0` / `10.0.1.1`) to its LSR ID, so FRR can match IS-IS next hops to LDP peers.

If either router lacked an IGP route to the peer's transport address, discovery would still succeed (`show mpls ldp discovery`), but the TCP session would never leave `NON EXISTENT`.

> **Think about it:** Why does LDP exchange an `Address` message containing all interface IPs right after session establishment? What would fail in the Label Forwarding Information Base (LFIB) calculation if LDP only knew its peer's loopback `10.255.0.2` while IS-IS installed `10.0.1.1` as the route's next hop?

```quiz
question: "Why did p1, and not pe1, open the TCP connection for the LDP session?"
choices:
  - text: "Because p1 is a core LSR and core routers are always Active"
    why: "The role has nothing to do with the router's job in the network; only the transport addresses are compared."
  - text: "Because its transport address, 10.255.0.2, is higher than pe1's, 10.255.0.1"
    correct: true
    why: "RFC 5036 makes the router with the higher transport address Active; it connects to the Passive side's port 646."
  - text: "Because p1 sent the first Hello"
    why: "Hello order doesn't matter; both routers send Hellos every 5 seconds and the comparison decides."
```

```quiz
question: "Discovery shows p1 in `show mpls ldp discovery`, but the session never leaves NON EXISTENT. What is the most likely cause?"
choices:
  - text: "The Link Hellos are being dropped"
    why: "If the Hellos were dropped, p1 wouldn't appear in the discovery output at all."
  - text: "pe1 has no IGP route to p1's transport address, so TCP can't connect"
    correct: true
    why: "Discovery only needs the link; the TCP session runs between transport addresses (loopbacks), which need routes."
  - text: "The two routers use different label spaces"
    why: "Both use the per-platform label space :0; a label-space difference would not stop TCP from connecting."
```

## Summary

- MPLS does the full address lookup once, at the edge. Core routers then forward on a short label, and LDP is the protocol that hands out those labels along the paths the IGP chose.
- LDP works in two phases. Hellos over UDP find the neighbors on a link, and a TCP session then carries everything that must arrive reliably and in order.
- Each Hello carries the sender's LDP Identifier and the transport address its session will use. With a loopback as the transport address, the session can outlive one link when another path exists.
- The router with the higher transport address is Active and opens the TCP connection to port 646. The other is Passive and listens.
- An exchange of Initialization and KeepAlive messages takes the session to Operational. Address and Label Mapping messages follow at once.
- Discovery needs only the link, but the session needs a route to the peer's transport address. A neighbor can therefore show up in discovery while its session never starts.
- You turned LDP on at both ends of the link between pe1 and p1. p1 took the Active role because 10.255.0.2 is higher than 10.255.0.1, and the session became Operational.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Forwarding Equivalence Class (FEC) | A group of packets that are all forwarded the same way, such as everything for one prefix | Why MPLS and LDP exist |
| Label Distribution Protocol (LDP) | The protocol that hands out labels, hop by hop, along the paths the IGP chose | Why MPLS and LDP exist |
| Link Hello | The multicast UDP message, sent every 5 seconds, that announces an LDP router on a link | Two phases: discovery over UDP, then a session over TCP |
| LDP Identifier | Six bytes: the router ID plus the number of a label space | Two phases: discovery over UDP, then a session over TCP |
| Transport address | The address a router's LDP session uses; here its loopback | Two phases: discovery over UDP, then a session over TCP |
| Active and Passive | The side with the higher transport address opens the TCP connection; the other side listens | Two phases: discovery over UDP, then a session over TCP |
| Hello adjacency | The state kept per interface or targeted peer for a neighbor whose Hellos are heard | Two phases: discovery over UDP, then a session over TCP |
| Address message | The list of a router's interface addresses, used to match IGP next hops to LDP peers | Two phases: discovery over UDP, then a session over TCP |
| Label Mapping message | The message that binds one FEC to one label | Two phases: discovery over UDP, then a session over TCP |
| Generalized TTL Security Mechanism (GTSM) | A check that session packets arrive with TTL 255, so they can't come from off the link | Bring up the first session, pe1–p1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-discovery
```

## Security lens

- Without TCP authentication, an on-link attacker (or a spoofed targeted-Hello sender) can reset the TCP/646 LDP session with forged RST packets or establish a rogue LDP session and advertise bogus label bindings.
- The Hello itself has no protection: RFC 5036 lists securing Hellos as future work ([§6](https://www.rfc-editor.org/rfc/rfc5036.html#section-6)), and an operator raised the same gap in the working group's 2004 survey ([RFC 5037 §2.4](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.4)). Accept them only on links to routers you trust.
- Because LDP listens on TCP/646 and UDP/646, an unhardened router that accepts targeted Hellos without filtering can be forced into unwanted remote sessions.
- Notice it: `show mpls ldp neighbor detail` shows `Authentication: none` or unexpected peers, and `show mpls ldp discovery` reveals unknown discovery sources.
- Stop it:
  - Enable the TCP Message Digest 5 (MD5) signature option (RFC 2385) on LDP sessions, or its successor, the TCP Authentication Option (TCP-AO, RFC 5925), where both ends support it.
  - Keep GTSM on (RFC 6720), so session packets must arrive with Time to Live (TTL) `255` and off-link packets are dropped.
  - Never enable LDP on customer-facing interfaces.

## Further consideration

1. **Transport address stability:** If `pe1` and `p1` shared two Equal-Cost Multi-Path (ECMP) links, how would LDP behave on a single link failure with an interface transport address versus a `/32` loopback?
2. **LDP vs Segment Routing over MPLS (SR-MPLS):** Which operational failure modes disappear when IS-IS distributes labels directly (as in `srmpls-segment-routing-prefix-node-sids`) instead of running LDP alongside it?

## Reference

- [RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5): VPN traffic is tunneled from PE to PE on labels (Introduction)
- [RFC 8077](https://www.rfc-editor.org/rfc/rfc8077.html): pseudowire setup and maintenance using LDP (Introduction)
- [RFC 8402](https://www.rfc-editor.org/rfc/rfc8402.html): Segment Routing Architecture; SR applies to the MPLS data plane with no change (abstract; Introduction)
- [RFC 3031 §3.10](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.10): the Next Hop Label Forwarding Entry
- [RFC 3031 §2.1, §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1): Forwarding Equivalence Classes, and tunneling between BGP border routers
- [RFC 5036 §2.4–§2.5](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.4): LDP Basic Discovery, Active role selection (§2.5.2), the session FSM (§2.5.4), adjacency and KeepAlive maintenance (§2.5.5–§2.5.6), advertisement modes (§2.6.3)
- [RFC 5036 §3.1, §3.5, §3.7, §3.8](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.2): PDU header and LDP Identifier, message header, Hello (§3.5.2) and Initialization (§3.5.3) message formats, Common Hello Parameters and Transport Address TLVs, hold-time defaults, message and TLV type codes (Going deeper: Hello and Initialization)
- [RFC 5036 §1.2, §5.1, §6](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2): why sessions use TCP, Hello spoofing, and securing Hellos as future work
- [RFC 5037 §2.4](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.4): LDP operator survey, October 2004
- [RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1): GTSM in general, and why it doesn't replace authentication
- [B. Davie, "MPLS: A solution that found a big customer problem", The Register, March 2022](https://www.theregister.com/2022/03/02/mpls_history/): lookup speed turned out not to matter
- [RFC 6720 §2](https://www.rfc-editor.org/rfc/rfc6720.html#section-2): Generalized TTL Security Mechanism (GTSM) for LDP: the `G` flag in Common Hello Parameters (§2.1) and the TTL 255 check on the session
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html) and [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP MD5 signature and TCP-AO
- [FRR source ldpd/ldp.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h): Hello 5 s, link hold 15 s, targeted hold 45 s, KeepAlive hold 180 s sent three times per period
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `mpls ldp`, `discovery transport-address` and `show mpls ldp` commands, discovery timers, GTSM, label behavior
