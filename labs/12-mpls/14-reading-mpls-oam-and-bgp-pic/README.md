# MPLS OAM and BGP PIC: test the label path, converge without counting prefixes

This reading covers two things operators of a Multiprotocol Label Switching (MPLS) network lean on every day. The first is Operations, Administration, and Maintenance (OAM): tools that prove a label-switched path (LSP) works, and find where it breaks. The second is **BGP PIC**, Border Gateway Protocol Prefix Independent Convergence: a way of building the forwarding table so that failover takes the same time whether a router carries ten routes or a million.

## Why ping isn't enough on an MPLS network

An ordinary ping tests Internet Protocol (IP) forwarding. In a network where the core routers know only the Interior Gateway Protocol (IGP) routes, the provider's loopbacks and links, that is the wrong test. Customer and Internet traffic crosses the core **labelled**, and if a label is missing on one hop, those packets die there, while a ping between loopbacks, which the core can route as plain IP, still succeeds.

In the examples below, `pe1` and `pe2` are Provider Edge (PE) routers and `p1`, `p2` are core routers. The classic case: the Label Distribution Protocol (LDP) session between two core routers is down, but their IGP adjacency is up. The IGP still sends traffic over that link, and the upstream router has no label from its neighbor, so it sends packets **unlabelled**. A packet for a loopback is still routable. A packet for a Virtual Private Network (VPN) customer or an Internet destination is not: the core router has no route for it, and drops it.

```show
title: "A broken LSP that ping doesn't see"
text: The LDP session between p1 and p2 is down; their IGP adjacency is up. Compare a ping between PE loopbacks with a customer's VPN packet.
simplifies: One VPN route; labels chosen for the example; the IGP and LDP sessions are not drawn.
stage:
  nodes:
    pe1: {at: [40, 130], kind: router, label: "pe1"}
    p1: {at: [250, 130], kind: router, label: "p1"}
    p2: {at: [460, 130], kind: router, label: "p2"}
    pe2: {at: [670, 130], kind: router, label: "pe2 10.255.0.4"}
  links: [pe1-p1, p1-p2, p2-pe2]
start:
  ports:
    p1:p2: {text: "LDP down", tone: bad}
simulate:
  - caption: pe1 pings pe2's loopback. It pushes LDP's label from p1; p1 has no label from p2, so it pops and sends plain IP. p2 knows the loopback route and delivers it. The ping succeeds.
    send:
      - {from: pe1, to: p1, label: "[21] ping 10.255.0.4", color: "#e8590c", pdu: {proto: MPLS + ICMP echo, label: 21, destination: 10.255.0.4}}
      - {from: p1, to: p2, label: "ping 10.255.0.4", color: "#e8590c", pdu: {proto: ICMP echo request, label: none, destination: 10.255.0.4}, new: [label]}
      - {from: p2, to: pe2, label: "ping 10.255.0.4", color: "#e8590c"}
  - caption: A customer's packet for 192.168.2.10 arrives at pe1 in its Virtual Routing and Forwarding (VRF) table. pe1 pushes the VPN label 80 and the transport label 21 for pe2.
    send:
      - {from: pe1, to: p1, label: "[21|80] 192.168.2.10", color: "#e8590c", pdu: {proto: MPLS + IPv4, transport label: 21, VPN label: "80, S=1", destination: 192.168.2.10}}
  - caption: p1 has no outgoing label towards pe2, so it sends the packet on without the transport label. What is left, the VPN label 80 (or on some routers a bare customer address), means nothing to p2, and p2 drops it.
    send:
      - {from: p1, to: p2, label: "[80] 192.168.2.10", color: "#c92a2a", drop: "no entry for 80", pdu: {proto: MPLS + IPv4, VPN label: "80, S=1", transport label: "none (p1 had no label)"}, new: [transport label]}
```

The network has a black hole, and the obvious test says all is fine. MPLS needs a test that travels **in the LSP itself**, with the same labels the traffic uses, and checks at the far end that it arrived where that LSP should end.

