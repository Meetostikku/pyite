# Layer 2 VPNs over MPLS: pseudowires, VPLS and EVPN

Every Virtual Private Network (VPN) in the labs so far was a Layer 3 Virtual Private Network (L3VPN): the provider's routers took part in the customer's routing, learned the customer's prefixes and forwarded Internet Protocol (IP) packets. Some customers don't want that. A bank may want its two data centres on one Ethernet segment so that a cluster can fail over without changing addresses; an operator may want to hand a mobile tower's traffic, untouched, to a site 300 kilometres away. They want the provider to behave like a very long **Ethernet cable** or a very large **Ethernet switch**, and to keep out of their routing. That is a Layer 2 Virtual Private Network (L2VPN), and a Multiprotocol Label Switching (MPLS) core carries it with the same label tricks as before.

There are three generations, each one built on the last. The edge routers signal them with the Label Distribution Protocol (LDP) or the Border Gateway Protocol (BGP):

| Service | Behaves like | Standard | How the edge learns where to send frames |
|---|---|---|---|
| Virtual Private Wire Service (VPWS) | a cable between two ports | RFC 4447 / RFC 8077 (LDP signalling) | no learning: one port, one far end |
| Virtual Private LAN Service (VPLS) | a switch with many ports | RFC 4762 (LDP), RFC 4761 (BGP) | MAC learning from data frames, like a switch |
| Ethernet VPN (EVPN) | a switch whose MAC table is shared over BGP | RFC 7432, and RFC 8214 for point-to-point service | MAC addresses advertised in BGP |

