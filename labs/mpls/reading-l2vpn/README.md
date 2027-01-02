# Layer 2 VPNs over MPLS: pseudowires, VPLS and EVPN

## Introduction

**The problem.** Every Virtual Private Network (VPN) in the labs so far was a Layer 3 Virtual Private Network (L3VPN). The provider's routers took part in the customer's routing, learned the customer's prefixes and forwarded Internet Protocol (IP) packets.

Some customers don't want that. A bank may want its two data centers on one Ethernet segment, so that a cluster can fail over without changing addresses. An operator may want to hand a mobile tower's traffic, untouched, to a site 300 kilometers away. They want the provider to behave like a very long **Ethernet cable** or a very large **Ethernet switch**, and to keep out of their routing. That is a Layer 2 Virtual Private Network (L2VPN). A Multiprotocol Label Switching (MPLS) core carries it with the same label tricks as before.

There are three generations, each one built on the last. The edge routers signal them with the Label Distribution Protocol (LDP) or the Border Gateway Protocol (BGP). The table names each standard by its Request for Comments (RFC) number, and a MAC is the Media Access Control address of an Ethernet interface:

| Service | Behaves like | Standard | How the edge learns where to send frames |
|---|---|---|---|
| Virtual Private Wire Service (VPWS) | a cable between two ports | RFC 4447 / RFC 8077 (LDP signaling) | no learning: one port, one far end |
| Virtual Private LAN Service (VPLS) | a switch with many ports | RFC 4762 (LDP), RFC 4761 (BGP) | MAC learning from data frames, like a switch |
| Ethernet VPN (EVPN) | a switch whose MAC table is shared over BGP | RFC 7432, and RFC 8214 for point-to-point service | MAC addresses advertised in BGP |