```quiz
question: "LDP is down between p1 and p2 but IS-IS is up. Why does a ping between pe1's and pe2's loopbacks still succeed?"
choices:
  - text: "Because ping uses its own LSP"
    why: "Ping is ordinary IP; it uses whatever forwarding entry pe1 has, here the same broken LSP."
  - text: "Because p1 forwards the ping as plain IP, and every core router has a route for pe2's loopback"
    correct: true
    why: "Loopbacks are IGP routes, so the unlabelled packet still finds its way. VPN and Internet destinations aren't in the core's tables."
  - text: "Because LDP isn't needed for traffic between PEs"
    why: "LDP labels are what carry the VPN traffic between PEs. Only packets the core can route as IP survive without them."
```

## LSP ping: an echo request that rides the LSP

**LSP ping** (Request for Comments (RFC) 8029) sends an **MPLS echo request** down the LSP for one Forwarding Equivalence Class (FEC), such as "LDP's LSP for 10.255.0.4/32". The request is a User Datagram Protocol (UDP) packet to port 3503, carrying a **Target FEC Stack** that says which LSP is being tested, and it is sent with exactly the labels that FEC's traffic gets.

Three details make it a real test:

- The IP destination is an address in **127.0.0.0/8**, the host's own loopback range, not pe2's address. If the label path breaks and some router ends up with the request as a plain IP packet, it must not route it on to pe2 by the IP route, as the ping did above. A 127/8 destination is never forwarded; together with the Router Alert option below, it makes the router that has it pass it to its own control plane, which answers.
- The IP Time to Live (TTL) is 1, and the request carries the IP Router Alert option, for the same reason: as IP, it can't go any further.
- The router that receives it checks the Target FEC Stack: is it really the egress for that FEC? Its **MPLS echo reply**, sent back as ordinary IP, carries a **return code** saying so ("Replying router is an egress for the FEC at stack depth 1"), or saying what is wrong.

```show
title: "LSP ping finds the black hole"
text: The same broken network. pe1 runs LSP ping for LDP FEC 10.255.0.4/32.
simplifies: Return codes shortened; labels chosen for the example.
stage:
  nodes:
    pe1: {at: [40, 130], kind: router, label: "pe1"}
    p1: {at: [250, 130], kind: router, label: "p1"}
    p2: {at: [460, 130], kind: router, label: "p2"}
    pe2: {at: [670, 130], kind: router, label: "pe2 10.255.0.4"}
  links: [pe1-p1, p1-p2, p2-pe2]
start:
  ports:
    p1:p2: {text: "LDP down", tone: bad}
simulate:
  - caption: pe1 sends an MPLS echo request, UDP port 3503, IP destination 127.0.0.1, IP TTL 1, Target FEC 10.255.0.4/32, with the FEC's label 21.
    send:
      - {from: pe1, to: p1, label: "[21] echo, to 127.0.0.1", color: "#1c7ed6", pdu: {proto: MPLS echo request, label: 21, destination: 127.0.0.1, port: UDP 3503, IP TTL: 1, Target FEC: 10.255.0.4/32}, tag: [destination, Target FEC]}
  - caption: p1 has no outgoing label for the FEC and pops 21. The request is now plain IP with destination 127.0.0.1 and TTL 1, so it can't be routed on. p2 takes it for itself.
    send:
      - {from: p1, to: p2, label: "echo, to 127.0.0.1", color: "#1c7ed6", pdu: {proto: MPLS echo request, label: none, destination: 127.0.0.1, IP TTL: 1, Target FEC: 10.255.0.4/32}, new: [label]}
  - caption: p2 checks the Target FEC 10.255.0.4/32. It is not the egress for it, and the request arrived without a label. It replies with an error code, through ordinary IP routing.
    send:
      - {path: [p2, p1, pe1], label: "reply: not egress for FEC", color: "#c92a2a", pdu: {proto: MPLS echo reply, source address: p2, return code: "not egress for the FEC"}}
  - caption: pe1 reports a failure at p2, not success at pe2. The same test on a healthy LSP is answered by pe2, with return code 3, "egress for the FEC".
```

