# MPLS forwarding and the Label Distribution Protocol

In an Internet Protocol (IP) network, every router on a path opens the IP header and looks the destination up in its whole routing table, picking the longest matching prefix. A service provider's backbone carries the full Internet table plus every customer's routes. Because every hop repeats that lookup, every core router needs all of those routes, and that forces each of them to run the Border Gateway Protocol (BGP).

**Multiprotocol Label Switching (MPLS)** (Request for Comments (RFC) 3031) fixes this. The network's edge does the IP lookup once and stamps a short number, a label, onto the packet. Every core router then forwards on that number alone.

This lesson covers the MPLS data plane and the **Label Distribution Protocol (LDP)** (RFC 5036) in depth:

- the exact wire format of a label;
- how routers build and fill their label tables;
- how LDP finds its neighbors and brings up sessions;
- why the second-to-last router usually strips the label early;
- what happens when LDP and the Interior Gateway Protocol (IGP) fall out of step.

## Before you start

This lesson goes deeper into what the first lesson of the module introduced. It assumes:

- **MPLS basics:** what a label is, and the ideas of push, swap and pop.
- **Routing basics:** the routing table, longest-prefix match, loopbacks and next hops.
- **IS-IS or OSPF basics:** adjacencies, link metrics, and how the shortest path is chosen.
- **TCP and UDP:** ports, and how a TCP connection opens.

## Where MPLS came from, and what it is for

Picture a parcel depot where every clerk along the route reopens the box to reread the full address. MPLS is the decision to read the address once, at the door, and stick a short code on the outside. The idea sounds obvious now. It came out of two very different kinds of network.

**Two ways to forward.** In the mid-1990s, Asynchronous Transfer Mode (ATM) switches forwarded small fixed-size cells on a short, fixed-length number, while IP routers had to find the longest matching prefix for packets of any size. Several companies proposed ways to combine the two.

**Labels for routes, not for flows.** One difference between the proposals mattered a great deal. The startup Ipsilon labeled flows, so traffic created the state. Cisco's Tag Switching labeled routes, so the state never exceeds the size of the routing table, and it stays put when traffic patterns change ([RFC 2105 §4.1](https://www.rfc-editor.org/rfc/rfc2105.html#section-4.1)). MPLS inherited labels bound to routes. The Background section near the end tells who proposed what, and how it became one standard.

### What it turned out to be good for

Speed was the hope that didn't last. Bruce Davie, who worked on Tag Switching at Cisco, recalls that his group went as far as designing a line card that could forward only labeled packets. It was barely cheaper than a full IP card and no faster, because fast IP lookup was by then largely a solved problem ([Davie, 2022](https://www.theregister.com/2022/03/02/mpls_history/)). So don't explain MPLS as "faster than IP". What lasted is this:

- **The core can stay ignorant.** If only the border routers know the outside world and the interior just switches labels, the interior routers never carry BGP routes ([RFC 3031 §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-4.6)).
- **The edge can be clever.** The label can stand for anything the ingress router knows, such as the port a packet arrived on, and the core needs no change to honor it ([RFC 3031 §2.1](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1)).
- **Virtual Private Networks (VPNs).** Davie credits enterprise VPNs with making MPLS take off. In a 2004 survey of LDP operators, 9 of the 11 who answered named Layer 3 VPNs as a reason they ran it ([RFC 5037 §2.2](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.2)).

The price is a second layer of state. Every router now keeps labels as well as routes, a separate protocol has to hand them out, and a path works only if every hop on it has the right label. Most of the failures later in this lesson are the two layers disagreeing.

## The MPLS shim header on the wire

MPLS sits between Layer 2 (such as Ethernet) and Layer 3 (such as Internet Protocol version 4 (IPv4) or Internet Protocol version 6 (IPv6)). That's why engineers sometimes call it "Layer 2.5". When an edge router puts an IPv4 packet into Ethernet plus MPLS, it does two things:

- It changes the Ethernet header's EtherType field from `0x0800` (IPv4) to **`0x8847`** (MPLS unicast). That tells the next router a label follows.
- It inserts one or more 4-byte (32-bit) **label stack entries** just before the IP header. Together they are often called the **shim header** (RFC 3032 §2.1).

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

**Why these four fields, and why so small?** Every extra header is a tax on every packet, and Davie remembers that keeping it small was, for some of the designers, the most important goal of all. But a core router isn't supposed to look past the label, so anything that affects forwarding had to be in the label entry. Two things made the cut besides the label and the stack bit. TTL was non-negotiable, because labeled packets follow IP routing and routing can loop for a moment. Priority got three bits instead of a full byte, a compromise between size and a feature few networks used in 1996 ([Davie, 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/)).

Older command output and capture tools still say EXP, for "experimental", the name the Traffic Class field had until 2009.

<details class="deeper"><summary>Going deeper: the field that isn't there</summary>

Ethernet has an EtherType and IPv4 has a Protocol field, each saying what comes next. A label stack entry has nothing of the kind. When the last label is popped, the router must already know whether IPv4 or IPv6 lies underneath, and it has to work that out from the label's value, possibly helped by a look at the packet itself ([RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2)).

That puts a duty on whoever assigns labels. A label must be used for one network protocol only, or for a set of protocols that can be told apart by looking at the header. It also explains why there are two explicit null labels, one for IPv4 and one for IPv6, in the list further down: the number itself is the "what comes next" field.

A router in the middle of the path has the same problem when it wants to report an error. If it can't tell what protocol the packet is, it has to drop it silently.

</details>

**A worked example.** Take one ping. The IPv4 Internet Control Message Protocol (ICMP) echo is 84 bytes: a 20-byte IP header and a 64-byte ICMP message. With a 14-byte Ethernet header, that's **98 bytes** on the wire. Now the ingress router pushes one label: Label `21`, `TC = 0`, `S = 1`, `TTL = 63`. The frame grows by 4 bytes to **102 bytes**, with EtherType `0x8847`. In hexadecimal, those 4 bytes are `0x0001513f`:

- top 20 bits: `0x00015` = decimal `21` (the label);
- next 3 bits: `000` = `0` (TC);
- next 1 bit: `1` (`S = 1`, bottom of stack);
- last 8 bits: `0x3f` = decimal `63` (TTL).

Each label adds 4 bytes. A stack of two labels, as in Layer 3 Virtual Private Networks (L3VPNs), adds **8 bytes**: a 98-byte ping becomes 106 bytes, and a full 1,500-byte IP packet becomes 1,508 bytes. Core links need room above 1,500 bytes, or full-sized customer packets are dropped.

### Why a shim, and not a field in the link header