**Where pseudowires came from.** RFC 3916, the requirements document, came out in September 2004, and the architecture, RFC 3985, in March 2005. The idea is older than the group's standards. In December 1999 Luca Martini and Nasser El-Aawar of Level 3 and three engineers from Cisco published a draft on carrying Frame Relay, Asynchronous Transfer Mode (ATM) and Ethernet frames over MPLS ([Martini et al., 1999](https://www.ietf.org/archive/id/draft-martini-l2circuit-trans-mpls-00.txt)). The method became known as "draft-martini". The working group's standards, RFC 4447 and its companions, later replaced it ([RFC 4906](https://www.rfc-editor.org/rfc/rfc4906.html)). Why providers wanted them at all is the first Part's opening story.

**VPLS.** In January 2007 the Internet Engineering Task Force (IETF) published RFC 4761, edited by Kireeti Kompella and Yakov Rekhter of Juniper, and RFC 4762, edited by Marc Lasserre and Vach Kompella of Alcatel-Lucent.

**EVPN.** RFC 7209, the list of requirements, came out in May 2014. Its authors came from both sides of the counter: vendors such as Cisco and Alcatel-Lucent, and users such as AT&T, Verizon and Bloomberg ([RFC 7209](https://www.rfc-editor.org/rfc/rfc7209.html)). A joint draft from Juniper, Cisco, Alcatel-Lucent and three of those users had appeared in October 2010 ([Aggarwal et al., 2010](https://www.ietf.org/archive/id/draft-raggarwa-sajassi-l2vpn-evpn-00.txt)). It became the standard, RFC 7432, in February 2015.

**Where this lesson fits.** This reading follows `mpls-reading-6pe-6vpe` in the MPLS module and compares each Layer 2 service with the L3VPN of `mpls-reading-l3vpn-architecture` and the `mpls-l3vpn` labs. EVPN comes back in the data center module, with a Virtual Extensible LAN (VXLAN) data plane: `dc-reading-vxlan-evpn-l2` and `dc-reading-evpn-multihoming`.

## Before you start

This lesson compares each Layer 2 service with what you already know from the L3VPN lessons. It assumes:

- **MPLS basics:** labels, LDP sessions between neighbors, and penultimate hop popping, where the router
  before the last one removes the top label.
- **MPLS L3VPN architecture:** PE routers, a transport label over a VPN label, and BGP routes that carry
  a Route Distinguisher and a Route Target.
- **Switching basics:** how an Ethernet switch learns MAC addresses, floods unknown frames, and uses
  spanning tree to block loops. Virtual LAN (VLAN) tags and Address Resolution Protocol (ARP) requests also appear.

## Pseudowires: an Ethernet cable made of labels

A **pseudowire** (PW) carries every frame that enters one Provider Edge (PE) port to one port on another PE, and out again unchanged. That customer-facing port is called an **attachment circuit**. Unlike an L3VPN, the PE doesn't look at the frame's IP header at all. It takes the whole Ethernet frame, including any Virtual LAN (VLAN) tag, minus its preamble and Frame Check Sequence (FCS), and puts labels in front.

### Why providers wanted pseudowires

In 2004 a provider selling several services usually ran a separate network for each: one for Frame Relay, one for Asynchronous Transfer Mode (ATM), one for Internet access. Frame Relay and ATM sold fixed virtual circuits between a customer's sites. The requirements document for pseudowires, RFC 3916, calls these parallel or "overlay" networks expensive to build and to run, and hard to plan. Providers wanted to consolidate onto one packet network. Yet they had many customers paying for the old circuits, and much legacy equipment still deployed.

Money made the problem sharper. Internet traffic was growing fastest, but it didn't earn the most. Frame Relay brought in more revenue per bit than IP, and private lines more still ([RFC 3916 §1.2.2](https://www.rfc-editor.org/rfc/rfc3916.html#section-1.2.2)). So a provider couldn't simply switch the old services off. It had to move them.

The architecture that followed, RFC 3985, chose emulation. It made one decision: **let the packet network imitate the essential attributes of the old service, such as a leased line or a Frame Relay circuit, and add only the minimum needed to emulate the wire.** To the customer's router a pseudowire looks like an unshared link of the service it bought. Ethernet is one more service to emulate, and it is the one this lesson's labs carry.

The Internet Engineering Task Force (IETF) working group that wrote these documents was called Pseudowire Emulation Edge to Edge, shortened to PWE3, a name you'll still see in RFC titles.

Emulation has a cost, and RFC 3985 is open about it. An imitation can fall short of the real circuit, and each service's document must say where ([RFC 3985 §1.1](https://www.rfc-editor.org/rfc/rfc3985.html#section-1.1)). A packet network can delay, reorder or lose frames in ways a leased line didn't. Much of the detail below, such as the control word and the status messages, helps to close that gap.

```show
title: "One network per service, or one network for all"
text: Step through a provider carrying a Frame Relay circuit and an Ethernet link, before and after pseudowires.
simplifies: "Two services and one core router; real providers ran more networks (ATM, leased lines) and many more sites. Label distribution is not shown."
stage:
  nodes:
    fr1: {at: [40, 50], label: "Frame Relay site"}
    eth1: {at: [40, 230], label: "Ethernet site"}
    pe1: {at: [230, 140], label: "pe1"}
    frn: {at: [430, 30], label: "Frame Relay network"}
    p1: {at: [430, 250], label: "p1 (MPLS)"}
    pe2: {at: [630, 140], label: "pe2"}
    fr2: {at: [820, 50], label: "Frame Relay site"}
    eth2: {at: [820, 230], label: "Ethernet site"}
  links: [fr1-pe1, eth1-pe1, pe1-frn, frn-pe2, pe1-p1, p1-pe2, pe2-fr2, pe2-eth2]
simulate:
  - caption: "Before: the Frame Relay circuit crosses the provider's Frame Relay network, while packet traffic crosses the MPLS core."
    send:
      - {path: [fr1, pe1, frn, pe2, fr2], label: "Frame Relay", color: "#e8590c"}
      - {path: [eth1, pe1, p1, pe2, eth2], label: "packets", color: "#1c7ed6"}
  - caption: "Two networks means two sets of equipment to buy, run and plan around. RFC 3916 calls that expensive in capital and in operating costs."
    ports: {pe1:frn: {text: "network 1", tone: warn}, pe1:p1: {text: "network 2", tone: warn}}
  - caption: "The PWE3 answer: carry the Frame Relay circuit across the MPLS core too, as a pseudowire. pe1 puts labels in front of each frame, and pe2 hands the frame to the far site unchanged."
    links: {pe1:frn: down, frn:pe2: down}
    send: [{path: [fr1, pe1, p1, pe2, fr2], label: "PW: Frame Relay", color: "#2b8a3e"}]
    ports: {pe1:frn: {text: "not needed", tone: muted}, pe1:p1: {text: "one core", tone: ok}}
  - caption: "In the end one packet core carries both services, and each customer's router still sees the circuit it bought. Ethernet rides the same way, as this lesson's pseudowire."
    send: [{path: [eth1, pe1, p1, pe2, eth2], label: "PW: Ethernet", color: "#2b8a3e"}]
```

Two labels, as in an L3VPN:

- The **PW label** at the bottom tells the egress PE which attachment circuit the frame belongs to, the way a VPN label tells it which Virtual Routing and Forwarding (VRF) instance.
- The **transport label** on top is the ordinary LDP label for the egress PE's loopback. The core switches it as usual and never sees Ethernet underneath.

Why not one label? A 1999 draft on carrying such frames over MPLS, older than the working group's standards, gives the reason. The transport label only gets the packet to the far PE. It doesn't say what to do with the contents, and with penultimate hop popping the far PE may never see it at all. If the contents aren't an IP packet, there must be a second label that the far PE does see ([Martini et al., 1999, §3](https://www.ietf.org/archive/id/draft-martini-l2circuit-trans-mpls-00.txt)).

The second label buys scale too. Many pseudowires share one path through the core, so the core routers keep no state for any single one ([RFC 8077 §4](https://www.rfc-editor.org/rfc/rfc8077.html#section-4)).

The egress PE chooses the PW label, and the label has to reach the ingress PE. The PEs aren't neighbors, so they open a **targeted LDP session** between their loopbacks. This is the same mechanism Remote Loop-Free Alternate (RLFA) uses in the `mpls-isis-rlfa` labs. Over it they exchange a Label Mapping for the PW Forwarding Equivalence Class (FEC).

The PW is identified by a **PW ID** both sides agree on (FEC 128 in RFC 8077; its layout comes later in this Part). Each side also sends the Maximum Transmission Unit (MTU) of its attachment circuit: the largest payload it carries, not counting encapsulation. If the two don't match, the PW must not come up ([RFC 8077 §6.4](https://www.rfc-editor.org/rfc/rfc8077.html#section-6.4)).

The RFC doesn't say why it is so strict. The lesson's own reasoning: a mismatch then shows itself at once, as a pseudowire that stays down, rather than later as large frames that vanish while small ones pass. When a new pseudowire won't come up, compare the PW ID, the PW type and the MTU at both ends first.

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

The **control word** deserves a closer look. Some core routers balance load by peeking under the labels. If the first 4 bits after the bottom label are 4, they assume an IPv4 packet and hash on its addresses. A customer frame whose destination MAC address starts with the digit 4 would be misread. Frames of one flow could then be spread over several paths and arrive out of order. The control word starts with four zero bits, so nothing mistakes it for IP. (IPv6 packets start with the digit 6, and the zero bits keep frames safe from that confusion too.)

How did routers come to guess like this? In the early days of MPLS the payload was almost always IP, and equipment makers wanted to keep spreading flows over equal paths. But a label stack has no field that says what is inside it. So vendors "have taken the liberty of guessing the payload" from those first 4 bits ([RFC 4928 §2](https://www.rfc-editor.org/rfc/rfc4928.html#section-2)). The guess works for IP and fails for any other payload whose first bits look like an IP version number, which is what pseudowires can carry.

For Ethernet the control word was optional at first, and leaving it out seemed safe. Some important equipment couldn't process it, and it was believed that no MAC address starting with 4 or 6 had been issued. Then such addresses were issued. Devices also began to use random MAC addresses for privacy, and about one in eight of those starts with a 4 or a 6. In November 2018, RFC 8469 therefore changed the advice: both PEs should support the control word, and if they do, they must use it ([RFC 8469 §1–§4](https://www.rfc-editor.org/rfc/rfc8469.html#section-1)).

The price is 4 more bytes on every frame. Without it, the RFC warns of misordered packets (RFC 8469 §1), and from the address argument above the lesson infers that only hosts with the unlucky addresses would be affected.

```figure
type: header
title: The preferred pseudowire control word
note: "Layout from RFC 4385 §3."
fields:
  - {name: First nibble, short: "0", bits: 4, value: "0000", highlight: true, about: "Always zero: an IPv4 packet starts with 4 and an IPv6 packet with 6, so nothing mistakes this for IP"}
  - {name: Flags, bits: 4, about: "Per-payload signaling, defined by each pseudowire type"}
  - {name: Fragmentation, short: FRG, bits: 2, about: "Used when a pseudowire payload is fragmented"}
  - {name: Length, bits: 6, about: "Set only when the payload is under 64 bytes, so the egress PE can strip Ethernet padding added in the core; otherwise 0"}
  - {name: Sequence Number, bits: 16, about: "Lets the egress PE detect frames lost or out of order (RFC 4385 §4)"}
```

The **Length** field solves a small, real problem. Ethernet pads any frame shorter than its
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
| Customer frame | 14 bytes + payload | the customer's own MACs, any VLAN tags, and payload, without the Frame Check Sequence |

So a full 1,500-byte customer frame (1,514 bytes with its header) needs at least 1,514 + 8 + 4 = 1,526 bytes of MTU on the core, more with extra labels.

RFC 4448 also defines two modes:

- **Raw mode:** the customer's VLAN tag is just part of the payload.
- **Tagged mode:** the PW must carry a service-delimiting tag.

Both ends must agree, and they signal the PW type in the FEC. RFC 4446 lists `0x0005` Ethernet, used for raw mode, and `0x0004` Ethernet Tagged Mode.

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
    why: "The PW never comes up, so no frame is carried. RFC 8077 says a PW whose two MTUs differ must not be enabled; fragmentation on a PW is a separate option (RFC 4623)."
  - text: "The PW stays down because the MTUs signaled in LDP don't match"
    correct: true
    why: "RFC 8077 has each PE advertise its attachment circuit MTU; a mismatch keeps the PW from coming up."
  - text: "The PW comes up with the smaller MTU on both sides"
    why: "There is no negotiation: RFC 8077 says the two values must match, or the PW must not be enabled."
```

### What the Label Mapping carries, and how a pseudowire reports a fault

The PW label travels in an ordinary LDP Label Mapping message. What makes it a pseudowire is the
FEC element in it: instead of a prefix, it names the pseudowire. The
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
part of the FEC, and LDP can't change a FEC once it is advertised. So they can only carry what never
changes during the pseudowire's life, such as the MTU.

That rules out using them for status. So how does `pe1` learn that `pe2`'s customer port went down?
RFC 8077 §6.3 makes PEs send their Label Mappings as soon as the pseudowire is configured, whatever
the attachment circuit's state, and keep the label in place. A fault is reported with an LDP
**Notification** message instead. It carries a **PW Status TLV**, a Type-Length-Value (TLV) element
of type `0x096A`. Its value is a 4-byte bit field in which each bit is one kind of fault, so several
can be signaled at once. Clearing a bit in a later Notification clears that fault (RFC 8077
§6.3.2).

The older method, withdrawing the label when the port goes down, is still allowed as a legacy
option. It can only say "gone", while the status bits say what is wrong ([RFC 8077 §6.3.2](https://www.rfc-editor.org/rfc/rfc8077.html#section-6.3.2)). There is a gain in scale too.
When a port that carries hundreds of pseudowires fails, a PE may send one status message that names only the Group ID,
and it covers them all. Either way, a pseudowire without both labels is down.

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
  - caption: Site B's link comes back. pe2 sends another Notification with the bit cleared. No label was withdrawn, so nothing is re-signaled and the pseudowire is up again at once.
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

VPWS joins exactly two ports. A customer with ten sites who wants them all on one Ethernet segment needs a **switch**, and VPLS builds one out of pseudowires. Each PE that has a site in the VPLS instance runs a **virtual switch** for it. That is a bridge with the PE's local attachment circuits, plus a pseudowire to **every other PE** in the instance: a full mesh. The virtual switch then does what any Ethernet switch does:

- **Learning.** A frame arriving on a pseudowire from `pe2` teaches the virtual switch that its source MAC address lives behind `pe2`.
- **Forwarding.** A frame for a known MAC goes on one pseudowire, or one attachment circuit, only.
- **Flooding.** A broadcast, or a frame for an unknown MAC, is copied to every pseudowire and every local port.

A switch made of a full mesh would loop at once. So VPLS adds one rule, **split horizon**: a frame that arrived on a pseudowire is never sent on to another pseudowire. Every PE already has its own pseudowire to every other PE, so the copy it received directly is the only copy it needs. No spanning tree is needed in the core.

This is a trade, and RFC 4762 explains the first half of it. With fewer pseudowires, some PEs would have to relay frames for others, and that would need a loop-breaking protocol such as spanning tree. The full mesh removes the need to relay, so one simple rule is enough ([RFC 4762 §4.4](https://www.rfc-editor.org/rfc/rfc4762.html#section-4.4)). VPLS pays with more pseudowires in order to run without spanning tree. The lesson's own consequence of the rule: the mesh must really be full. If one pseudowire is missing, the two PEs at its ends can't reach each other, because split horizon forbids any third PE to help.

### Two standards with one name

VPLS was standardized twice, as RFC 4761 and RFC 4762. Both open with a note that they do similar jobs in different ways, and that both are called "VPLS" although they are "distinct and incompatible with one another" ([RFC 4761, IESG Note](https://www.rfc-editor.org/rfc/rfc4761.html)).

They differ in how the PEs find each other and exchange labels:

- **RFC 4762 uses LDP**, the protocol pseudowires already used. A PE must accept a hand-configured list of the other PEs; automatic discovery is an addition ([RFC 4762 §5](https://www.rfc-editor.org/rfc/rfc4762.html#section-5)).
- **RFC 4761 uses BGP** for both jobs. Its authors' complaint about hand configuration is that adding one PE means changing the configuration on every other PE. With discovery in BGP, only the new PE changes ([RFC 4761 §3.1](https://www.rfc-editor.org/rfc/rfc4761.html#section-3.1)).

Neither puts MAC addresses in BGP. In both, those are still learned from the frames themselves. That is the step EVPN takes later.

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

The full mesh is VPLS's weakness. With N PEs there are N × (N − 1) / 2 pseudowires, and each PE has to copy every broadcast once per pseudowire. With 100 PEs that is 99 copies of every Address Resolution Protocol (ARP) request, sent by the ingress PE alone. RFC 4762 itself says this copying, not the signaling, is "the real detriment to large scale deployment" ([RFC 4762 §10](https://www.rfc-editor.org/rfc/rfc4762.html#section-10)).

Hierarchical VPLS (H-VPLS) adds a spoke layer to cut the mesh. BGP-signaled VPLS (RFC 4761) at least finds the members automatically. Neither fixes the deeper limits:

- MAC learning only happens from data, so a PE knows nothing about a MAC address until a frame from it has been flooded.
- A site attached to two PEs needs extra machinery to avoid loops.

Learning from data also makes VPLS slow to forget. Picture a customer switch attached to `pe1` and,
as a backup, to `pe2`. While the `pe1` link is in use, every other PE has learned the customer's MAC
addresses behind `pe1`. When that link fails and the switch moves to `pe2`, those entries are wrong,
and frames keep going to `pe1` until the entries age out of the PEs' MAC tables.

RFC 4762 §6.2 lets a PE speed that up. It sends an LDP **Address Withdraw** message to every other PE in
the instance, carrying a **MAC List TLV**: the MAC addresses to forget. When the list would be
long, a withdraw with an *empty* list is allowed instead. It means "flush every address in this
instance, except those you learned from me" ([RFC 4762 §6.2.2](https://www.rfc-editor.org/rfc/rfc4762.html#section-6.2.2)). In the lesson's own reading, that fits the PE that has just taken
over, the backup PE in this example: what the others learned from it is fresh, and anything else may be stale. The next frame for each
flushed address is flooded, answered, and learned again in the right place.

The cure has its own cost, in the lesson's own reasoning: an empty list also wipes addresses that hadn't moved, so for a moment the
instance floods traffic for healthy sites too.

A mixed network has another problem. A PE that doesn't understand the message must ignore it and keeps its stale entries until they age out
or a frame arrives from a different pseudowire, so the network recovers unevenly ([RFC 4762 §6.2.1](https://www.rfc-editor.org/rfc/rfc4762.html#section-6.2.1)).

```quiz
question: "Why does VPLS need split horizon on pseudowires?"
choices:
  - text: "To stop a frame looping around the full mesh, since every PE already sends to every other PE directly"
    correct: true
    why: "The ingress PE copies the frame to every member. A PE that forwarded it on to another pseudowire would create a second copy and a loop."
  - text: "To keep MAC addresses from being learned on pseudowires"
    why: "MAC addresses are learned on pseudowires; that is how a PE knows which PE a remote MAC lives behind."
  - text: "Because the core routers can't switch labels for broadcasts"
    why: "The core switches every labeled packet the same way; broadcasts are only special at the PEs."
```

## EVPN: tell everyone the MACs in BGP

VPLS came into wide use, and its limits became clear. RFC 7209 lists what its successor had to fix. Three complaints stand out ([RFC 7209 §1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1)):

- **A site with two PEs could use only one of them at a time.** VPLS supported only this, called single-active multihoming.
- **Virtualization was increasing the number of MAC addresses.** Recovery after a failure had to stop depending on how many there were.
- **Too much flooding** of multi-destination frames, which should stay within the site where possible.

The answer became the EVPN standard, RFC 7432.

EVPN keeps the virtual switch but changes how it learns. Each PE learns its **local** MAC addresses from frames, the way a switch does. It then **advertises them in BGP** to the other PEs, exactly like VPN routes. Each is a MAC/IP Advertisement route (Route Type 2, or RT-2 in the cards), with a label and a Route Target. The other PEs install them in their MAC tables before a single frame from that MAC has crossed the core.

Flooding is left for real broadcasts. A PE finds the others in the same instance from their Inclusive Multicast routes (Route Type 3), with no pseudowire mesh to configure.

In the lesson's own words, the change moves knowledge from a side effect to a message. A VPLS PE learns only from passing traffic. An EVPN PE is told, and told again when something changes. Learning through BGP brings what VPLS lacks:

- **Multihoming.** A site attached to two PEs is announced as one Ethernet Segment (Route Type 4 and Type 1). One PE is elected the Designated Forwarder (DF), the one that forwards broadcasts to the site. So there are no loops, and both links can carry traffic.
- **Fast convergence.** When a link to a multihomed site fails, its PE withdraws one route for the whole segment instead of thousands of MACs (mass withdrawal).
- **ARP suppression.** A PE that has learned a MAC/IP pair can answer ARP requests itself instead of flooding them.
- **One control plane for Layer 2 and Layer 3.** The same BGP family carries IP prefixes (Route Type 5) for routing between subnets.

EVPN does not depend on MPLS. The same BGP routes can describe a Virtual Extensible LAN (VXLAN) data plane, which is what data centers use, or an MPLS one, which is what providers use. Ethernet VPN Virtual Private Wire Service (EVPN-VPWS, RFC 8214) uses EVPN's signaling to replace LDP-signaled pseudowires as well.

EVPN has its price as well. Every MAC address is now a BGP route, so a large network carries very many of them (the lesson's own consequence, not a figure from the RFC). RFC 7432 admits that withdrawing MAC routes one by one after a failure "yields slow convergence" in large networks. Mass withdrawal was added for exactly that reason ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)).

<details class="deeper"><summary>Going deeper: how two PEs share one site without a loop</summary>

Electing a Designated Forwarder (DF) solves only half of the problem. It stops a broadcast from reaching the site twice. The other half is a frame that comes *from* the site. The site sends a broadcast to one PE. That PE copies it to all the others, including the site's second PE. If the second PE is the DF, it would send the frame straight back to where it came from.

So the first PE adds one more label to the copy, the **Ethernet Segment Identifier (ESI) label**, which names the segment the frame entered by. The second PE sees the label, recognizes its own segment and doesn't send the frame there ([RFC 7432 §8.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.3)). The lesson's own comparison: it is VPLS's split horizon idea again, applied to a segment rather than to a mesh.

The default election is simple arithmetic. The PEs on a segment announce themselves in Route Type 4, wait 3 seconds for others to do the same, and sort their IP addresses. For VLAN number V and N PEs, the winner is the one at position V mod N, counting from 0 ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)). With two PEs, one takes the even VLANs and the other the odd ones, so both do some of the work. The lesson's own corollary: a DF "missing" for one VLAN may just be the other PE.

</details>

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
    why: "EVPN runs over MPLS or VXLAN, and VPLS isn't tied to MPLS either: RFC 4761 also allows IP tunnels such as GRE between the PEs."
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

Only the Ethernet Tag ID, the two lengths and the two addresses are the route's key. The Ethernet
Segment Identifier (ESI) and the labels are attributes. So a new label or a new segment for the same
MAC is an update to one route, not a second route (RFC 7432 §7.2). An optional second label, MPLS Label2, may follow
Label1.

### When a MAC address moves

Hosts move: a virtual machine migrates, or a laptop is plugged in at another site. After the move,
the new PE learns the MAC locally and advertises it. The old PE's advertisement is still in BGP. The old PE
can't tell by itself that the host has gone: if it learns from frames, all it notices is silence. And after
several quick moves, updates and withdrawals from different PEs may cross on their way through BGP ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)).
Which one is right? RFC 7432 §15 answers with a **sequence number** in a **MAC Mobility extended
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
in turn. So a PE that sees a move starts a timer, M seconds long. If it counts N moves before the
timer expires, it declares a **duplicate MAC**. It alerts the operator and stops sending and
processing routes for that MAC. The defaults are N = 5 moves in M = 180 seconds, and both must be configurable
(RFC 7432 §15.1).

There is a trade-off here, in the lesson's own reading of RFC 7432 §15.1. While the MAC is frozen, traffic for it goes to only one of the PEs advertising it, so one of the two hosts may lose its traffic. But the sequence number can no longer climb without end. The PE waits for the operator to take corrective action, so a frozen MAC is a fault to find and fix, not one to wait out.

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

- **Pseudowires and VPLS: signaling only.** FRR's LDP daemon accepts `l2vpn NAME type vpls` with pseudowire members and can signal PW labels to another PE. There is no separate VPWS type. But the Linux kernel has no pseudowire data plane. Nothing can push a PW label on an Ethernet frame from a bridge port, so no frame would cross. The `l2vpn` support in FRR was written for OpenBSD's kernel, which has one.
- **EVPN: yes, over VXLAN only.** FRR's BGP is a full EVPN implementation, with Route Types 2, 3, 4 and 5, multihoming and ARP suppression. But it builds its data plane with Linux VXLAN interfaces. EVPN over an MPLS data plane is not supported.

So the MPLS forms of Layer 2 VPN are a reading here. EVPN itself is in labs, over VXLAN, in the data center track.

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
pseudowire would ride on: a targeted LDP session between two routers that aren't neighbors.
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

`r1` finds its two direct neighbors with link Hellos on an interface (15-second hold time). It
finds `r4` with Hellos sent to its loopback (`Type Targeted`, source `10.255.0.4`, 45 seconds).
These are the defaults RFC 5036 §3.5.2 gives for the two kinds. Once the session is `OPERATIONAL`,
`r4` sends `r1` label mappings like any neighbor: label `26` for `192.168.2.0/24`, learned across
routers in between.

A pseudowire uses exactly this channel, with a PW FEC instead of a prefix FEC. The label `pe2`
hands `pe1` is then the PW label. Here the remote label is used differently, as the inner label of a
repair path:

```text
r1# show ip route 192.168.2.0/24
...
  * 10.0.1.1, via eth1, label implicit-null, weight 1, backup 0
      b 10.0.6.0, via eth2, label 22/26, weight 1
```

The backup (`b`) pushes `26`, `r4`'s label, under `22`, the label that carries the packet to `r4`.
That is two labels: the outer one to reach the far router, and an inner one that only the far
router understands. It is the same shape as a pseudowire's tunnel label over its PW label.

## Reference

- [RFC 5036 §3.5.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.2): Hello hold time defaults, 15 s for link Hellos and 45 s for targeted Hellos (Seen in a running lab)
- [RFC 3916 §1.2–§1.3](https://www.rfc-editor.org/rfc/rfc3916.html#section-1.2): PWE3 requirements, September 2004: parallel "overlay" networks per service are expensive and complicate planning; consolidating onto one packet network while keeping legacy services
- [RFC 3985 §1, §1.1](https://www.rfc-editor.org/rfc/rfc3985.html#section-1.1): PWE3 architecture, March 2005: emulating the essential attributes of a service such as a T1 leased line or Frame Relay, an unshared link from the CE's view, only the minimum functionality to emulate the wire
- [RFC 8077](https://www.rfc-editor.org/rfc/rfc8077.html): pseudowire setup with LDP, PWid FEC 128 and the MTU check (obsoletes RFC 4447). §6.1, the PWid FEC element (type 0x80, C bit, PW type, Group ID, PW ID, interface parameters) and two one-way LSPs bound by PW ID and type; §6.3, Label Mappings sent regardless of attachment circuit state, the PW Status TLV (0x096A) in LDP Notifications, and label withdraw as the legacy method
- [RFC 4448](https://www.rfc-editor.org/rfc/rfc4448.html): Ethernet over MPLS encapsulation, raw and tagged modes
- [RFC 4446 §3.2](https://www.rfc-editor.org/rfc/rfc4446.html#section-3.2): pseudowire type values `0x0004` and `0x0005` (Going deeper)
- [RFC 4385](https://www.rfc-editor.org/rfc/rfc4385.html): the pseudowire control word. §2–4: why PW packets must not start with 4 or 6, the preferred control word (Flags, FRG, Length under 64 bytes, Sequence Number) and sequencing
- [RFC 4762](https://www.rfc-editor.org/rfc/rfc4762.html) and [RFC 4761](https://www.rfc-editor.org/rfc/rfc4761.html): VPLS with LDP and with BGP; split horizon, H-VPLS (RFC 4762 §10); MAC Address Withdrawal with the MAC List TLV, and the empty list (RFC 4762 §6.2)
- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): BGP MPLS-based EVPN, route types and multihoming. §8.2, fast convergence (one withdrawal per segment); §8.5, Designated Forwarder election; §7.2, the MAC/IP Advertisement route's fields and which of them form the route key; §15 and §15.1, MAC mobility sequence numbers, the lowest-IP tie-break, duplicate MAC detection (N = 5 moves in M = 180 s)
- [RFC 8214](https://www.rfc-editor.org/rfc/rfc8214.html): EVPN-VPWS
- [RFC 7432 §8.2, §8.3, §8.5, §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2): slow convergence without mass withdrawal, the ESI label, the default Designated Forwarder election with its 3-second timer, and why MAC mobility needs a sequence number
- [RFC 7209 §1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1): Requirements for EVPN, May 2014: what VPLS couldn't do (all-active multihoming, recovery independent of the number of MAC addresses, less flooding)
- [R. Aggarwal, A. Sajassi et al., "BGP MPLS Based Ethernet VPN", first draft, October 2010](https://www.ietf.org/archive/id/draft-raggarwa-sajassi-l2vpn-evpn-00.txt): authors and date of the joint EVPN draft
- [RFC 9136](https://www.rfc-editor.org/rfc/rfc9136.html): IP prefix advertisement in EVPN (Route Type 5)
- [L. Martini, N. El-Aawar et al., "Transport of Layer 2 Frames Over MPLS", first draft, December 1999](https://www.ietf.org/archive/id/draft-martini-l2circuit-trans-mpls-00.txt): the original proposal; §3, why a second label is needed
- [RFC 4906](https://www.rfc-editor.org/rfc/rfc4906.html): "draft-martini" published as a historic document, superseded by RFC 4447 and related documents
- [RFC 3916 §1.2.2](https://www.rfc-editor.org/rfc/rfc3916.html#section-1.2.2): revenue per bit of IP, Frame Relay and private lines
- [RFC 8077 §4, §6.4](https://www.rfc-editor.org/rfc/rfc8077.html#section-6.4): many pseudowires in one tunnel with no core state; the interface MTU must match
- [RFC 4623 §1](https://www.rfc-editor.org/rfc/rfc4623.html#section-1): pseudowire fragmentation and reassembly, a separate method for when MTU management fails
- [RFC 4761 §2.2](https://www.rfc-editor.org/rfc/rfc4761.html#section-2.2): the tunnels between VPLS PEs can be MPLS or IP tunnels, such as Generic Routing Encapsulation (GRE)
- [RFC 4928 §2](https://www.rfc-editor.org/rfc/rfc4928.html#section-2): why routers guess the payload from its first 4 bits
- [RFC 8469 §1, §3, §4](https://www.rfc-editor.org/rfc/rfc8469.html#section-3): the Ethernet control word recommended, November 2018, and why leaving it out stopped being safe
- [RFC 4761, IESG Note and §3.1](https://www.rfc-editor.org/rfc/rfc4761.html#section-3.1), [RFC 4762 §4.4, §5, §6.2, §10](https://www.rfc-editor.org/rfc/rfc4762.html#section-4.4): two incompatible VPLS standards, BGP auto-discovery, the reason for split horizon, MAC withdrawal, and the cost of replication
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `l2vpn` configuration

## Summary

- A Layer 2 VPN carries the customer's Ethernet frames, not its IP routes. The provider behaves like a
  long cable or a large switch and stays out of the customer's routing.
- A pseudowire joins two ports. The PW label tells the egress PE which attachment circuit a frame belongs
  to, and the transport label above it gets the frame across the core.
- The two PEs exchange PW labels over a targeted LDP session. The PW ID and the PW type must agree, and a
  pseudowire whose two MTUs differ must not come up.
- The control word starts with four zero bits, so core routers don't mistake a customer frame for an IP
  packet and spread one flow over several paths.
- A fault is reported with a PW Status message while the labels stay in place, so nothing has to be
  signaled again when the port recovers.
- VPLS builds one virtual switch from a full mesh of pseudowires. It learns MAC addresses from frames,
  floods unknown ones, and uses split horizon instead of spanning tree in the core.
- EVPN advertises MAC addresses in BGP, so a PE knows them before traffic flows. That also brings
  multihoming, mass withdrawal and ARP suppression.
- On Linux, FRR can signal pseudowires but the kernel can't forward them. EVPN runs here, over VXLAN only.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pseudowire (PW) | Carries every frame from one PE port to one port on another PE, unchanged | Pseudowires: an Ethernet cable made of labels |
| Attachment circuit | The customer-facing port at each end of a pseudowire | Pseudowires: an Ethernet cable made of labels |
| Targeted LDP session | An LDP session between routers that aren't neighbors, opened between their loopbacks | Why providers wanted pseudowires |
| Control word | 4 bytes after the labels, starting with zeros, so the payload isn't mistaken for IP | Why providers wanted pseudowires |
| PW Status | The element in an LDP Notification whose bits report what is wrong with a pseudowire | What the Label Mapping carries, and how a pseudowire reports a fault |
| VPLS | Virtual Private LAN Service: a switch built from a full mesh of pseudowires | VPLS: many pseudowires make a switch |
| Split horizon | A frame that arrived on a pseudowire is never sent on to another pseudowire | VPLS: many pseudowires make a switch |
| EVPN | Ethernet VPN: a virtual switch whose remote MAC addresses arrive in BGP routes | EVPN: tell everyone the MACs in BGP |
| Route Type 2 | The EVPN route that advertises a MAC address, optionally with its IP address | Inside a MAC/IP Advertisement route |
| Designated Forwarder (DF) | The one PE of a multihomed site that forwards broadcasts to it | EVPN: tell everyone the MACs in BGP |
| Mass withdrawal | One withdrawn route for a whole segment, instead of one for each MAC address | EVPN: tell everyone the MACs in BGP |
| MAC Mobility | A sequence number on a MAC route, so the newest location wins after a move | When a MAC address moves |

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
   across the wide area network (WAN), and a topology change at one site flushes MAC tables at the other.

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
- `mpls-l3vpn-bgp-free-core`: the transport label and BGP-signaled service label that EVPN over MPLS reuses.