```quiz
question: "Why does an MPLS echo request use a destination address in 127.0.0.0/8 instead of the egress PE's address?"
choices:
  - text: "Because the egress PE's address is unknown to the sender"
    why: "The sender knows it; the FEC being tested is often exactly that address."
  - text: "So that if the label path breaks, no router forwards the request by its IP route and makes the test pass by mistake"
    correct: true
    why: "A 127/8 destination is never routed onward. A request that falls out of the LSP is answered where it fell out, revealing the break."
  - text: "Because 127/8 addresses get priority in the core"
    why: "No priority is involved; the point is that 127/8 is never forwarded."
```

<details class="deeper"><summary>Going deeper: which FEC are you testing?</summary>

The Target FEC Stack is the heart of the request: it names the LSP, and the egress checks it. It is a list of sub-TLVs (small type-length-value (TLV) fields inside it), one per label in the stack being tested, outermost first, and each sub-TLV type is one kind of FEC (RFC 8029 §3.2). The ones an MPLS VPN operator meets:

| Sub-TLV | FEC | Use it to test |
|---|---|---|
| 1 | LDP IPv4 prefix | the LDP LSP to a PE's loopback, as above |
| 2 | LDP IPv6 prefix | the same for IPv6 |
| 3 | RSVP IPv4 LSP | a Resource Reservation Protocol (RSVP) traffic-engineering tunnel |
| 6 | VPN IPv4 prefix | a customer prefix in a VPN, with its Route Distinguisher |
| 12 | BGP labeled IPv4 prefix | a labelled BGP route, such as an inter-AS LSP |
| 16 | Nil FEC | a reserved label (Router Alert, Explicit Null) in the stack, which has no FEC to check |

So "the LSP works" is always "this FEC's LSP works". To test a customer's path you send a request whose stack has two entries, the LDP FEC of the remote PE and the VPN IPv4 prefix under it, with the two labels the customer's packets get. The egress PE then checks both: that it ends the transport LSP, and that the VPN label it gave out really maps to that prefix in that customer's Virtual Routing and Forwarding (VRF) table.

Three bits in the Global Flags change what the receiver does (§3): **V** asks it to validate the FEC stack at all; **T** asks it to answer only if the TTL expired at it (useful in traceroute); **R** asks it to validate the reverse path, for a bidirectional LSP.

</details>

<details class="deeper"><summary>Going deeper: inside an MPLS echo packet, and the return codes</summary>

After the IP and UDP headers, an MPLS echo request or reply (RFC 8029 §3) has a fixed part:

| Field | Size | Meaning |
|---|---|---|
| Version number | 2 bytes | 1 |
| Global flags | 2 bytes | for example "validate FEC stack" |
| Message type | 1 byte | 1 = echo request, 2 = echo reply |
| Reply mode | 1 byte | 1 = don't reply, 2 = reply by IPv4/IPv6 UDP (the usual), 3 = reply with Router Alert, 4 = reply via the control channel |
| Return code / subcode | 1 + 1 byte | set in the reply; the subcode is usually the stack depth |
| Sender's handle, sequence number | 4 + 4 bytes | match replies to requests |
| Timestamps sent / received | 8 + 8 bytes | round-trip and one-way timing |

Type-Length-Value (TLV) fields follow: the Target FEC Stack (type 1), the Downstream Detailed Mapping (type 20) in traceroute, and Pad. The reply's **return code** is the diagnosis. The ones you meet most:

| Code | Meaning | What it tells you |
|---|---|---|
| 3 | replying router is an egress for the FEC | the LSP works end to end |
| 4 | replying router has no mapping for the FEC | the packet reached a router that has no label binding for it |
| 8 | label switched at stack depth | a traceroute hop forwarded it correctly |
| 9 | label switched but no MPLS forwarding | the hop has the label but can't send it on labelled |
| 10 | mapping for this FEC is not the given label | the upstream router used a label this router didn't give it |
| 11 | no label entry | the incoming label isn't in this router's label forwarding table at all |
| 13 | premature termination, label stack shrank to a single label | the stack lost a label before the egress, for example a VPN label exposed too early |
| 15 | label switched with FEC change | the hop changed the FEC, as a stitching point between two LSPs does |