MPLS was meant to run over many kinds of links. The 1997 charter of the Internet Engineering Task Force (IETF) working group for MPLS listed Packet over SONET, Frame Relay, Asynchronous Transfer Mode (ATM), Ethernet and Token Ring. Those links did not offer the same thing. An ATM switch already forwarded every cell on a short number in the cell header, its virtual path and virtual channel identifiers, and swapped that number at each hop: a label switch in all but name. An Ethernet frame, or a frame of the Point-to-Point Protocol used on serial links, had no field to put a label in.

The standards of January 2001 handled both cases. On ATM, RFC 3035 carries the top label in those cell-header identifiers, and RFC 3031 notes that legacy label-swapping switches such as ATM switches could become label switching routers with a software upgrade. Everywhere else, RFC 3032 decides: **put a stack of 4-byte label entries after the link-layer header and before the network-layer header**, a shim that needs nothing from the link. Even on ATM, the labels below the top one travel in that same shim.

That is why the frame in the worked example above is ordinary Ethernet with one new EtherType. The Ethernet header stayed exactly as it was, and MPLS slid in underneath it. Every link in this module's labs is Ethernet, so the shim is all you will see.

```show
title: "Where does the label go?"
text: Step through one labeled packet crossing an Ethernet link, an ATM link, and Ethernet again.
simplifies: "A made-up mixed core with example label values; the labs use only Ethernet. On the ATM hop the packet is really cut into cells, each carrying the label in its cell header; label distribution is not shown."
stage:
  nodes:
    pe1: {at: [40, 120], label: "pe1"}
    p1: {at: [240, 120], label: "p1 (Ethernet and ATM)"}
    p2: {at: [440, 120], label: "p2 (ATM switch as LSR)"}
    pe2: {at: [640, 120], label: "pe2"}
  links: [{pe1-p1: Ethernet}, {p1-p2: ATM}, {p2-pe2: Ethernet}]
simulate:
  - caption: "The problem: pe1 must send a labeled packet over Ethernet, and the Ethernet header has no field for a label."
    ports: {pe1:p1: {text: "no label field", tone: warn}}
  - caption: "RFC 3032's answer: a 4-byte label entry between the Ethernet header and the IP header, with EtherType 0x8847 saying a label follows."
    send: [{from: pe1, to: p1, label: "Ethernet | [21] | IPv4", color: "#1c7ed6"}]
    ports: {pe1:p1: {text: "shim: EtherType 0x8847", tone: ok}}
  - caption: "On the ATM hop, RFC 3035 carries the top label in the cells' virtual path and channel identifiers, which the ATM switch already swaps at every hop."
    send: [{from: p1, to: p2, label: "cells, label in cell header", color: "#7048e8"}]
    ports: {p1:p2: {text: "label in cell header", tone: info}}
  - caption: "Back on Ethernet, the label returns to the shim. The 4-byte format needs nothing from the link, so it works where the link header has no field for a label."
    send: [{from: p2, to: pe2, label: "Ethernet | [17] | IPv4", color: "#1c7ed6"}]
    ports: {p2:pe2: {text: "shim again", tone: ok}}
```

### Reserved labels (0–15)

RFC 3032 §2.1 reserves labels `0` through `15` as signals, not destinations. Three of them appear constantly in real cores:

- **Label 0 — IPv4 Explicit Null:** The penultimate (second-to-last) router swaps the top label to `0` and **sends it on the wire**. The egress router receives Label `0`, reads its TC bits for QoS, pops it, and forwards the IPv4 packet underneath.
- **Label 2 — IPv6 Explicit Null:** Identical to Label `0`, but signals an IPv6 payload underneath.
- **Label 3 — Implicit Null:** Never transmitted on the wire. An egress router advertises Label `3` in the control plane to tell its upstream neighbor: "pop the top label yourself and send me the remaining packet."