(RFC is Request for Comments, the Internet Engineering Task Force's numbered standards; MAC is the Media Access Control address of an Ethernet interface.)

## Pseudowires: an Ethernet cable made of labels

A **pseudowire** (PW) carries every frame that enters one Provider Edge (PE) port, called an **attachment circuit**, to one port on another PE, and out again unchanged. Unlike an L3VPN, the PE doesn't look at the frame's IP header at all: it takes the whole Ethernet frame, minus its preamble and Frame Check Sequence (FCS), and puts labels in front.

Two labels, as in an L3VPN:

- The **PW label** at the bottom tells the egress PE which attachment circuit the frame belongs to, the way a VPN label tells it which Virtual Routing and Forwarding (VRF) instance.
- The **transport label** on top is the ordinary Label Distribution Protocol (LDP) label for the egress PE's loopback. The core switches it as usual and never sees Ethernet underneath.

The PW label is chosen by the egress PE and has to reach the ingress PE. The PEs aren't neighbors, so they open a **targeted LDP session** between their loopbacks, the same mechanism Remote Loop-Free Alternate (LFA) used in the `mpls-isis-rlfa` labs, and exchange a Label Mapping for the PW Forwarding Equivalence Class (FEC). The PW is identified by a **PW ID** both sides agree on (FEC 128 in RFC 8077), and each side also sends the Maximum Transmission Unit (MTU) of its attachment circuit: if the two don't match, the PW stays down.

```show
title: "Bringing up a pseudowire between pe1 and pe2"
text: The control plane. Both PEs are configured with the same PW ID, 100, for their attachment circuits.
simplifies: One core router, label values chosen for the example; LDP's own session setup is shortened to one step.
stage:
  nodes:
    ce1: {at: [40, 120], kind: router, label: "site A"}
    pe1: {at: [220, 120], kind: router, label: "pe1 10.255.0.1"}
    p1: {at: [420, 120], kind: router, label: "p1"}
    pe2: {at: [620, 120], kind: router, label: "pe2 10.255.0.2"}
    ce2: {at: [800, 120], kind: router, label: "site B"}
  links: [ce1-pe1, pe1-p1, p1-pe2, pe2-ce2]
start:
  ports:
    pe1:ce1: {text: "AC · PW 100", tone: info}
    pe2:ce2: {text: "AC · PW 100", tone: info}
tables:
  "pseudowire 100":
    columns: [PE, local label, remote label, status]
    rows:
      - [pe1, "—", "—", down]
      - [pe2, "—", "—", down]
simulate:
  - caption: pe1 and pe2 open a targeted LDP session between their loopbacks, through p1, which only forwards the IP packets.
    send:
      - {path: [pe1, p1, pe2], label: "targeted LDP", color: "#1c7ed6", pdu: {proto: LDP targeted Hello, source address: 10.255.0.1, destination: 10.255.0.2, port: UDP 646}}
  - caption: pe2 picks label 2002 for PW 100 and sends a Label Mapping for the PW FEC, with its attachment circuit's MTU 1500.
    send:
      - {path: [pe2, p1, pe1], label: "PW 100 → label 2002, MTU 1500", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: "PW ID 100 (FEC 128)", label: 2002, interface MTU: 1500, PW type: Ethernet}, tag: [FEC, label, interface MTU]}
    tables: {"pseudowire 100": {set: [[pe1, "—", "2002", down]]}}
  - caption: pe1 does the same the other way, with label 1001. Both see the same PW ID and MTU, so the PW comes up in both directions.
    send:
      - {path: [pe1, p1, pe2], label: "PW 100 → label 1001, MTU 1500", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: "PW ID 100 (FEC 128)", label: 1001, interface MTU: 1500, PW type: Ethernet}, tag: [FEC, label, interface MTU]}
    tables: {"pseudowire 100": {set: [[pe1, "1001", "2002", up], [pe2, "2002", "1001", up]]}}
```

```show
title: "An Ethernet frame across the pseudowire"
text: The data plane. The frame from site A arrives at site B bit for bit, with its own MAC addresses and VLAN tag.
simplifies: The control word and the outer Ethernet headers on each link are not shown.
stage:
  nodes:
    ce1: {at: [40, 120], kind: router, label: "site A"}
    pe1: {at: [220, 120], kind: router, label: "pe1"}
    p1: {at: [420, 120], kind: router, label: "p1"}
    pe2: {at: [620, 120], kind: router, label: "pe2"}
    ce2: {at: [800, 120], kind: router, label: "site B"}
  links: [ce1-pe1, pe1-p1, p1-pe2, pe2-ce2]
simulate:
  - caption: Site A sends an Ethernet frame, whatever is in it (IPv4, IPv6, even a spanning tree frame). pe1 receives it on the attachment circuit and does no lookup on it.
    send:
      - {from: ce1, to: pe1, label: "Ethernet frame", color: "#e8590c"}
  - caption: pe1 pushes pe2's PW label 2002, then LDP's transport label 30 for pe2's loopback on top.
    send:
      - {from: pe1, to: p1, label: "[30|2002] frame", color: "#e8590c", pdu: {proto: MPLS + PW, transport label: 30, PW label: "2002, S=1", control word: "0000 + seq", payload: customer frame}, tag: [transport label, PW label]}
  - caption: p1 is the penultimate hop to pe2 and pops the transport label. It never knew it was carrying Ethernet.
    send:
      - {from: p1, to: pe2, label: "[2002] frame", color: "#e8590c", pdu: {proto: MPLS + PW, PW label: "2002, S=1", popped: "30 (PHP at p1)", payload: customer frame}, new: [popped]}
  - caption: pe2 looks up 2002, finds the attachment circuit for PW 100, pops the label and sends the original frame out to site B.
    send:
      - {from: pe2, to: ce2, label: "Ethernet frame", color: "#e8590c"}
```

```figure
type: stack
title: "A customer Ethernet frame on the pseudowire, hop by hop"
layers:
  - {name: "Link Ethernet", bytes: 14, about: "The core link's own Ethernet header, rewritten at every hop"}
  - {name: "Transport label", bytes: 4}
  - {name: "PW label", bytes: 4}
  - {name: "Control word", bytes: 4, about: "Optional 4 bytes (RFC 4385) that keep core routers from mistaking the frame for an IP packet"}
  - {name: "Customer frame", bytes: var, note: "the whole frame from site A", about: "Customer MAC header and payload, without preamble or FCS"}
hops:
  - {at: "site A → pe1", values: {"Customer frame": "from site A"}, drop: ["Link Ethernet", "Transport label", "PW label", "Control word"]}
  - {at: "pe1 → p1", values: {"Link Ethernet": "pe1 → p1", "Transport label": "30", "PW label": "2002", "Control word": "seq 0", "Customer frame": "unchanged"}}
  - {at: "p1 → pe2", values: {"Link Ethernet": "p1 → pe2", "PW label": "2002", "Control word": "seq 0", "Customer frame": "unchanged"}, drop: ["Transport label"]}
  - {at: "pe2 → site B", values: {"Customer frame": "unchanged"}, drop: ["Link Ethernet", "Transport label", "PW label", "Control word"]}
```

The **control word** deserves a sentence. Some core routers balance load by peeking under the labels: if the first 4 bits after the bottom label are 4, they assume an IPv4 packet and hash on its addresses. A customer frame whose destination MAC address starts with the digit 4 would be misread, and frames of one flow could be spread over several paths and arrive out of order. The control word starts with four zero bits, so nothing mistakes it for IP (and IPv6 packets, which start with the digit 6, are safe from the same confusion).

```figure
type: header
title: The preferred pseudowire control word
note: "Layout from RFC 4385 §3."
fields:
  - {name: First nibble, short: "0", bits: 4, value: "0000", highlight: true, about: "Always zero: an IPv4 packet starts with 4 and an IPv6 packet with 6, so nothing mistakes this for IP"}
  - {name: Flags, bits: 4, about: "Per-payload signalling, defined by each pseudowire type"}
  - {name: Fragmentation, short: FRG, bits: 2, about: "Used when a pseudowire payload is fragmented"}
  - {name: Length, bits: 6, about: "Set only when the payload is under 64 bytes, so the egress PE can strip Ethernet padding added in the core; otherwise 0"}
  - {name: Sequence Number, bits: 16, about: "Lets the egress PE detect frames lost or out of order (RFC 4385 §4)"}
```

The **Length** field solves a small, real problem: Ethernet pads any frame shorter than its
64-byte minimum, so a tiny pseudowire packet can arrive at the egress PE with padding the ingress PE
never sent. With the length in the control word, the egress PE knows where the customer's frame
really ends. The **Sequence Number** lets it detect frames that were lost or arrived out of order.

<details class="deeper"><summary>Going deeper: the Ethernet pseudowire encapsulation</summary>

RFC 4448 defines how Ethernet rides a pseudowire. On an Ethernet PW, one frame on the core looks like this, outermost first:

| Part | Size | Content |
|---|---|---|
| Core Ethernet header | 14 bytes | the core link's own MAC addresses, EtherType `0x8847` |
| Transport label | 4 bytes | LDP label to the egress PE (absent after penultimate hop popping) |
| PW label | 4 bytes | chosen by the egress PE; S bit = 1 |
| Control word (optional) | 4 bytes | `0000`, flags, a length field, a 16-bit sequence number (RFC 4385) |
| Customer frame | 14 bytes + payload | the customer's own MACs, any Virtual LAN (VLAN) tags, and payload, without the Frame Check Sequence |

So a full 1,500-byte customer frame (1,514 bytes with its header) needs at least 1,514 + 8 + 4 = 1,526 bytes of MTU on the core, more with extra labels. RFC 4448 also defines two modes: **raw mode**, where the customer's VLAN tag is just part of the payload, and **tagged mode**, where the PW must carry a service-delimiting tag. Both ends must agree, and they signal the PW type in the FEC (RFC 4446 lists `0x0005` Ethernet, used for raw mode, and `0x0004` Ethernet Tagged Mode).

</details>

```quiz
question: "What does the PW label tell the egress PE?"
choices:
  - text: "Which MAC address the frame is for"
    why: "A pseudowire does no MAC lookup at all; it carries every frame from one port to one port."
  - text: "Which attachment circuit to send the frame out of"
    correct: true
    why: "The egress PE chose the label for one pseudowire, and each pseudowire ends on one attachment circuit."
  - text: "Which path through the core to take"
    why: "The path is the transport label's job, and the core only ever reads that one."
```

```quiz
question: "Two PEs are configured with the same PW ID, but one attachment circuit has MTU 1500 and the other 9000. What happens?"
choices:
  - text: "The PW comes up and large frames are fragmented"
    why: "Ethernet frames can't be fragmented by a PW. LDP compares the MTUs when signalling instead."
  - text: "The PW stays down because the MTUs signalled in LDP don't match"
    correct: true
    why: "RFC 8077 has each PE advertise its attachment circuit MTU; a mismatch keeps the PW from coming up."
  - text: "The PW comes up with the smaller MTU on both sides"
    why: "There is no negotiation; the values must match, and many vendors offer a knob to ignore the check."
```

### What the Label Mapping carries, and how a pseudowire reports a fault

The PW label travels in an ordinary LDP Label Mapping message. What makes it a pseudowire is the
Forwarding Equivalence Class (FEC) element in it: instead of a prefix, it names the pseudowire. The
**PWid FEC element**, type `0x80` (the "FEC 128" above), has this layout (RFC 8077 §6.1):

```figure
type: header
title: "PWid FEC element (type 0x80) for PW ID 100, Ethernet, control word on"
note: "Layout from RFC 8077 §6.1; the PW type value from RFC 4446 §3.2. Values are an example."
fields:
  - {name: FEC type, bits: 8, value: "0x80", about: "PWid FEC element"}
  - {name: C, bits: 1, value: 1, highlight: true, about: "Control word: 1 means this PE will send and expects the control word"}
  - {name: PW type, bits: 15, value: "0x0005", about: "Ethernet (raw mode); 0x0004 is Ethernet tagged mode"}
  - {name: PW info length, bits: 8, about: "Bytes of PW ID plus interface parameters"}
  - {name: Group ID, bits: 32, about: "A grouping, typically per port, so one message can withdraw or report all of a port's pseudowires"}
  - {name: PW ID, bits: 32, value: 100, highlight: true, about: "Non-zero; must be the same, with the same PW type, at both ends"}
  - {name: Interface parameters, bits: 32, about: "Sub-TLVs, for example the attachment circuit's MTU; variable length"}
```

Each PE sends its own Label Mapping, so a pseudowire is really **two one-way label switched paths**,
one in each direction. A PE binds the label it received and the label it sent into one pseudowire
when both carry the same PW ID and the same PW type (RFC 8077 §6.1). The interface parameters are
part of the FEC, and LDP can't change a FEC once it is advertised, so they can only carry what never
changes during the pseudowire's life, such as the MTU.

That rules out using them for status, so how does `pe1` learn that `pe2`'s customer port went down?
RFC 8077 §6.3 makes PEs send their Label Mappings as soon as the pseudowire is configured, whatever
the attachment circuit's state, and keep the label in place. A fault is reported with an LDP
**Notification** message carrying a **PW Status TLV** (a Type-Length-Value element) (type `0x096A`): a 4-byte bit field in which
each bit is one kind of fault, so several can be signalled at once. Clearing a bit in a later
Notification clears that fault (RFC 8077 §6.3.2). The older method, withdrawing the label when the
port goes down, is still allowed as a legacy option; either way, a pseudowire without both labels is
down.

```show
title: A pseudowire reports a failed customer port
text: Step through pe2's customer port failing and recovering while the targeted LDP session stays up.
simplifies: One pseudowire; the status bits are named rather than drawn as a 32-bit field.
stage:
  nodes:
    siteA: {at: [40, 140], kind: host, label: site A}
    pe1: {at: [240, 140], kind: router, label: "pe1 10.255.0.1"}
    p1: {at: [460, 140], kind: router, label: p1}
    pe2: {at: [680, 140], kind: router, label: "pe2 10.255.0.2"}
    siteB: {at: [880, 140], kind: host, label: site B}
  links: [siteA-pe1, pe1-p1, p1-pe2, pe2-siteB]
tables:
  "pe1: pseudowire 100":
    columns: [labels, far end status, state]
    rows: [["out 2002, in 1001", "no fault", up]]
simulate:
  - caption: The pseudowire is up. Both Label Mappings are in place and frames flow in both directions.
    send:
      - {path: [siteA, pe1, p1, pe2, siteB], label: frame, color: "#2b8a3e"}
  - caption: Site B's link to pe2 fails. pe2 keeps its label and sends pe1 an LDP Notification with a PW Status TLV whose bits say the attachment circuit is down.
    send:
      - {path: [pe2, p1, pe1], label: "Notification: PW Status", color: "#e8590c", pdu: {proto: LDP Notification, TLV: "PW Status 0x096A", PW ID: "100", status: attachment circuit fault}}
    tables: {"pe1: pseudowire 100": {set: [["out 2002, in 1001", attachment circuit fault, down]]}}
    ports: {pe2:siteB: {text: link down, tone: warn}}
  - caption: Site B's link comes back. pe2 sends another Notification with the bit cleared. No label was withdrawn, so nothing is re-signalled and the pseudowire is up again at once.
    send:
      - {path: [pe2, p1, pe1], label: "Notification: cleared", color: "#2b8a3e", pdu: {proto: LDP Notification, TLV: "PW Status 0x096A", PW ID: "100", status: no fault}}
    tables: {"pe1: pseudowire 100": {set: [["out 2002, in 1001", "no fault", up]]}}
```

```quiz
question: "pe2's customer port fails. How does an RFC 8077 pseudowire tell pe1?"
choices:
  - text: "pe2 keeps its PW label in place and sends an LDP Notification with a PW Status TLV whose bits name the fault"
    correct: true
    why: "Labels stay advertised for as long as the pseudowire is configured; status travels separately (RFC 8077 §6.3)."
  - text: "pe2 changes the MTU in the FEC's interface parameters"
    why: "The interface parameters are part of the FEC and can't change once advertised."
  - text: "pe2 tears down the targeted LDP session"
    why: "That would drop every pseudowire between the two PEs, not just this one."
```

## VPLS: many pseudowires make a switch

VPWS joins exactly two ports. A customer with ten sites who wants them all on one Ethernet segment needs a **switch**, and VPLS builds one out of pseudowires. Each PE that has a site in the VPLS instance runs a **virtual switch** for it, a bridge with its local attachment circuits and a pseudowire to **every other PE** in the instance, a full mesh. The virtual switch then does what any Ethernet switch does:

- **Learning.** A frame arriving on a pseudowire from `pe2` teaches the virtual switch that its source MAC address lives behind `pe2`.
- **Forwarding.** A frame for a known MAC goes on one pseudowire, or one attachment circuit, only.
- **Flooding.** A broadcast, or a frame for an unknown MAC, is copied to every pseudowire and every local port.

A switch made of a full mesh would loop at once, so VPLS adds one rule, **split horizon**: a frame that arrived on a pseudowire is never sent on to another pseudowire. Every PE already has its own pseudowire to every other PE, so the copy it received directly is the only copy it needs. No spanning tree is needed in the core.

```show
title: "VPLS flooding, split horizon and MAC learning"
text: Three PEs in one VPLS instance, a full mesh of pseudowires. Site A sends the first frame to site C, whose MAC address nobody knows yet.
simplifies: Pseudowires drawn as direct links between PEs; the core routers under them are left out.
stage:
  nodes:
    ceA: {at: [40, 60], kind: host, label: "site A, MAC a"}
    pe1: {at: [220, 60], kind: router, label: "pe1"}
    pe2: {at: [600, 60], kind: router, label: "pe2"}
    ceB: {at: [780, 60], kind: host, label: "site B, MAC b"}
    pe3: {at: [410, 250], kind: router, label: "pe3"}
    ceC: {at: [410, 400], kind: host, label: "site C, MAC c"}
  links:
    - ceA-pe1
    - {pe1-pe2: PW}
    - {pe1-pe3: PW}
    - {pe2-pe3: PW}
    - pe2-ceB
    - pe3-ceC
tables:
  "MAC tables":
    columns: [PE, MAC a, MAC c]
    rows:
      - [pe1, "—", "—"]
      - [pe2, "—", "—"]
      - [pe3, "—", "—"]
simulate:
  - caption: Site A sends a frame for MAC c. pe1 learns that MAC a is on its local port, and doesn't know MAC c, so it floods the frame on every pseudowire.
    send:
      - {from: ceA, to: pe1, label: "a → c", color: "#e8590c"}
      - {from: pe1, to: pe2, label: "a → c", color: "#e8590c", pdu: {proto: VPLS frame, source MAC: a, destination MAC: "c (unknown)", action: flood}}
      - {from: pe1, to: pe3, label: "a → c", color: "#e8590c"}
    tables: {"MAC tables": {set: [[pe1, "local", "—"]]}}
  - caption: pe2 and pe3 learn that MAC a is behind pe1. They flood the frame to their local sites, but split horizon stops them sending it on to each other's pseudowire.
    send:
      - {from: pe2, to: ceB, label: "a → c", color: "#e8590c"}
      - {from: pe3, to: ceC, label: "a → c", color: "#e8590c"}
      - {from: pe2, to: pe3, label: "a → c", color: "#c92a2a", drop: "split horizon", pdu: {proto: VPLS frame, source MAC: a, destination MAC: c, arrived on: PW from pe1}}
    tables: {"MAC tables": {set: [[pe2, "PW to pe1", "—"], [pe3, "PW to pe1", "—"]]}}
  - caption: Site C answers. pe3 learns MAC c is local and already knows MAC a is behind pe1, so the reply goes on one pseudowire only.
    send:
      - {from: ceC, to: pe3, label: "c → a", color: "#c2255c"}
      - {from: pe3, to: pe1, label: "c → a", color: "#c2255c", pdu: {proto: VPLS frame, source MAC: c, destination MAC: "a (known: pe1)", action: one pseudowire}}
      - {from: pe1, to: ceA, label: "c → a", color: "#c2255c"}
    tables: {"MAC tables": {set: [[pe3, "PW to pe1", "local"], [pe1, "local", "PW to pe3"]]}}
```

The full mesh is VPLS's weakness. With N PEs there are N × (N − 1) / 2 pseudowires, and each PE has to copy every broadcast once per pseudowire: with 100 PEs that is 99 copies of every Address Resolution Protocol (ARP) request, sent by the ingress PE alone. Hierarchical VPLS (H-VPLS) adds a spoke layer to cut the mesh, and BGP-signalled VPLS (RFC 4761) at least finds the members automatically. Neither fixes the deeper limits: MAC learning only happens from data, so a PE knows nothing about a MAC address until a frame from it has been flooded, and a site attached to two PEs needs extra machinery to avoid loops.

Learning from data also makes VPLS slow to forget. Picture a customer switch attached to `pe1` and,
as a backup, to `pe2`. While the `pe1` link is in use, every other PE has learned the customer's MAC
addresses behind `pe1`. When that link fails and the switch moves to `pe2`, those entries are wrong,
and frames keep going to `pe1` until the entries age out of the PEs' MAC tables. RFC
4762 §6.2 lets a PE speed that up: it sends an LDP **Address Withdraw** message carrying a **MAC
List TLV**, the MAC addresses to forget, to every other PE in the instance. When the list would be
long, a withdraw with an *empty* list is allowed instead, and means "flush what you learned from
me". The next frame for each address is flooded, answered, and learned again in the right place.

```quiz
question: "Why does VPLS need split horizon on pseudowires?"
choices:
  - text: "To stop a frame looping around the full mesh, since every PE already sends to every other PE directly"
    correct: true
    why: "The ingress PE copies the frame to every member. A PE that forwarded it on to another pseudowire would create a second copy and a loop."
  - text: "To keep MAC addresses from being learned on pseudowires"
    why: "MAC addresses are learned on pseudowires; that is how a PE knows which PE a remote MAC lives behind."
  - text: "Because the core routers can't switch labels for broadcasts"
    why: "The core switches every labelled packet the same way; broadcasts are only special at the PEs."
```

## EVPN: tell everyone the MACs in BGP

EVPN keeps the virtual switch but changes how it learns. Each PE learns its **local** MAC addresses from frames, the way a switch does, and then **advertises them in BGP** to the other PEs, as MAC/IP Advertisement routes (Route Type 2), with a label and a Route Target, exactly like VPN routes. The other PEs install them in their MAC tables before a single frame from that MAC has crossed the core. Flooding is left for real broadcasts, and a PE finds the others in the same instance from their Inclusive Multicast routes (Route Type 3), with no pseudowire mesh to configure.

Learning through BGP brings what VPLS lacks:

- **Multihoming.** A site attached to two PEs is announced as one Ethernet Segment (Route Type 4 and Type 1), with one PE elected to forward broadcasts, so there are no loops and both links can carry traffic.
- **Fast convergence.** When a link to a multihomed site fails, its PE withdraws one route for the whole segment instead of thousands of MACs.
- **ARP suppression.** A PE that has learned a MAC/IP pair can answer ARP requests itself instead of flooding them.
- **One control plane for Layer 2 and Layer 3.** The same BGP family carries IP prefixes (Route Type 5) for routing between subnets.

EVPN does not depend on MPLS: the same BGP routes can describe a Virtual Extensible LAN (VXLAN) data plane, which is what data centres use, or an MPLS one, which is what providers use. Ethernet VPN Virtual Private Wire Service (EVPN-VPWS, RFC 8214) uses EVPN's signalling to replace LDP-signalled pseudowires as well.

```show
title: "EVPN: a MAC address is advertised, not flooded"
text: The same three PEs as in the VPLS card, now with EVPN. Site C's MAC is learned locally once and told to everyone in BGP.
simplifies: The route reflector and the core routers are left out; one label shown per route.
stage:
  nodes:
    ceA: {at: [40, 60], kind: host, label: "site A, MAC a"}
    pe1: {at: [220, 60], kind: router, label: "pe1"}
    pe2: {at: [600, 60], kind: router, label: "pe2"}
    ceB: {at: [780, 60], kind: host, label: "site B, MAC b"}
    pe3: {at: [410, 250], kind: router, label: "pe3"}
    ceC: {at: [410, 400], kind: host, label: "site C, MAC c"}
  links: [ceA-pe1, pe1-pe2, pe1-pe3, pe2-pe3, pe2-ceB, pe3-ceC]
tables:
  "MAC tables (MAC c)":
    columns: [PE, MAC c]
    rows:
      - [pe1, "—"]
      - [pe2, "—"]
      - [pe3, "—"]
simulate:
  - caption: Site C sends any frame, a gratuitous ARP for example. pe3 learns MAC c on its local port.
    send:
      - {from: ceC, to: pe3, label: "from c", color: "#e8590c"}
    tables: {"MAC tables (MAC c)": {set: [[pe3, local]]}}
  - caption: pe3 advertises a Route Type 2 for MAC c, with its label and the instance's Route Target, to the other PEs in BGP.
    send:
      - {from: pe3, to: pe1, label: "RT-2 MAC c, label 77", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), route type: "2 (MAC/IP)", MAC: c, label: 77, next hop: pe3}, tag: [route type, MAC, label]}
      - {from: pe3, to: pe2, label: "RT-2 MAC c, label 77", color: "#1c7ed6"}
    tables: {"MAC tables (MAC c)": {set: [[pe1, "pe3, label 77"], [pe2, "pe3, label 77"]]}}
  - caption: Site A's first frame for MAC c goes straight to pe3 on one path. Nothing is flooded, because pe1 already knows where MAC c lives.
    send:
      - {from: ceA, to: pe1, label: "a → c", color: "#e8590c"}
      - {from: pe1, to: pe3, label: "[77] a → c", color: "#e8590c", pdu: {proto: MPLS + Ethernet, label: "77, S=1", source MAC: a, destination MAC: c}}
      - {from: pe3, to: ceC, label: "a → c", color: "#e8590c"}
```

```quiz
question: "What is the main difference between how VPLS and EVPN learn remote MAC addresses?"
choices:
  - text: "VPLS learns them from frames arriving on pseudowires; EVPN receives them in BGP routes"
    correct: true
    why: "VPLS is data-plane learning, like a switch. EVPN advertises locally learned MACs as Route Type 2, so remote PEs know them before traffic flows."
  - text: "VPLS doesn't learn remote MACs at all and floods everything"
    why: "VPLS learns from data, like any switch; it only floods unknown and broadcast frames."
  - text: "EVPN only works with VXLAN, and VPLS only with MPLS"
    why: "EVPN runs over MPLS or VXLAN. VPLS is the MPLS-only one."
```

### Inside a MAC/IP Advertisement route

A Route Type 2 is a BGP route like any VPN route, only its "prefix" is a MAC address, optionally
with the IP address that goes with it (RFC 7432 §7.2):

```figure
type: header
title: "EVPN Route Type 2 NLRI: host 00:00:5e:00:53:01 with 192.168.10.11"
note: "Layout from RFC 7432 §7.2; field widths in bits, values an example."
fields:
  - {name: Route Distinguisher, short: RD, bits: 64, about: "Makes the route unique per PE and instance, as in an L3VPN"}
  - {name: Ethernet Segment Identifier, short: ESI, bits: 80, value: 0, about: "Which Ethernet Segment the MAC is behind; 0 for a single-homed site"}
  - {name: Ethernet Tag ID, bits: 32, value: 0, about: "Identifies the broadcast domain (for example a VLAN) inside the instance"}
  - {name: MAC Address Length, bits: 8, value: 48, about: "In bits"}
  - {name: MAC Address, bits: 48, value: "00:00:5e:00:53:01", highlight: true}
  - {name: IP Address Length, bits: 8, value: 32, about: "0, 32 or 128 bits"}
  - {name: IP Address, bits: 32, value: 192.168.10.11, about: "Optional: lets other PEs answer ARP for this host"}
  - {name: MPLS Label1, bits: 24, highlight: true, about: "The label other PEs push to send frames to this MAC: the EVPN counterpart of the PW label"}
```

Only the Ethernet Tag ID, the two lengths and the two addresses are the route's key. The Ethernet Segment Identifier (ESI) and the
labels are attributes, so a new label or a new segment for the same MAC is an update to one route,
not a second route (RFC 7432 §7.2). An optional second label, MPLS Label2, may follow
Label1.

### When a MAC address moves

Hosts move: a virtual machine migrates, or a laptop is plugged in at another site. After the move,
the new PE learns the MAC locally and advertises it, while the old PE's advertisement is still in
BGP. Which one is right? RFC 7432 §15 answers with a **sequence number** in a **MAC Mobility extended
community** attached to the route:

- A MAC advertised for the first time carries no MAC Mobility community, which counts as sequence 0.
- A PE that learns locally a MAC it had received from another PE advertises it with a sequence
  number one higher than the one it received. (For a multihomed site, only a route from a
  *different* Ethernet Segment counts as a move, so the two PEs of one site don't trigger it.)
- A PE that receives a route for its own MAC with a higher sequence number and a different segment
  withdraws its own advertisement.
- If two PEs advertise the same sequence number for different segments, every PE picks the route
  from the PE with the lowest IP address.

Two hosts misconfigured with the same MAC would make the number climb forever, each PE "winning"
in turn. So a PE that sees a move starts a timer, M seconds long, and if it counts N moves before
it expires it declares a **duplicate MAC**: it alerts the operator and stops sending and processing
routes for that MAC. The defaults are N = 5 moves in M = 180 seconds, and both must be configurable
(RFC 7432 §15.1).

```show
title: "A virtual machine moves from pe1 to pe3: MAC mobility"
text: Step through the MAC/IP routes for one virtual machine before and after it moves.
simplifies: One EVPN instance; both sites are single-homed (ESI 0); labels and route reflectors left out.
stage:
  nodes:
    vm1: {at: [40, 60], kind: host, label: "vm 00:00:5e:00:53:01"}
    pe1: {at: [250, 60], kind: router, label: pe1}
    pe2: {at: [470, 160], kind: router, label: pe2}
    pe3: {at: [250, 260], kind: router, label: pe3}
    vm2: {at: [40, 260], kind: host, label: "vm, after the move"}
  links: [vm1-pe1, pe1-pe2, pe2-pe3, pe1-pe3, vm2-pe3]
tables:
  "pe2: MAC 00:00:5e:00:53:01":
    columns: [via, sequence, best]
    rows: []
simulate:
  - caption: pe1 learns the virtual machine's MAC from a frame and advertises a Route Type 2 with no MAC Mobility community, sequence 0.
    send:
      - {path: [pe1, pe2], label: "RT-2, seq 0", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), route: "Type 2", MAC: "00:00:5e:00:53:01", MAC Mobility: none (0)}}
    tables: {"pe2: MAC 00:00:5e:00:53:01": {set: [[pe1, "0", "yes"]]}}
  - caption: The virtual machine migrates behind pe3. pe3 learns its MAC locally, sees it already has a route for it from pe1, and advertises it with sequence 1.
    send:
      - {path: [pe3, pe2], label: "RT-2, seq 1", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), route: "Type 2", MAC: "00:00:5e:00:53:01", MAC Mobility: "sequence 1"}, new: [MAC Mobility]}
      - {path: [pe3, pe1], label: "RT-2, seq 1", color: "#2b8a3e", at: 0.2}
    tables: {"pe2: MAC 00:00:5e:00:53:01": {set: [[pe1, "0", "no"], [pe3, "1", "yes"]]}}
  - caption: pe1 receives a route for its MAC with a higher sequence number, so it withdraws its own. Every PE now sends the virtual machine's frames to pe3.
    send:
      - {path: [pe1, pe2], label: "withdraw RT-2", color: "#868e96", pdu: {proto: BGP UPDATE (EVPN), withdrawn: "Type 2 00:00:5e:00:53:01 from pe1"}}
    tables: {"pe2: MAC 00:00:5e:00:53:01": {set: [[pe3, "1", "yes"]]}}
```

```quiz
question: "pe1 advertised a MAC with no MAC Mobility community. The host moves and pe3 learns it locally. What does pe3 advertise?"
choices:
  - text: "The MAC with a MAC Mobility community, sequence 1: one more than the 0 implied by pe1's route"
    correct: true
    why: "A route with no community counts as sequence 0, and the PE that sees a move adds one (RFC 7432 §15)."
  - text: "The MAC with no community; the route with the lower IP address wins"
    why: "The lowest-address rule only breaks ties between equal sequence numbers."
  - text: "Nothing until pe1's route ages out"
    why: "That is VPLS's problem; EVPN signals the move at once."
```

## What FRR and Linux can do with this

PYITE labs run FRRouting (FRR) 10.4 on the Linux kernel 6.8. A trial on 2026-12-06 found:

- **Pseudowires and VPLS: signalling only.** FRR's LDP daemon accepts `l2vpn NAME type vpls` with pseudowire members and can signal PW labels to another PE. There is no separate VPWS type. But the Linux kernel has no pseudowire data plane: nothing can push a PW label on an Ethernet frame from a bridge port, so no frame would cross. The `l2vpn` support in FRR was written for OpenBSD's kernel, which has one.
- **EVPN: yes, over VXLAN only.** FRR's BGP is a full EVPN implementation, with Route Types 2, 3, 4 and 5, multihoming and ARP suppression, but it builds its data plane with Linux VXLAN interfaces. EVPN over an MPLS data plane is not supported.

So the MPLS forms of Layer 2 VPN are a reading here. EVPN itself is in labs, over VXLAN, in the data centre track.

```quiz
question: "Why can't these labs forward Ethernet frames over an FRR pseudowire?"
choices:
  - text: "FRR can't signal pseudowire labels"
    why: "FRR's LDP daemon can signal them; the missing piece is in the kernel."
  - text: "The Linux kernel has no pseudowire data plane to push a PW label onto an Ethernet frame"
    correct: true
    why: "Linux MPLS can label IP packets, but it has no way to take a bridged Ethernet frame, push a PW label and send it to the core."
  - text: "Containerlab links can't carry MPLS"
    why: "The L3VPN and RLFA labs send MPLS over the same links every day."
```

## Seen in a running lab

No lab in this module builds a pseudowire, but `mpls-isis-rlfa-remote-lfa` opens the session a
pseudowire would ride on: a targeted LDP session between two routers that aren't neighbours.
`r1` and `r4` sit on opposite sides of a ring:

```text
r1# show mpls ldp discovery
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.2      Link     eth1                   15
ipv4 10.255.0.4      Targeted 10.255.0.4             45
ipv4 10.255.0.6      Link     eth2                   15

r1# show mpls ldp neighbor
AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.2      OPERATIONAL 10.255.0.2      00:00:45
ipv4 10.255.0.4      OPERATIONAL 10.255.0.4      00:00:43
ipv4 10.255.0.6      OPERATIONAL 10.255.0.6      00:00:45

r1# show mpls ldp binding 192.168.2.0/24
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.2      25          imp-null         yes
ipv4 192.168.2.0/24       10.255.0.4      25          26                no
ipv4 192.168.2.0/24       10.255.0.6      25          24                no
```

The two direct neighbours are found with link Hellos on an interface (15-second hold time); `r4`
is found with Hellos sent to its loopback (`Type Targeted`, source `10.255.0.4`, 45 seconds, the
defaults RFC 5036 §3.5.2 gives for the two kinds). Once the session is `OPERATIONAL`, `r4` sends
`r1` label mappings like any neighbour: label `26` for `192.168.2.0/24`, learned across routers in
between. A pseudowire uses exactly this channel, with a PW FEC instead of a prefix FEC, so the
label `pe2` hands `pe1` is the PW label. Here the remote label is used differently, as the inner
label of a repair path:

```text
r1# show ip route 192.168.2.0/24
...
  * 10.0.1.1, via eth1, label implicit-null, weight 1, backup 0
      b 10.0.6.0, via eth2, label 22/26, weight 1
```

The backup (`b`) pushes `26`, `r4`'s label, under `22`, the label that carries the packet to `r4`:
two labels, outer to reach the far router and inner that only the far router understands, the same
shape as a pseudowire's tunnel label over PW label.

## Reference

- [RFC 5036 §3.5.2](https://www.rfc-editor.org/rfc/rfc5036#section-3.5.2): Hello hold time defaults, 15 s for link Hellos and 45 s for targeted Hellos (Seen in a running lab)
- [RFC 8077](https://www.rfc-editor.org/rfc/rfc8077): pseudowire setup with LDP, PWid FEC 128 and the MTU check (obsoletes RFC 4447)
- [RFC 4448](https://www.rfc-editor.org/rfc/rfc4448): Ethernet over MPLS encapsulation, raw and tagged modes
- [RFC 4385](https://www.rfc-editor.org/rfc/rfc4385): the pseudowire control word
- [RFC 4762](https://www.rfc-editor.org/rfc/rfc4762) and [RFC 4761](https://www.rfc-editor.org/rfc/rfc4761): VPLS with LDP and with BGP; split horizon, H-VPLS (RFC 4762 §10)
- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432): BGP MPLS-based EVPN, route types and multihoming
- [RFC 8214](https://www.rfc-editor.org/rfc/rfc8214): EVPN-VPWS
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `l2vpn` configuration
- [RFC 4446 §3.2](https://www.rfc-editor.org/rfc/rfc4446#section-3.2): pseudowire type values `0x0004` and `0x0005` (Going deeper)
- [RFC 4385 §2–4](https://www.rfc-editor.org/rfc/rfc4385#section-2): why PW packets must not start with 4 or 6, the preferred control word (Flags, FRG, Length under 64 bytes, Sequence Number) and sequencing
- [RFC 8077 §6.1](https://www.rfc-editor.org/rfc/rfc8077#section-6.1): the PWid FEC element (type 0x80, C bit, PW type, Group ID, PW ID, interface parameters); two one-way LSPs bound by PW ID and type
- [RFC 8077 §6.3](https://www.rfc-editor.org/rfc/rfc8077#section-6.3): Label Mappings sent regardless of attachment circuit state; the PW Status TLV (0x096A) in LDP Notifications; label withdraw as the legacy method
- [RFC 4762 §6.2](https://www.rfc-editor.org/rfc/rfc4762#section-6.2): MAC Address Withdrawal with the MAC List TLV, and the empty list
- [RFC 7432 §7.2](https://www.rfc-editor.org/rfc/rfc7432#section-7.2): the MAC/IP Advertisement route's fields and which of them form the route key
- [RFC 7432 §15, §15.1](https://www.rfc-editor.org/rfc/rfc7432#section-15): MAC mobility sequence numbers, the lowest-IP tie-break, duplicate MAC detection (N = 5 moves in M = 180 s)


## Check your understanding

1. A provider has 30 PEs in one VPLS instance. How many pseudowires does the full mesh need, and how many copies of one broadcast does the ingress PE send?

   <details class="deeper"><summary>Answer</summary>

   30 × 29 ÷ 2 = 435 pseudowires. The ingress PE sends 29 copies onto pseudowires, one per other
   PE, plus one on each of its other local ports in the instance. Split horizon means no other PE
   copies it onwards.

   </details>

2. A pseudowire carries a customer's spanning tree frames. Is that what the customer wants? When might it not be?

   <details class="deeper"><summary>Answer</summary>

   Usually yes: the point of a pseudowire is to behave like a cable, so the two sites' switches see
   each other and spanning tree can block a loop the customer built with a second link. It is less
   welcome when the customer wanted two independent sites: one spanning tree domain now stretches
   across the WAN, and a topology change at one site flushes MAC tables at the other.

   </details>

3. Why does EVPN multihoming need a Designated Forwarder, when an L3VPN site with two PEs doesn't?

   <details class="deeper"><summary>Answer</summary>

   Layer 2 floods. A broadcast arriving at both PEs of a multihomed site would be sent down to the
   site twice, once by each PE, and the site would see duplicates or loop them back. The Designated
   Forwarder election picks one PE to send broadcast and unknown traffic to the segment. An L3VPN
   routes, and routing never floods a packet to every port, so the problem doesn't arise.

   </details>

4. Write the label stack of a frame on an EVPN over MPLS path between two PEs one core router apart, before and after the core router. Which label plays the part of the PW label?

   <details class="deeper"><summary>Answer</summary>

   Before the core router: the transport label for the egress PE's loopback on top, then the EVPN
   label from the egress PE's route (bottom of stack), then the customer's Ethernet frame. After the
   core router, with penultimate hop popping, only the EVPN label is left. The EVPN label, learned
   from BGP rather than a targeted LDP session, plays the part of the PW label: it tells the egress
   PE which instance the frame belongs to.

   </details>

## Where you'll see this

- `mpls-isis-rlfa-remote-lfa`: a targeted LDP session between two non-adjacent routers, the same mechanism pseudowires use.
- `dc-reading-vxlan-evpn-l2` and the `dc-evpn-vxlan-l2` labs: EVPN Route Types 2 and 3 with a VXLAN data plane, MAC learning through BGP.
- `dc-reading-evpn-multihoming` and the `dc-evpn-multihoming` labs: Ethernet Segments, Designated Forwarder election and mass withdrawal.
- `mpls-l3vpn-bgp-free-core`: the transport label and BGP-signalled service label that EVPN over MPLS reuses.