Why a whole range, 127.0.0.0/8, and not just 127.0.0.1? Because some core routers balance load by hashing on the IP addresses under the labels, and RFC 8029 §2.1 notes that the 16 million addresses in 127/8 give room to exercise those equal-cost paths. By choosing different 127/8 destination addresses, LSP traceroute can steer its probes down each equal-cost branch in turn and test every path, not just the one its first probe happened to hash onto (RFC 8029 §3.4 multipath information).

</details>

## LSP traceroute: which hop breaks it

**LSP traceroute** sends the same echo requests with the label's TTL set to 1, then 2, then 3. Each router where the label TTL expires answers instead of forwarding, and adds a **Downstream Detailed Mapping** to its reply: the label it would swap to, and the next hop it would send to. The sender can check that each hop's outgoing label matches the next hop's incoming one, hop by hop, and see exactly where the chain breaks.

```show
title: "LSP traceroute, one TTL at a time"
text: On a healthy LSP. Each router tells the sender what it would do with the label.
simplifies: Return codes shortened; labels chosen for the example.
stage:
  nodes:
    pe1: {at: [40, 130], kind: router, label: "pe1"}
    p1: {at: [250, 130], kind: router, label: "p1"}
    p2: {at: [460, 130], kind: router, label: "p2"}
    pe2: {at: [670, 130], kind: router, label: "pe2"}
  links: [pe1-p1, p1-p2, p2-pe2]
tables:
  "LSP traceroute 10.255.0.4/32":
    columns: [TTL, replier, return code, downstream]
    rows: []
simulate:
  - caption: TTL 1. The label TTL expires at p1, which replies "label switched at stack depth 1" and adds its mapping, swap 21 for 33, next hop p2.
    send:
      - {from: pe1, to: p1, label: "[21 ttl 1]", color: "#1c7ed6", pdu: {proto: MPLS echo request, label: "21, TTL 1", Target FEC: 10.255.0.4/32}}
      - {from: p1, to: pe1, label: "reply", color: "#2b8a3e", pdu: {proto: MPLS echo reply, return code: "8 (label switched)", downstream: "label 33 via p2"}, tag: [return code, downstream]}
    tables: {"LSP traceroute 10.255.0.4/32": {set: [["1", p1, "label switched", "33 via p2"]]}}
  - caption: TTL 2. p1 swaps to 33 and decrements; the TTL expires at p2. p2 is the penultimate hop and would pop (implicit null) towards pe2.
    send:
      - {from: pe1, to: p1, label: "[21 ttl 2]", color: "#1c7ed6"}
      - {from: p1, to: p2, label: "[33 ttl 1]", color: "#1c7ed6"}
      - {path: [p2, p1, pe1], label: "reply", color: "#2b8a3e", pdu: {proto: MPLS echo reply, return code: "8 (label switched)", downstream: "implicit null via pe2"}}
    tables: {"LSP traceroute 10.255.0.4/32": {set: [["2", p2, "label switched", "pop via pe2"]]}}
  - caption: TTL 3. p2 pops, and pe2 receives the request and confirms it is the egress for the FEC. The path is proven hop by hop.
    send:
      - {path: [pe1, p1, p2, pe2], label: "echo", color: "#1c7ed6"}
      - {path: [pe2, p2, p1, pe1], label: "reply", color: "#2b8a3e", pdu: {proto: MPLS echo reply, return code: "3 (egress for FEC)", replier: pe2}}
    tables: {"LSP traceroute 10.255.0.4/32": {set: [["3", pe2, "egress for FEC", "—"]]}}
```

```quiz
question: "In LSP traceroute, how does the sender find out which router breaks the chain?"
choices:
  - text: "Each router's reply includes the label it would send downstream, which the sender compares with what the next router expects"
    correct: true
    why: "The Downstream Detailed Mapping in each reply lets the sender check the label handed from one hop to the next."
  - text: "The broken router sends an ICMP unreachable to the sender"
    why: "LSP traceroute works with MPLS echo replies and their return codes, not ICMP."
  - text: "By measuring which hop takes longest to answer"
    why: "Timing says nothing about labels; the replies' contents do."
```