The space has filled a little since then. RFC 3032 defined values 0 to 3 and set the rest aside, and three more have been assigned: 7, 13 and 14. They are now called **special-purpose labels**, and new ones are handed out sparingly, because forwarding hardware often needs costly changes to treat a label specially ([RFC 7274 §1](https://www.rfc-editor.org/rfc/rfc7274.html#section-1)).

## Roles, actions, and the three forwarding tables

An MPLS domain has two router roles:

- **Label Edge Router (LER)**, called a **Provider Edge (PE)** router in service-provider networks. It sits at the boundary of the MPLS core. An **ingress LER** sorts each incoming IP packet into a **Forwarding Equivalence Class (FEC)** and **pushes** a label. A FEC is a set of packets that follow the same path, typically one IP prefix such as `10.255.0.4/32`. An **egress LER** **pops** the final label and delivers the IP packet.
- **Label Switching Router (LSR)**, called a **P** router in the core. It receives a labeled frame and looks up only the top label. It **swaps** that label for the one the next router expects (or **pops** it on the second-to-last hop) and sends the frame out the next interface.

Every label is **locally significant**: it means something only to the router that allocated it. Router `p1` picks its own inbound label for `192.168.2.0/24`, say `21`, and tells its neighbors to send `21`. Router `p2` picks its own label for the same prefix, independently, say `30`. So when `p1` forwards a packet to `p2`, it swaps `21 → 30`. If two routers pick the same number by coincidence, they still do a swap.

Why does the *receiving* router choose the number? RFC 3031 §3.4 calls this **downstream assignment**: the router nearer the destination binds the label and tells the router behind it. Its example is a router that can only look up labels in a certain range. It simply binds labels in that range ([RFC 3031 §3.4](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.4)).

A label is an index into the receiver's own table, so the receiver is the one who knows what it can look up. The cost is that a label means nothing until the binding message arrives. That is why a label distribution protocol has to exist. (This paragraph is the lesson's own reasoning.)

Three structures inside every router tie IP routing to label switching (RFC 3031 §3.10–§3.15):

| Table / structure | What it holds | Role in forwarding |
|---|---|---|
| **Routing Information Base (RIB) / Forwarding Information Base (FIB)** | Best IP routes from the IGP (for example, Intermediate System to Intermediate System (IS-IS)). On an ingress LER, the **FEC-to-NHLFE (FTN)** map attaches an outgoing label push to each IP route. | Used by ingress LERs to decide which label to push onto unlabeled IP packets, and by all routers to know which neighbor is the active IGP next hop. |
| **Label Information Base (LIB)** | Every local label this router allocated, plus every remote label binding learned from *every* LDP neighbor for each FEC. | Control-plane warehouse. Holds both the active next hop's binding and backup bindings from non-next-hop neighbors. |
| **Label Forwarding Information Base (LFIB)** | Active data-plane label entries, mapping an **Incoming Label Map (ILM)** (inbound label) to a **Next Hop Label Forwarding Entry (NHLFE)** (action: swap or pop, outgoing interface, next-hop IP). | Used by transit LSRs and egress LERs to forward arriving MPLS frames at line rate without reading the IP header. |

The **Label Switched Path (LSP)** is the one-way chain of push, swap and pop entries from the ingress LER to the egress LER. Notice that control and data travel in opposite directions. **Labels propagate upstream**, from egress toward ingress. **Packets flow downstream**, from ingress toward egress.

What if a packet arrives with a label the router has no entry for? It is tempting to strip the label and route the IP packet underneath. RFC 3031 warns against that. The label may have meant a path that IP routing knows nothing about, so the packet could loop, or the router may not know the inner address at all. Unless it is known to be harmless, the safe move is to **discard** ([RFC 3031 §3.18](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.18), and §3.22 for a missing outgoing label). Keep this rule in mind. In the lesson's own reading, it is one reason a gap in an LSP can show up as silent loss while plain IP pings on the same path still work.

Step through both directions on the `mpls-ldp` series topology. The label values are the ones the
`mpls-ldp-lib-lfib` lab measured for `192.168.2.0/24`: `pe1` pushed `21`, `p1` swapped `21 → 21`,
and `p2` popped because `pe2` had advertised implicit null.

```show
title: Labels flow upstream, packets flow downstream
text: Step through the bindings for 192.168.2.0/24 traveling from pe2 back to pe1, then h1's packet using them.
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

## How LDP discovers neighbors and builds a session

LDP does not run Shortest Path First (SPF) or build a map of the network. It rides on top of the IGP. The IGP picks the best next hop for every prefix, and LDP hands out the labels that match those paths.

**Why a separate protocol?** Labels can also ride inside a routing protocol, and BGP does carry them for some services. RFC 3037 says LDP is useful when a path must cross routers that don't all support a common piggybacked approach to distributing labels ([RFC 3037 §1](https://www.rfc-editor.org/rfc/rfc3037.html#section-1)).

**What LDP doesn't do.** LDP follows the IGP and can't steer traffic elsewhere. Two extensions competed for that job: one added explicit paths to LDP, the other added labels to the Resource Reservation Protocol (RSVP). In 2003 the working group chose the RSVP one, RSVP-TE, and stopped work on the LDP variant ([RFC 3468](https://www.rfc-editor.org/rfc/rfc3468.html)). That is why LDP still means "follow the shortest path", and steering traffic is taught separately, with RSVP-TE and Segment Routing.

**Why two transports?** Finding a neighbor means talking to someone you don't know yet, which suits a multicast datagram. Trading labels needs every message to arrive, in order, so everything after discovery runs over TCP ([RFC 5036 §1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2)). Reliable delivery also means a label is announced once and never has to be refreshed ([RFC 3037 §3](https://www.rfc-editor.org/rfc/rfc3037.html#section-3)). The cost is that losing the session loses every label learned over it.

An LDP peering comes up in two phases (RFC 5036 §2.4–§2.5): first the routers find each other, then they open a session.

### Phase 1: Basic Discovery over UDP port 646

Discovery saves the operator from configuring each router with a list of its label switching neighbors. Every LDP-enabled interface regularly sends a **Link Hello**. It's a User Datagram Protocol (UDP) datagram to port **`646`**, multicast to **`224.0.0.2`**, the all-routers address on the local link (Ethernet Media Access Control (MAC) address `01:00:5e:00:00:02`).

How often? RFC 5036 §3.5.2 sets the default Link Hello hold time to **15 seconds**: a neighbor not heard for that long is dropped. The RFC recommends sending Hellos at a third of the hold time or more often. FRRouting (FRR), which runs these labs, sends one every **5 seconds** (`ldpd/ldp.h`). So a single lost Hello never drops a neighbor (§3.5.2.1).

Each Hello carries two key identifiers. The first sits in the fixed header that starts every LDP packet. The second is an optional Type-Length-Value (TLV) field:

- **LDP Identifier (6 bytes):** a 4-byte **LSR ID**, usually the router's `/32` loopback address, plus a 2-byte **Label Space ID**. A Label Space ID of `:0` (as in `10.255.0.1:0`) means a **per-platform label space**: a label means the same thing on every interface of that router.
- **IPv4 Transport Address TLV:** the IP address the router wants to use for the Transmission Control Protocol (TCP) session that comes next. Common practice is the router's `/32` loopback. The lesson's own example shows why: two routers share two parallel links, and one link flaps. A session anchored on the loopbacks stays up over the second link. A session on an interface address would tear down and drop every binding.

Modern implementations also support the **Generalized TTL Security Mechanism (GTSM)** (RFC 6720), a guard against forged session packets. A router signals support with the `G` flag in its Link Hellos. When both neighbors set it, each sends every session packet with IP TTL `255` and drops any session packet that arrives with less. A packet from even one hop farther away arrives with at most `254`. So an attacker elsewhere in the network can't inject packets into the LDP session.

The limit: GTSM doesn't replace authentication, because someone already on the link can still send a packet with TTL 255 ([RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1)).

### Phase 2: Active/Passive TCP session and the 5-state machine

Once two routers hear each other's Hellos and have an IGP route to each other's transport address, they open a **single** TCP connection on port **`646`**. A session uses exactly one connection, so one side has to dial and the other has to wait. RFC 5036 §2.5.2 settles it without any negotiation: both routers already know both transport addresses from the Hellos, so each compares them as unsigned 32-bit numbers and reaches the same answer:

- the router with the **higher** transport address takes the **Active** role and initiates TCP (`SYN` to peer's port `646`);
- the router with the **lower** transport address takes the **Passive** role and listens on port `646`.

For example, between `10.255.0.1` and `10.255.0.2`, `10.255.0.2` is higher. It opens TCP from a random (ephemeral) source port to `10.255.0.1:646`. Once TCP is up, the session walks through the five-state **Finite State Machine (FSM)** (RFC 5036 §2.5.4):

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

1. **NonExistent:** no TCP connection yet.
2. **Initialized:** TCP is up. The Active peer sends an **Initialization** message proposing the session parameters, and moves to **OpenSent**. The parameters include the label advertisement mode and the **KeepAlive hold time**. RFC 5036 sets no default. FRR proposes **180 seconds** and sends KeepAlives every **60 seconds**, a third of that (source file ldpd/ldp.h). If the two peers propose different values, the smaller wins.
3. **OpenRec (Passive side):** the Passive peer receives the Active peer's Initialization and checks the parameters. It sends its own **Initialization**, then a **KeepAlive**, and waits in **OpenRec**.
4. **OpenSent → OpenRec (Active side):** the Active peer receives an acceptable Initialization from the Passive peer, sends its own **KeepAlive**, and moves to **OpenRec**.
5. **OpenRec → Operational (both sides):** each peer waits in OpenRec until the other side's KeepAlive arrives, then enters **Operational**. An unacceptable Initialization goes differently: say it carries a label advertisement mode the peer won't accept. The peer sends a **Notification** with an error code, and the session falls back to NonExistent.

The Passive side waits for a reason. A router can advertise more than one label space, and on a fresh TCP connection the Passive side can't tell which one the caller wants. The Initialization message names both ends' LDP Identifiers, so the Passive side can match it to a Hello it heard earlier. If nothing matches, it refuses the session ([RFC 5036 §2.5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.3)).

Two routers that disagree on a parameter could reject each other forever. So after a rejected Initialization the Active side must wait at least 15 seconds before trying again, and the wait grows to a ceiling of at least 2 minutes ([RFC 5036 §2.5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.3)). This matters when you troubleshoot: after you fix a mismatch, the session may stay down for a while even though the configuration is now right.

### Address and Label Mapping messages

Once a session is `Operational`, two kinds of message fill the forwarding tables (RFC 5036 §3.5.5, §3.5.7). **Address** messages list each router's own interface addresses. **Label Mapping** messages carry one FEC each, with the label the sender picked for it.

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

```show
title: "The same start-up, captured in a real run"
text: "A throwaway run of mpls-ldp-discovery, captured on pe1's eth1 while LDP was turned on at both ends. Step through it in order."
scene:
  type: ladder
  parties: [{pe1: "pe1 .1 (Passive)"}, {p1: "p1 .2 (Active)"}]
  from: "throwaway run of mpls-ldp-discovery, tshark on pe1:eth1 port 646"
simplifies: "TCP ACKs and repeat Hellos are left out; 6 Label Mappings each way are one arrow."
simulate:
  - caption: "Hellos both ways to 224.0.0.2, UDP 646, every 5 seconds."
    send:
      - {from: p1, to: pe1, label: "Hello", color: "#1c7ed6", pdu: {proto: LDP Hello, source address: 10.0.1.1, destination: 224.0.0.2, LDP ID: "10.255.0.2:0"}}
      - {from: pe1, to: p1, label: "Hello", at: 0.4, color: "#1c7ed6"}
  - caption: "5.04 s in: p1 (the higher address) opens TCP from port 33667 to pe1's 646."
    send:
      - {from: p1, to: pe1, label: "TCP SYN 33667 → 646", color: "#2b8a3e", pdu: {proto: TCP SYN, source port: 33667, destination port: 646}, tag: [source port]}
  - caption: "p1 sends Initialization: version 1, KeepAlive 180 s, receiver 10.255.0.1."
    send:
      - {from: p1, to: pe1, label: "Initialization", color: "#2b8a3e", pdu: {proto: LDP Initialization, version: 1, KeepAlive time: 180, receiver LSR ID: 10.255.0.1}}
  - caption: "pe1 answers with Initialization and KeepAlive in one segment."
    send:
      - {from: pe1, to: p1, label: "Initialization + KeepAlive", color: "#2b8a3e"}
  - caption: "p1's KeepAlive, with its Address message in the same segment: both sides are OPERATIONAL."
    send:
      - {from: p1, to: pe1, label: "KeepAlive + Address", color: "#2b8a3e"}
  - caption: "pe1's Address, then the Label Mappings. All of this took under 15 ms."
    send:
      - {from: pe1, to: p1, label: "Address", color: "#e8590c"}
      - {from: p1, to: pe1, label: "Label Mapping ×6", at: 0.4, color: "#e8590c"}
      - {from: pe1, to: p1, label: "Label Mapping ×6", at: 0.8, color: "#e8590c"}
```

<details class="deeper"><summary>Going deeper: the LDP message format</summary>

Every LDP packet, a UDP Hello or TCP session data, starts with a 10-byte **LDP Protocol Data Unit (PDU) header** (RFC 5036 §3.1). The header holds the Version (2 bytes, always `1`), the PDU Length (2 bytes) and the 6-byte LDP Identifier (`10.255.0.2:0`). One or more **messages** follow. Each message has a 1-bit Unknown flag, a 15-bit Message Type, a 2-byte Length, a 4-byte Message ID, and then a list of TLV parameters.

| Message | Type | Key TLVs | Sent when |
|---|---|---|---|
| Notification | `0x0001` | Status (error code, fatal or not) | an error, or a graceful shutdown |
| Hello | `0x0100` | Common Hello Parameters (hold time, Targeted and Request flags), IPv4 Transport Address | discovery, every 5 s |
| Initialization | `0x0200` | Common Session Parameters (KeepAlive time, advertisement mode, max PDU length, receiver's LDP ID) | once, at session start |
| KeepAlive | `0x0201` | none | every 60 s if nothing else was sent |
| Address / Address Withdraw | `0x0300` / `0x0301` | Address List | session up, interface added or removed |
| Label Mapping | `0x0400` | FEC (prefix), Generic Label (20-bit value) | a binding is created |
| Label Request | `0x0401` | FEC | mainly in Downstream on Demand; an upstream router may also ask in unsolicited mode when it lacks a label it needs |
| Label Withdraw | `0x0402` | FEC, optional label | the binding is no longer valid |
| Label Release | `0x0403` | FEC, optional label | the receiver no longer needs the binding |

So the line "for `10.255.0.4/32`, use label 22" is a Label Mapping message with a FEC TLV (`0x0100`) holding a Prefix element for `10.255.0.4/32` and a Generic Label TLV (`0x0200`) holding `22`. Implicit null is the same message with label `3`.

</details>

<details class="deeper"><summary>Going deeper: Targeted LDP, between routers that aren't neighbors</summary>

Link Hellos only reach routers on the same wire. Some designs need an LDP session between routers several hops apart:

- pseudowires between two PEs (RFC 4447, since replaced by RFC 8077);
- Remote Loop-Free Alternate (LFA) fast reroute, where a router needs the label a far-away node uses for a destination (`mpls-isis-rlfa-remote-lfa`).

**Extended discovery** (RFC 5036 §2.4.2) handles this. It sends **Targeted Hellos** by unicast to UDP port 646 on the remote router's address. They carry the Targeted flag and have a default hold time of **45 seconds**. The TCP session that follows is the same as a link session.

Targeted sessions also give **session protection**, a vendor feature (Cisco Internetwork Operating System (IOS): `mpls ldp session protection`). A targeted Hello adjacency runs alongside the link adjacency between two directly connected neighbors. If their link fails, the session, and every binding learned over it, survives over another path. Nothing has to be rebuilt when the link returns.

GTSM and session protection pull against each other. GTSM insists that the peer is one hop away, while a protected session may have to travel several hops when the direct link is down. RFC 6720 says such features need GTSM turned off for that peer ([RFC 6720 §1.2](https://www.rfc-editor.org/rfc/rfc6720.html#section-1.2)).

</details>

Why does LDP need the **Address** message? LDP names its peers by their loopback LSR ID (`10.255.0.2`). The IGP, though, puts interface addresses in the RIB as next hops (such as `10.0.1.1`). The Address message tells `pe1` that `10.0.1.1` belongs to LDP peer `10.255.0.2` ([RFC 5036 §2.7](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.7)). Without it, `pe1` could never match the IGP next hop to `p1`'s label bindings, and the LFIB would stay empty.

## LDP distribution, retention, and control modes

RFC 5036 §2.6 defines three independent choices for how an LSR advertises, stores and chains label bindings:

| Dimension | Option A | Option B | Typical default |
|---|---|---|---|
| **Label Advertisement** | **Downstream Unsolicited (DU):** advertise a local label to every peer proactively without being asked. | **Downstream on Demand (DoD):** allocate and send a label only when an upstream peer sends a Label Request. | **DU** (FRR; all 11 operators in the 2004 survey below) |
| **Label Retention** | **Liberal:** keep every remote binding in the LIB, even from peers that are not the current IGP next hop. | **Conservative:** keep only the binding from the current IGP next hop; discard all others. | **Liberal** (FRR; 10 of the 11 operators in the survey) |
| **Label Distribution Control** | **Independent:** advertise a local label for any IGP prefix immediately, without waiting for a downstream label. | **Ordered:** advertise a local label only if this router is the egress for the FEC, *or* already holds a downstream next-hop binding. | **Independent** in FRR, with Ordered as an option; both modes were in use in the survey |

Why offer choices at all? RFC 3037 ties them to the hardware. Where label resources are scarce, as on ATM and Frame Relay links, it suggests Downstream on Demand with conservative retention. Where labels are not scarce, it suggests Downstream Unsolicited with liberal retention ([RFC 3037 §3](https://www.rfc-editor.org/rfc/rfc3037.html#section-3), [§4](https://www.rfc-editor.org/rfc/rfc3037.html#section-4)). The second style won in practice. When 11 operators answered the working group's 2004 survey, all of them used Downstream Unsolicited and all but one used liberal retention. Control mode was the open question: both modes were in use, and five of the networks mixed them ([RFC 5037 §2.3](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3)).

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

Liberal retention costs memory and messages for labels that may never be used. The payoff is a quick reaction to routing changes ([RFC 5036 §2.6.2.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2.2)). Say the primary link fails and IS-IS switches to a backup neighbor. That neighbor's label is already sitting in the LIB (`In Use = no`), so it can be promoted into the LFIB without waiting for a new LDP exchange.

<details class="deeper"><summary>Going deeper: the lifecycle of one binding (Mapping, Withdraw, Release)</summary>

A binding lives as long as the route behind it. Say `pe2`'s loopback `10.255.0.4/32` disappears from `p2`'s routing table. `p2` sends a **Label Withdraw** for that FEC to every peer it had sent the Mapping to. Each peer removes the binding from its LIB and LFIB and answers with a **Label Release**, telling `p2` the label number is free to reuse. Only then does `p2` put the label back in its pool. This handshake prevents a nasty race. If `p2` reused label 30 for a new FEC while `p1` still had "swap to 30" installed, `p1` would send traffic for the old destination down the new LSP.

Under liberal retention, the router also keeps bindings from peers that are *not* the next hop. A Withdraw from such a peer changes the LIB but not the LFIB. Only bindings marked "in use" change forwarding.

</details>

Ordered versus Independent control is a classic operational trade-off. Independent control copies the way IP itself works: each router decides alone and trusts routing to converge quickly. Ordered control is for when you need to be sure of the whole path before using it ([RFC 3031 §3.19](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.19)).

Picture LDP breaking on the last hop, `p2–pe2`, while IS-IS stays up:

- Under **Independent Control**, `p2` and `p1` still hand labels to `pe1`. `pe1` happily pushes labels into a broken LSP, silently blackholing (dropping) VPN traffic.
- Under **Ordered Control**, `p2` won't advertise a label to `p1` until `pe2` has given `p2` a binding. If `p2–pe2` loses LDP, `p2` sends a **Label Withdraw** upstream to `p1`, which withdraws from `pe1`. LSPs are built and torn down strictly from egress to ingress.

The two modes work together on the wire, but the guarantee doesn't survive mixing. Unless every router on the path uses ordered control, the network behaves much as if all of them were independent ([RFC 3031 §3.19](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.19)). Operators felt this in practice: the 2004 survey lists "silent failures" under independent control, where a break isn't reported to the head of the LSP ([RFC 5037 §2.6](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.6)).

That is the behavior RFC 5036 §2.6.1.2 describes. Implementations can fall short of it: in `mpls-ldp-ordered-control` you'll see FRR 10.4's `p1` keep its label advertised to `pe1` after `p2` withdraws.

```show
title: "Retention and control, seen in two real runs"
text: "Rows from two labs' runs: p1's LIB in mpls-ldp-lib-lfib (liberal retention), then p1 and pe1 in mpls-ldp-ordered-control before and after p2 dropped LDP to pe2."
scene:
  type: table
  from: "mpls-ldp-lib-lfib and mpls-ldp-ordered-control runs, show mpls ldp ipv4 binding"
simplifies: "Two prefixes from two different runs; label numbers are from those runs and can differ in yours."
tables:
  "LIB rows":
    columns: [router and binding, their label, in use]
    rows:
      - ["p1: 192.168.2.0/24 from p2", "21", "yes"]
      - ["p1: 192.168.2.0/24 from pe1", "21", "no"]
simulate:
  - caption: "Liberal retention (lib-lfib). p1 keeps the label from both peers. Only the one from its IS-IS next hop, p2, is in use; pe1's is kept, ready if the route ever moves."
    mark: {"LIB rows": {"p1: 192.168.2.0/24 from p2": ok, "p1: 192.168.2.0/24 from pe1": warn}}
  - caption: "Ordered control (ordered-control, after Task 1), all links healthy. p1 uses p2's label 19 for pe2's loopback, and pe1 uses p1's label 19."
    tables: {"LIB rows": {del: ["p1: 192.168.2.0/24 from p2", "p1: 192.168.2.0/24 from pe1"], set: [["p1: 10.255.0.4/32 from p2", "19", "yes"], ["pe1: 10.255.0.4/32 from p1", "19", "yes"]]}}
  - caption: "p2 takes eth2 out of LDP. Ordered control makes p2 withdraw its label, and p1's row empties: no label, not in use."
    tables: {"LIB rows": {set: [["p1: 10.255.0.4/32 from p2", "-", "no"]]}}
    mark: {"LIB rows": {"p1: 10.255.0.4/32 from p2": bad}}
  - caption: "The RFC says p1 should now withdraw from pe1 as well. FRR 10.4 did not: pe1 still has p1's 19, in use, and keeps pushing it into a broken path."
    mark: {"LIB rows": {"pe1: 10.255.0.4/32 from p1": bad}}
```

## Penultimate Hop Popping versus Explicit Null

An egress LER (`pe2`) must do an IP lookup for its directly connected prefixes, to find the local host or customer interface. If the penultimate router (`p2`) sent it a normal label, `pe2` would do **two** lookups per packet: an LFIB lookup to pop the label, then a FIB lookup on the IP destination.

**Penultimate Hop Popping (PHP)** (RFC 3031 §3.16) removes that extra lookup. `pe2` advertises **Implicit Null (Label 3)** for its directly connected prefixes. When `p2` gets a packet for `pe2`, it pops the top label itself. It forwards what's underneath (plain IPv4, or an inner VPN label in an L3VPN), and `pe2` does only one lookup.

The architects gave two arguments. In principle, the label's job is to get the packet to the egress, and once the penultimate router has decided to send it there, the label has nothing left to do. In practice, a router's fast path is simpler to build, and easier to fit in a fixed time budget, if it never needs a second lookup. As a bonus, the egress doesn't even have to understand MPLS ([RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)).

It is a request, not a rule. Some hardware of the time couldn't pop a label, so the penultimate router pops only when the egress asks for it, or when the next router doesn't speak MPLS at all.

PHP has one drawback. Popping the outer label one hop early also throws away its **3-bit TC (QoS) field** before the egress PE sees it. Whether that matters depends on the Differentiated Services (DiffServ) model the provider runs (RFC 3270):

- In the **Pipe** model, the core's QoS markings live in the MPLS TC bits; the customer's inner IP Differentiated Services Code Point (DSCP) is not overwritten. The egress PE queues on those TC bits towards the customer. Losing TC one hop early breaks the design.
- The **Short-Pipe** model avoids the problem: the egress PE queues on the customer's DSCP instead. That's why it pairs naturally with PHP.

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
  - caption: pe2 reads TC 5 for its queueing towards the customer, pops label 0 and forwards the IPv4 packet. The cost is 4 bytes on the last link and, on some platforms, extra work at the egress to handle the label.
    send:
      - {path: [pe2, h2], label: "IPv4", color: "#e8590c"}
```

**Explicit Null (Label 0 for IPv4, Label 2 for IPv6)** solves this. `pe2` advertises Label `0`. `p2` swaps the top label to `0`, copying the TC bits, and `pe2` reads TC, pops Label `0` and forwards. RFC 3032 first allowed Explicit Null only at the bottom of the stack (`S=1`), which ruled it out for L3VPNs. **RFC 4182** removed that restriction, so Label `0` can sit on top of an inner VPN label (`S=0`). Its authors note that RFC 3032 gave no reason for the rule ([RFC 4182 §2](https://www.rfc-editor.org/rfc/rfc4182.html#section-2)), and that the Pipe model is a good case for breaking it ([RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3)).

## Seen in a running lab

In `mpls-ldp-lib-lfib`, `p1` has found its two LDP neighbors with Hellos and opened a session to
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

The binding table is the LIB. It holds `p1`'s own label `21` for the prefix, and one remote label from
each neighbor: `pe1`'s `21` and `p2`'s `19`. Only `p2` is the IS-IS next hop, so only its
binding is `In Use`. `pe1`'s is kept in case the IGP ever moves the next hop there. The LFIB
(`show mpls table`, and the kernel's MPLS table under it) holds just the used one: in `21`, out `19`.
In this run `p1` swaps `21 → 19`, not `21 → 21` as in the step-through above. Label numbers depend
on the order each router allocated them.

## What goes wrong: LDP–IGP desynchronization

Because LDP follows the IGP, a classic MPLS core outage happens when **the IGP converges faster than LDP**. Take a failed link that comes back up. IS-IS brings its adjacency `Up` first and starts routing transit traffic over the link. LDP is still busy with Hello discovery (one Hello every 5 seconds) and the TCP handshake. In that gap, transit routers get MPLS or L3VPN packets for a next hop that has no outgoing label, and silently drop them.

The same blackhole happens if an engineer forgets to enable LDP on one side of a core link. IS-IS stays `Up` with a low metric, pulls all traffic onto that link, and drops every VPN packet.

This was no corner case. In the 2004 survey, operators named the synchronization between LDP and the IGP as the main protocol issue, including loss when a link comes *up*: a repair that causes an outage ([RFC 5037 §2.6](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.6)). LDP can't fix this alone, because it isn't a routing protocol and can't send traffic another way ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)).

**LDP–IGP Synchronization (RFC 5443)** closes this window by letting LDP hold the IGP back. Until the link's LDP session is `Operational` and has exchanged bindings, IS-IS advertises the link with the **maximum wide metric, `16,777,214` (`0xFFFFFE`)**. That's one less than `0xFFFFFF`, the maximum link metric, which keeps a link out of the normal shortest-path calculation (RFC 5305 §3). So transit traffic rides any healthy backup path instead of being dropped, and only moves onto the link once LDP is synchronized.

Why the highest usable cost, instead of hiding the link? So that plain IP traffic can still use it as a last resort in a massive failure ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)). The trade-off is that IP traffic, which didn't need labels, takes the longer path for a while too.

<details class="deeper"><summary>Going deeper: how does a router know all the labels have arrived?</summary>

In base LDP, it doesn't. RFC 5036 has no "that was the last one" message, unlike BGP, which has an End-of-RIB marker. So RFC 5443, written by Markus Jork, Alia Atlas and Luyuan Fang and published in March 2009, suggests a simple timer: once the session is up, wait a while, then assume the labels are in. It sets no default, because table sizes and equipment vary too much ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)).

The missing marker arrived in August 2010. **End-of-LIB** is a Notification message that says "I've sent you all my labels", for peers that announce they can handle it ([RFC 5919 §4](https://www.rfc-editor.org/rfc/rfc5919.html#section-4)). The measured run below shows the timer approach: FRR waits 10 more seconds after the session is up.

</details>

If you ever see a core link suddenly carrying metric `16,777,214` while the link and its IS-IS adjacency are `Up`, synchronization is doing its job. Look for why LDP failed to reach `Operational` on that link, rather than disabling synchronization.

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
  - caption: The p1-pe2 link is down, so VPN traffic takes the longer path through p2, labeled all the way.
    send:
      - {path: [pe1, p1, p2, pe2], label: "labeled", color: "#e8590c"}
  - caption: The link comes back. IS-IS forms its adjacency within moments, but LDP still needs Hellos, a TCP session and label exchange. Sync makes IS-IS advertise the link at metric 16,777,214.
    links: {p1:pe2: up}
    ports: {p1:pe2: {text: "metric 16777214", tone: warn}}
    send:
      - {from: p1, to: pe2, label: IS-IS Hello, color: "#1c7ed6"}
  - caption: Traffic stays on the path through p2. Without sync, the cheaper link would attract it now and p1 would have no label for pe2, dropping VPN packets.
    send:
      - {path: [pe1, p1, p2, pe2], label: "labeled", color: "#e8590c"}
  - caption: LDP reaches Operational and the bindings arrive. IS-IS restores metric 10, and traffic moves onto the direct link, labeled.
    send:
      - {from: pe2, to: p1, label: "Label Mapping", color: "#1c7ed6"}
      - {path: [pe1, p1, pe2], label: "labeled", color: "#e8590c", at: 1}
    ports: {p1:pe2: {text: "metric 10", tone: ok}}
```

The same order with real times. In the lab `mpls-l3vpn-ldp-igp-sync`, a pulled `pe1–p1` cable was put back with synchronization on, and the viewer timed what followed:

```show
title: "After a repair, with sync: the times we measured"
text: Step through one repair of the pe1–p1 cable in mpls-l3vpn-ldp-igp-sync, sync on, counted from the moment the cable is back.
simplifies: "Times rounded from that lab's measured runs (its Part 4); columns are not to scale."
scene:
  type: lanes
  from: "mpls-l3vpn-ldp-igp-sync Part 4, viewer runs with sync on (pull the pe1–p1 cable)"
  lanes: [{isis: "IS-IS neighbor"}, {ldp: "LDP session"}, {metric: "link's cost"}, {traffic: "traffic"}]
  slots: [{fix: "0 s: cable back"}, {adj: "about 0.5 s"}, {sess: "about 5 s"}, {sync: "15.3 s"}]
simulate:
  - caption: "The cable is back. Traffic is still on the backup path through p2, labeled all the way."
    pins: {now: fix}
    mark: {traffic.fix: {text: "via p2, labeled", tone: ok}}
  - caption: "IS-IS is up again within about half a second. LDP isn't, so sync keeps the link's cost at the maximum, 16777214, and traffic stays on p2."
    pins: {now: adj}
    mark: {isis.adj: {text: "Up", tone: ok}, ldp.adj: {text: "waiting for Hello", tone: muted}, metric.adj: {text: "16777214 (max)", tone: warn}, traffic.adj: {text: "via p2, labeled", tone: ok}}
  - caption: "About 5 seconds in, the next LDP Hello arrives and the session comes up (Operational). FRR now waits 10 more seconds for the labels to arrive (wait-for-sync)."
    pins: {now: sess}
    mark: {ldp.sess: {text: "Operational", tone: ok}, metric.sess: {text: "16777214 (max)", tone: warn}, traffic.sess: {text: "via p2, labeled", tone: ok}}
  - caption: "15.3 seconds after the repair, sync is reached: the cost goes back to normal and traffic moves to p1, with a label. No packet was lost after the repair."
    pins: {now: sync}
    mark: {metric.sync: {text: "normal again", tone: ok}, traffic.sync: {text: "via p1, labeled", tone: ok}}
```

## Reference

- [RFC 3031 §3](https://www.rfc-editor.org/rfc/rfc3031.html#section-3): MPLS architecture, FEC, ILM, NHLFE, FTN, PHP (§3.16)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): label stack entry and reserved labels; label stack entries appear after the data link header and before any network layer header, and some data links may encode the top label differently (§2)
- [RFC 3031 §2.1, §3.4, §3.18, §3.19, §3.22, §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1): why classify once, who assigns labels, discarding packets with unknown labels, ordered versus independent control, and tunneling between BGP border routers
- [RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2): finding the network layer protocol under the last label
- [RFC 7274 §1](https://www.rfc-editor.org/rfc/rfc7274.html#section-1): special-purpose labels and the values assigned since RFC 3032
- [RFC 3035 §1, §3, §7, §9](https://www.rfc-editor.org/rfc/rfc3035.html#section-7): MPLS over ATM, January 2001: the top label is carried in the VPI/VCI field of the cell header, and the packet still carries a shim with every stack entry
- [RFC 3031](https://www.rfc-editor.org/rfc/rfc3031.html): legacy label-swapping switches such as ATM switches can be used as LSRs with suitable software upgrades
- [IETF 38 MPLS working group charter, April 1997](https://ietf.org/proceedings/38/97apr-final/xrtftr90.htm): label switching over Packet over SONET, Frame Relay, ATM, Ethernet and Token Ring
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html): EXP renamed Traffic Class, February 2009, and why (§1)
- [RFC 5036](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.4): LDP discovery and extended discovery (§2.4, §2.4.2), the session FSM and active role (§2.5), modes (§2.6), message formats (§3), Hello hold times of 15 s link and 45 s targeted, and the one-third interval (§3.5.2)
- [RFC 5036 §1.2, §2.5.3, §2.6.2.2, §2.7](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.3): why TCP, session initialization and the retry back-off, liberal retention, and the Address message; §3.5.7.1.4 and §3.5.8.1: when a Label Request may be sent
- [RFC 3037 §1, §3, §4](https://www.rfc-editor.org/rfc/rfc3037.html#section-1): B. Thomas and E. Gray, "LDP Applicability", January 2001: why a stand-alone protocol, and which modes suit which hardware
- [RFC 3036](https://www.rfc-editor.org/rfc/rfc3036.html): LDP Specification, January 2001, the first LDP specification, obsoleted by RFC 5036
- [RFC 5037 §1, §2](https://www.rfc-editor.org/rfc/rfc5037.html#section-2): "Experience with the Label Distribution Protocol (LDP)", October 2007: the 2004 operator survey
- [RFC 3468](https://www.rfc-editor.org/rfc/rfc3468.html): the working group's 2003 decision to focus on RSVP-TE for traffic engineering
- [RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1): what GTSM does and doesn't protect against; [RFC 6720 §1.2](https://www.rfc-editor.org/rfc/rfc6720.html#section-1.2): LDP features that need it turned off
- [RFC 5919](https://www.rfc-editor.org/rfc/rfc5919.html): LDP End-of-LIB
- [RFC 8077](https://www.rfc-editor.org/rfc/rfc8077.html): the current pseudowire specification, which replaced RFC 4447
- [RFC 6720 §2](https://www.rfc-editor.org/rfc/rfc6720.html#section-2): GTSM for LDP
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182.html): explicit null anywhere in the stack
- [RFC 3270 §2.6](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6): Differentiated Services over MPLS; Pipe "operates only without PHP", Short Pipe works with PHP
- [RFC 5443](https://www.rfc-editor.org/rfc/rfc5443.html): LDP–IGP synchronization
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): IS-IS wide metrics and the maximum link metric
- [RFC 4447 §5](https://www.rfc-editor.org/rfc/rfc4447.html#section-5): pseudowire PEs use LDP extended discovery
- [Cisco IOS: MPLS LDP Session Protection](https://www.cisco.com/en/US/docs/ios-xml/ios/mp_ldp/configuration/15-1mt/mp-ldp-sessn-prot.html): targeted adjacency alongside the link adjacency
- [FRR source ldpd/ldp.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h): 5 s Hello interval

History:

- [B. Davie, "Traceroute is real – I should know, I was there with MPLS", The Register, December 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/): the 1996 Tag Switching design, Rekhter's memo, threaded indices, and the choice of header fields
- [B. Davie, "MPLS: A solution that found a big customer problem", The Register, March 2022](https://www.theregister.com/2022/03/02/mpls_history/): why speed didn't matter in the end and VPNs did
- [RFC 1953](https://www.rfc-editor.org/rfc/rfc1953.html): Ipsilon Flow Management Protocol, May 1996; [RFC 2098](https://www.rfc-editor.org/rfc/rfc2098.html): Toshiba's Cell Switch Router, February 1997; [RFC 2105](https://www.rfc-editor.org/rfc/rfc2105.html): Cisco's Tag Switching, February 1997 (§4.1: tags follow routes, not flows)
- [IETF Datatracker: MPLS working group history](https://datatracker.ietf.org/wg/mpls/history/): proposed in January 1997, started in March 1997

## Background

**The argument.** Bruce Davie, who joined Cisco in 1995, recalls that his team was asked to find a way to combine ATM's short numbers with IP's prefixes. Early in 1996 his colleague Yakov Rekhter circulated a two-page memo on what became Tag Switching: give each IP prefix a short label, and forward on the label ([Davie, 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/)). Girish Chandranmenon and George Varghese had already published the core idea in 1995, as "threaded indices". Davie calls them the true inventors of that part.

**Several answers at once.** In May 1996 the startup Ipsilon published a protocol that lets a node tell its neighbor to put a label on one particular IP flow ([RFC 1953](https://www.rfc-editor.org/rfc/rfc1953.html)). Toshiba described a router with a cell switch inside ([RFC 2098](https://www.rfc-editor.org/rfc/rfc2098.html)), and Cisco described Tag Switching ([RFC 2105](https://www.rfc-editor.org/rfc/rfc2105.html)), both in February 1997.

**One standard.** The Internet Engineering Task Force (IETF) started its MPLS working group in March 1997 ([IETF Datatracker](https://datatracker.ietf.org/wg/mpls/history/)). Its charter pointed out that no label switching scheme was yet built on standard technology, and it listed four hopes: routing that scales better, more flexible services, more performance, and simpler integration of routers with cell switches ([charter, April 1997](https://ietf.org/proceedings/38/97apr-final/xrtftr90.htm)). The architecture, by Eric Rosen, Arun Viswanathan and Ross Callon, and the first LDP specification both came out in January 2001 ([RFC 3031](https://www.rfc-editor.org/rfc/rfc3031.html), [RFC 3036](https://www.rfc-editor.org/rfc/rfc3036.html)).

**The Traffic Class bits.** The three priority bits have had three names. Early drafts called the field Class of Service. Nobody could agree on its exact use in time, so RFC 3032 shipped it as "experimental". Others then took that as an invitation to use the bits for their own purposes, and in 2009 the field was renamed Traffic Class to end the confusion ([RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)). That is why older command output and capture tools still say EXP.

**LDP.** Loa Andersson, Paul Doolan, Nancy Feldman, Andre Fredette and Bob Thomas wrote the first version, RFC 3036, published in January 2001. The current one, RFC 5036, obsoleted it in October 2007 ([RFC 5037 §1](https://www.rfc-editor.org/rfc/rfc5037.html#section-1)).

## Summary

- A label stack entry is 32 bits: a 20-bit label, 3 Traffic Class bits, a bottom-of-stack bit and a
  Time to Live. It sits between the link-layer header and the IP header, so it needs nothing from the link.
- Labels 0 to 15 are reserved. Label 0 is IPv4 explicit null, 2 is IPv6 explicit null, and 3 is implicit
  null, which is only advertised and never sent.
- The receiving router chooses each label, so labels travel from the egress towards the ingress while
  packets travel the other way.
- LDP finds neighbors with UDP Hellos and then opens one TCP session. The router with the higher
  transport address opens the connection.
- The LIB keeps every binding heard. The LFIB uses only the one from the next hop that the interior
  routing protocol chose.
- FRR advertises labels without being asked, keeps the spare ones, and by default doesn't wait for a
  downstream label. Ordered control waits, so a broken path is reported back instead of hidden.
- Penultimate hop popping saves the egress a lookup but drops the Traffic Class bits one hop early.
  Explicit null keeps them.
- When the interior routing protocol uses a link before LDP is ready, VPN traffic is silently lost.
  LDP–IGP synchronization raises the link's metric until the labels have arrived.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Shim header | The label stack entries between the link-layer header and the IP header | The MPLS shim header on the wire |
| Forwarding Equivalence Class (FEC) | A set of packets that follow the same path, typically one IP prefix | Roles, actions, and the three forwarding tables |
| Downstream assignment | The router nearer the destination chooses the label and tells the router behind it | Roles, actions, and the three forwarding tables |
| Label Information Base (LIB) | Every local label, plus every binding learned from every LDP neighbor | Roles, actions, and the three forwarding tables |
| Label Forwarding Information Base (LFIB) | The active entries that map an incoming label to an action and a next hop | Roles, actions, and the three forwarding tables |
| Transport address | The address a router wants to use for its LDP TCP session, usually its loopback | Phase 1: Basic Discovery over UDP port 646 |
| Active role | Taken by the router with the higher transport address, which opens the TCP connection | Phase 2: Active/Passive TCP session and the 5-state machine |
| Liberal retention | Keeping bindings from peers that aren't the current next hop, ready for a route change | LDP distribution, retention, and control modes |
| Ordered control | Advertising a label only as the egress, or once the next hop has given one | LDP distribution, retention, and control modes |
| Penultimate Hop Popping (PHP) | The router before the egress pops the top label because the egress asked it to | Penultimate Hop Popping versus Explicit Null |
| Explicit null | A reserved label sent on the last hop, so the Traffic Class bits reach the egress | Penultimate Hop Popping versus Explicit Null |
| LDP–IGP synchronization | Keeping a link at the maximum usable metric until LDP is ready on it | What goes wrong: LDP–IGP desynchronization |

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

   Implicit Null (Label `3`) never appears on the wire: the penultimate router pops the label and sends plain IP (or the inner VPN label). Explicit Null (Label `0`) is sent on the wire as a 4-byte MPLS header, so the 3-bit Traffic Class (QoS) field reaches the egress PE intact. The DiffServ Pipe model needs that (it "operates only without PHP", RFC 3270 §2.6). The Short-Pipe model queues on the inner DSCP and works with PHP.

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