## BFD for LSPs: keep checking, many times a second

LSP ping is a test an operator runs. To **detect** a broken LSP automatically, as fast as their configured timers allow, routers run Bidirectional Forwarding Detection (BFD) inside it (RFC 5884). The ingress PE sends an LSP ping that carries a BFD discriminator, which tells the egress "this LSP is about to be monitored, and this is my session ID". The egress starts a BFD session for it. From then on, the ingress sends BFD control packets **in the LSP**, labelled like the traffic, and the egress answers either as plain routed IP or, for example over a return LSP, inside an MPLS label stack (RFC 5884 §7). If the packets in the LSP stop arriving, the session goes down after the detection time (the transmit interval times the detect multiplier, RFC 5880 §6.8.4) and the ingress can switch to another path.

```show
title: "Bootstrapping BFD on an LSP"
text: The control packets ride the LSP itself, so they fail exactly when the LSP's traffic would.
simplifies: Timers and discriminator values are examples; the reply path is drawn as the reverse of the LSP.
stage:
  nodes:
    pe1: {at: [40, 130], kind: router, label: "ingress"}
    p1: {at: [250, 130], kind: router, label: "p1"}
    p2: {at: [460, 130], kind: router, label: "p2"}
    pe2: {at: [670, 130], kind: router, label: "egress"}
  links: [pe1-p1, p1-p2, p2-pe2]
simulate:
  - caption: pe1 sends an LSP ping for the FEC, with a BFD Discriminator TLV, my discriminator 7.
    send:
      - {path: [pe1, p1, p2, pe2], label: "LSP ping + BFD disc 7", color: "#1c7ed6", pdu: {proto: MPLS echo request + BFD, Target FEC: 10.255.0.4/32, My Discriminator: 7}}
  - caption: pe2 ties discriminator 7 to this LSP and starts a BFD session, answering over IP with its own discriminator.
    send:
      - {path: [pe2, p2, p1, pe1], label: "BFD, your disc 7", color: "#2b8a3e", pdu: {proto: BFD Control, Your Discrim.: 7, state: Init}}
  - caption: Every 50 ms pe1 sends a BFD control packet in the LSP, with the LSP's labels, to a 127/8 address.
    send:
      - {path: [pe1, p1, p2, pe2], label: "[21] BFD", color: "#1c7ed6", pdu: {proto: MPLS + BFD Control, label: 21, destination: 127.0.0.1, port: UDP 3784, interval: 50 ms}, tag: [label, interval]}
  - caption: The LSP breaks at p1–p2. After three missed packets (150 ms) pe2 declares the session down and tells pe1, which moves traffic to a backup path.
    links: {p1:p2: down}
    send:
      - {from: pe1, to: p1, label: "[21] BFD", color: "#c92a2a"}
      - {from: p1, to: p2, label: "BFD", color: "#c92a2a", drop: "LSP broken"}
```

```quiz
question: "Why are the BFD packets for an LSP sent inside the LSP rather than as plain IP to the egress?"
choices:
  - text: "Because BFD can't be sent as plain IP"
    why: "BFD normally runs over plain IP (RFC 5881); the LSP version chooses not to."
  - text: "So that they fail when the LSP fails, not only when IP routing fails"
    correct: true
    why: "As the first section showed, IP can still get through when the label path is broken. Packets in the LSP fail with the traffic."
  - text: "So that the core routers can count them"
    why: "Core routers just switch them; only the ingress and egress take part in the session."
```

<details class="deeper"><summary>Going deeper: the exact BFD-for-LSP bootstrap</summary>

RFC 5884 pins down every address and port, and each choice repeats an idea from LSP ping:

- **The bootstrap.** The ingress sends an MPLS echo request for the FEC with one extra TLV, the **BFD Discriminator** (type 15, 4 bytes): the ingress's own discriminator for the new session (§6.1).
- **The egress's duty.** If the FEC validates, the egress must send a BFD Control packet to the ingress (§6, a MUST). An echo reply is optional; the BFD packet is what matters.
- **The egress's packets.** If they are routed as IP, they go to the source address of the echo request, UDP destination port **4784**, the multihop BFD port. If the egress sends them in an MPLS label stack, they go to a random 127/8 address on port **3784** (§7).
- **The ingress's packets.** UDP to port **3784**, a random 127/8 destination, IP TTL 1, inside the LSP's label stack (§7). The same trick as LSP ping: if the LSP breaks, the packet can't be routed on as IP and turn up at the egress by another way.

How fast it detects is the BFD arithmetic from RFC 5880 §6.8.4: the receiver's detection time is the agreed transmit interval times the sender's detect multiplier. Both numbers are configured, and what a platform can sustain depends on whether BFD runs in software or in the forwarding hardware.

</details>

## BGP PIC: converge without counting prefixes

A PE in a large network may carry a million routes learned from BGP, the full Internet table plus VPN routes, almost all through a handful of BGP next hops, the other PEs' loopbacks. In a **flat** forwarding table, each of those million entries holds the full forwarding answer: outgoing interface, next-hop router, labels. When the IGP path to one remote PE changes, the router has to rewrite every one of the routes that use it, one by one, so the outage grows with the number of routes. How long each rewrite takes depends on the platform (software or hardware forwarding table, processor, how updates are batched), so there is no single number; what matters is that the total is that time multiplied by a million.

**Prefix Independent Convergence** builds the table in layers instead. Each BGP route points to a shared **BGP next-hop entry** ("via pe2"); that entry points to the IGP's path to pe2 (interface, neighbor, LDP label). When the IGP path to pe2 changes, the router rewrites **one** shared entry and all million routes follow at once. That is **PIC core**.

```mermaid
flowchart LR
  subgraph bgp["BGP routes (a million)"]
    a["203.0.113.0/24"]
    b["198.51.100.0/24"]
    c["… 999,998 more"]
  end
  nh["BGP next hop: pe2 (10.255.0.4)<br/>backup: pe3"]
  igp1["IGP path: eth1 to p1, label 21"]
  igp2["IGP path: eth2 to p3, label 44"]
  a --> nh
  b --> nh
  c --> nh
  nh --> igp1
  nh -. "backup" .-> igp2
```

The design is written up in an Internet-Draft, *BGP Prefix Independent Convergence* (draft-ietf-rtgwg-bgp-pic, version 24 of November 2026, intended as Informational): not an RFC, because PIC changes nothing on the wire; it is a way of building one router's forwarding table. The draft rests it on "two pillars": a **shared hierarchical forwarding chain**, in which many prefixes reference common next-hop and path objects, and a **forwarding plane with several levels of indirection**, so that the hardware itself follows the chain instead of holding a flattened copy (§2). Its section on PIC core covers "a core link or node" failing while "the BGP next-hop remains reachable" (§6.1).

**PIC edge** goes one step further, for the failure of the edge node or its link (§6.2). The shared next-hop entry holds a **backup BGP next hop** as well, another PE that advertises the same routes (it needs BGP to deliver more than one path, with Advertisement of Multiple Paths (ADD-PATH) or with different Route Distinguishers in a VPN). If pe2 itself fails, the IGP soon removes the route to its loopback, or BFD reports it down, and the router flips the shared entry to pe3, before BGP has even noticed the session is gone.

```show
title: "PIC edge: one shared entry flips, a million routes follow"
text: pe1 has a million routes through pe2, with pe3 as the pre-installed backup. pe2 fails.
simplifies: The million routes shown as one row; the core routers are left out.
stage:
  nodes:
    pe1: {at: [60, 140], kind: router, label: "pe1"}
    pe2: {at: [420, 40], kind: router, label: "pe2 (primary)"}
    pe3: {at: [420, 250], kind: router, label: "pe3 (backup)"}
    net: {at: [700, 140], kind: router, label: "the Internet"}
  links: [pe1-pe2, pe1-pe3, pe2-net, pe3-net]
tables:
  "pe1: forwarding entries rewritten":
    columns: [table, entries changed]
    rows:
      - [flat, "—"]
      - [hierarchical (PIC), "—"]
simulate:
  - caption: Traffic for a million prefixes leaves pe1 towards pe2, through one shared BGP next-hop entry.
    send:
      - {path: [pe1, pe2, net], label: "1M prefixes", color: "#e8590c"}
  - caption: pe2 fails. The IGP removes pe2's loopback route (or BFD reports pe2 down) within a fraction of a second.
    links: {pe1:pe2: down}
    send:
      - {from: pe1, to: pe2, label: "1M prefixes", color: "#c92a2a", drop: "pe2 gone"}
  - caption: A flat table would now rewrite every one of the million routes. With PIC, pe1 flips one shared entry to its backup, pe3, and every route follows at once.
    tables: {"pe1: forwarding entries rewritten": {set: [[flat, "1,000,000"], [hierarchical (PIC), "1"]]}}
    send:
      - {path: [pe1, pe3, net], label: "1M prefixes", color: "#2b8a3e"}
  - caption: Later, BGP notices the session to pe2 is gone, runs best-path for every prefix and makes pe3 the primary. Traffic was already flowing; nothing is lost.
```

```quiz
question: "What makes PIC convergence independent of the number of prefixes?"
choices:
  - text: "BGP runs best-path faster when PIC is enabled"
    why: "BGP's best-path work is the same; PIC lets forwarding change before BGP is done."
  - text: "All routes through one BGP next hop share one forwarding entry, so only that entry is rewritten"
    correct: true
    why: "The hierarchical table separates the prefix from the path; a path change touches one shared entry."
  - text: "PIC drops less important prefixes during convergence"
    why: "No prefix is dropped; every one follows the shared entry at the same moment."
```

## What FRR can do with this

PYITE labs run FRRouting (FRR) 10.4 on the Linux kernel 6.8. A check on 2026-12-06 found **no LSP ping or LSP traceroute** in FRR: `vtysh` has no `ping mpls` or `traceroute mpls`, and there is no separate open-source tool in the lab images. FRR's BFD daemon runs BFD over IP, single-hop and multihop, but not RFC 5884 BFD for LSPs. That is why the OAM half is a reading. Plain IP traceroute through an LSP is in a lab, `mpls-ldp-ttl-traceroute`, and it shows the limits described here.

BGP PIC was not tested for this reading, so it makes no claim about FRR's support. You can see the first pillar's building block in the kernel, though: FRR's `zebra` installs next hops as Linux nexthop objects that many routes share. In the data center labs, `ip nexthop show` on a leaf lists a group such as `id 29 group 23/25` (`dc-evpn-multihoming-aliasing-mass-withdraw-frr`), one object that the routes to the other leaves' loopbacks all use. FRR's zebra documentation describes the commands that manage these groups (`zebra nexthop-group keep`, `show nexthop-group rib`). The idea behind it, a repair that doesn't wait for the slow part of convergence, is the same one you can measure in the `mpls-isis-rlfa-failover` lab.

## Seen in a running lab

In `mpls-ldp-ttl-traceroute`, LDP labels only the routers' `/32` loopbacks, with TTL propagation on
(`net.mpls.ip_ttl_propagate = 1`, the default). Two traceroutes across the same core give very
different pictures:

```text
h1$ traceroute -n 192.168.2.10
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.102 ms  0.008 ms  0.005 ms
 2  10.0.1.1  0.024 ms  0.007 ms  0.007 ms
 3  10.0.2.1  0.022 ms  0.010 ms  0.013 ms
 4  10.0.3.1  0.045 ms  0.018 ms  0.012 ms
 5  192.168.2.10  0.043 ms  0.015 ms  0.015 ms

pe1$ traceroute -n -s 10.255.0.1 10.255.0.4
traceroute to 10.255.0.4 (10.255.0.4) from 10.255.0.1, 30 hops max, 46 byte packets
 1  *  *  *
 2  *  *  *
 3  *  *  *
 4  10.255.0.4  0.004 ms  0.003 ms  0.003 ms
```

`h1`'s subnet has no label in this lab, so its probes cross the core as plain IP and every router
answers. `pe1`'s probes to `pe2`'s loopback are labelled: they expire inside the LSP, and Linux drops
an expired labelled packet without sending Time Exceeded, so the core shows only `*`. Both
destinations reply, yet neither trace tests the label path hop by hop, which is the gap LSP ping
and LSP traceroute fill.

The same router shows the kernel object behind the first BGP PIC idea, a next hop shared by many
routes:

```text
pe1$ ip route
...
10.0.2.0/31 nhid 21 via 10.0.1.1 dev eth1 proto isis metric 20
10.0.3.0/31 nhid 21 via 10.0.1.1 dev eth1 proto isis metric 20
...
10.255.0.4 nhid 24  encap mpls  18 via 10.0.1.1 dev eth1 proto isis metric 20
...
192.168.2.0/24 nhid 21 via 10.0.1.1 dev eth1 proto isis metric 20
pe1$ ip nexthop show
id 21 via 10.0.1.1 dev eth1 scope link proto zebra
id 22 via 10.0.1.1 dev eth1 scope link proto zebra
id 23  encap mpls  17 via 10.0.1.1 dev eth1 scope link proto zebra
id 24  encap mpls  18 via 10.0.1.1 dev eth1 scope link proto zebra
```

Three routes point at the same object, `nhid 21`. Changing that one object changes where all of
them go, without rewriting each route: the shared, indirect next hop that PIC relies on. The
labelled ones (`id 23`, `id 24`) carry the LDP label inside the next hop.

## Reference

- [RFC 8029](https://www.rfc-editor.org/rfc/rfc8029): LSP ping and traceroute: packet format and return codes (§3), 127/8 destinations (§2.1), multipath information in the Downstream Detailed Mapping TLV (§3.4), sending an echo request (§4.3)
- [RFC 5884](https://www.rfc-editor.org/rfc/rfc5884): BFD for MPLS LSPs
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880): Bidirectional Forwarding Detection
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911): ADD-PATH
- [IETF draft: BGP Prefix Independent Convergence](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/): version 24 (November 2026, Informational); §2 the two pillars, §6.1 PIC core, §6.2 PIC edge, §7.2 convergence independent of the number of prefixes
- [RFC 8029 §3, §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc8029#section-3): global flags V, T, R; return codes 13 and 15; Target FEC Stack sub-TLV types
- [RFC 5884 §6, §6.1, §7](https://www.rfc-editor.org/rfc/rfc5884#section-6): BFD Discriminator TLV 15, the egress MUST send a BFD Control packet, ports 3784/4784 and 127/8 destinations
- [RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880#section-6.8.4): BFD detection time
- [FRR zebra documentation](https://docs.frrouting.org/en/latest/zebra.html): nexthop groups (`zebra nexthop-group keep`, `show nexthop-group rib`)

## Check your understanding

1. An LSP ping to pe2's loopback succeeds, but a customer in a VPN can't reach their other site behind pe2. Which other test would you run, and on which FEC?
2. Why does the MPLS echo reply travel as plain IP and not back along an LSP?
3. A PE learns the same 800,000 Internet routes from two other PEs, but its route reflector only sends it the best path. Can it use PIC edge? What would you change?
4. BFD for an LSP is running with a 50 ms interval and a multiplier of 3. How long can traffic be lost before the ingress hears about a failure, at most?

## Where you'll see this

- `mpls-ldp-ttl-traceroute`: TTL handling in labels and what IP traceroute shows across an LSP.
- `mpls-ldp-ldp-igp-sync`: the "IGP up, LDP down" black hole from the first section, and how LDP–IGP synchronization prevents it.
- `routing-bfd-frr`: BFD over IP, the timers and multiplier used here.
- `bgp-convergence-add-path-frr`: ADD-PATH, which PIC edge needs to learn a backup path through a route reflector.
- `mpls-isis-rlfa-failover`: a pre-computed backup measured with a probe, the same principle as PIC.
