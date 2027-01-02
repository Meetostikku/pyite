# MPLS OAM and BGP PIC: test the label path, converge without counting prefixes

## Introduction

**What this lesson covers.** This reading covers two things operators of a Multiprotocol Label Switching (MPLS) network lean on every day. The first is Operations, Administration, and Maintenance (OAM): tools that prove a label-switched path (LSP) works, and find where it breaks. The second is **BGP PIC**, Border Gateway Protocol Prefix Independent Convergence: a way of building the forwarding table so that failover takes the same time whether a router carries ten routes or a million.

**The problems they solve.** An ordinary ping tests Internet Protocol (IP) forwarding, but customer traffic crosses an MPLS core labeled. A missing label on one hop kills that traffic while a ping between the edge routers still succeeds, so operators need a test that rides the label path itself. The first Part shows this black hole and tells where LSP ping came from. The second problem is failover time: in a flat forwarding table, a router that loses its path to one remote edge router rewrites every route through it, one by one, so the outage grows with the number of routes. BGP PIC removes that dependence.

**Where they came from.** In February 2006, Kireeti Kompella of Juniper and George Swallow of Cisco published Request for Comments (RFC) 4379, on detecting data plane failures in MPLS ([RFC 4379](https://www.rfc-editor.org/rfc/rfc4379.html)). RFC 8029 replaced it in March 2017. The BGP PIC draft goes back to October 2015, when Ahmed Bashandy and Clarence Filsfils of Cisco posted a first version with Pradosh Mohapatra ([draft-bashandy-rtgwg-bgp-pic-00](https://www.ietf.org/archive/id/draft-bashandy-rtgwg-bgp-pic-00.txt)). Version 24, of November 2026, is intended to become an Informational RFC.

**Where this lesson fits.** This reading follows `mpls-reading-rsvp-te-and-sr` in the MPLS module. Its black hole is the one `mpls-ldp-ldp-igp-sync` prevents, and `mpls-ldp-ttl-traceroute` shows what plain traceroute sees across a label path. `routing-bfd-frr` covers Bidirectional Forwarding Detection (BFD) over plain IP, and `mpls-isis-rlfa-failover` measures a pre-computed backup, the same principle as PIC.

## Before you start

This lesson assumes you can already follow a labeled packet across a core:

- **MPLS basics, and the lesson on MPLS forwarding and LDP:** labels, FECs, LDP sessions, and penultimate
  hop popping, where the router before the last one removes the top label.
- **MPLS L3VPN architecture:** VRFs, Route Distinguishers, and the stack of a transport label over a VPN label.
- **Ping, traceroute and the Time to Live:** what an echo request proves, and how traceroute uses expired packets.
- **BGP basics:** next hops, best-path selection, and what a route reflector does. BGP PIC, in the second half, builds on these.

## Why ping isn't enough on an MPLS network

An ordinary ping, an Internet Control Message Protocol (ICMP) echo, tests Internet Protocol (IP) forwarding. Now picture a network whose core routers know only the Interior Gateway Protocol (IGP) routes: the provider's loopbacks and links. There, ping is the wrong test. Customer and Internet traffic crosses the core **labeled**. If a label is missing on one hop, those packets die there. A ping between loopbacks still succeeds, because the core can route it as plain IP.

In the examples below, `pe1` and `pe2` are Provider Edge (PE) routers and `p1`, `p2` are core routers. The classic case: the Label Distribution Protocol (LDP) session between two core routers is down, but their IGP adjacency is up. The IGP still sends traffic over that link, and the upstream router has no label from its neighbor, so it sends packets **unlabeled**. A packet for a loopback is still routable. A packet for a Virtual Private Network (VPN) customer or an Internet destination is not: the core router has no route for it, and drops it. RFC 5443 describes the same black hole: one link along the shortest path without an LDP session breaks every service that depends on labels ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)).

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

The network has a black hole, and the obvious test says all is fine. Operators knew this trap well. RFC 4377 (February 2006) collects the testing needs of people who ran large MPLS networks, and it gives two reasons not to trust an ICMP ping sent into an LSP ([RFC 4377 §4.1](https://www.rfc-editor.org/rfc/rfc4377.html#section-4.1)):

- The ping can fall out of the LSP partway and still arrive, because it has a routable address. The answer is then a false "all good", as in the card above.
- Where the core has several equal-cost paths, the ping may be sent down a different one from the traffic you care about.

The goal in that document is easy to agree with: find the broken path before the customer does, without visiting every router by hand.

MPLS needs a test that travels **in the LSP itself**, with the same labels the traffic uses, and checks at the far end that it arrived where that LSP should end.

### Where LSP ping came from

The failure above at least shows in the control plane: an LDP session is down. Worse ones don't. RFC 4379, the first standard for LSP ping, starts from the fact that when an LSP fails to deliver traffic, the MPLS control plane cannot always detect it. Its authors wanted a tool that finds such black holes, or misrouted traffic, in reasonable time. It also had to diagnose the case where the control plane and the data plane are out of sync: for example, LDP holds the right label while the forwarding table still uses an old one.

They modeled the tool on ping and traceroute, with one change: **send the test down the LSP itself, with the same labels as the traffic, and let the router where it comes out check that it really is the end of that LSP for that Forwarding Equivalence Class (FEC), the group of packets the LSP carries.** RFC 8029 has since replaced RFC 4379, and it is the version the rest of this lesson follows.

```show
title: "Every protocol is up, and the LSP is broken"
text: Step through a failure the control plane can't see, then an LSP ping that rides the broken path.
simplifies: "Labels are examples, and the stale entry is a made-up fault; the IGP, the LDP messages and the echo reply's path are not shown."
stage:
  nodes:
    pe1: {at: [40, 120], label: "pe1"}
    p1: {at: [240, 120], label: "p1"}
    p2: {at: [440, 120], label: "p2"}
    pe2: {at: [640, 120], label: "pe2 (10.255.0.4)"}
  links: [pe1-p1, p1-p2, p2-pe2]
tables:
  "p1: label for pe2's loopback":
    columns: [source, out label]
    rows:
      - ["LDP, from p2", "22"]
      - ["forwarding table", "22"]
simulate:
  - caption: "All is well. LDP on p1 holds p2's label 22 for pe2's loopback, and p1's forwarding table uses it."
    ports: {p1:p2: {text: "LDP up, IGP up", tone: ok}}
  - caption: "A fault: p1's forwarding table keeps an old out label, 30, while LDP still holds 22. The control plane and the data plane are out of sync."
    tables: {"p1: label for pe2's loopback": {set: [["LDP, from p2", "22"], ["forwarding table", "30 (stale)"]]}}
  - caption: "Customer traffic leaves p1 with label 30. p2 has no entry for 30 and drops it. LDP and the IGP still report nothing wrong."
    send: [{path: [pe1, p1, p2], label: "[30] VPN packet", color: "#c92a2a", drop: "no entry for 30"}]
  - caption: "RFC 4379's answer: an LSP ping for pe2's loopback carries the same labels, so it dies at p2 the same way. The ping fails, and LSP traceroute can then find the hop."
    send: [{path: [pe1, p1, p2], label: "[30] LSP echo for 10.255.0.4/32", color: "#1c7ed6", drop: "no reply"}]
```

```quiz
question: "LDP is down between p1 and p2 but their IGP adjacency is up. Why does a ping between pe1's and pe2's loopbacks still succeed?"
choices:
  - text: "Because ping uses its own LSP"
    why: "Ping is ordinary IP; it uses whatever forwarding entry pe1 has, here the same broken LSP."
  - text: "Because p1 forwards the ping as plain IP, and every core router has a route for pe2's loopback"
    correct: true
    why: "Loopbacks are IGP routes, so the unlabeled packet still finds its way. VPN and Internet destinations aren't in the core's tables."
  - text: "Because LDP isn't needed for traffic between PEs"
    why: "LDP labels are what carry the VPN traffic between PEs. Only packets the core can route as IP survive without them."
```

## LSP ping: an echo request that rides the LSP

**LSP ping** is defined in Request for Comments (RFC) 8029. It sends an **MPLS echo request** down the LSP for one Forwarding Equivalence Class (FEC), such as "LDP's LSP for 10.255.0.4/32". The request is a User Datagram Protocol (UDP) packet to port 3503. It carries a **Target FEC Stack** that says which LSP is being tested, and it is sent with exactly the labels that FEC's traffic gets.

Three details make it a real test:

- The IP destination is an address in **127.0.0.0/8**, the host's own loopback range, not pe2's address. Suppose the label path breaks and some router ends up with the request as a plain IP packet. That router must not route it on to pe2 by the IP route, as the ping did above. A 127/8 destination is never forwarded.
- The IP Time to Live (TTL) is 1, for the same reason: as IP, it can't go any further. The router that has the request passes it to its own control plane, which answers.
- The router that receives it checks the Target FEC Stack: is it really the egress for that FEC? Its **MPLS echo reply**, sent back as ordinary IP, carries a **return code** saying so ("Replying router is an egress for the FEC at stack depth 1"), or saying what is wrong.

You may still meet a third guard in older descriptions and captures. RFC 8029 also required the IP Router Alert option, a flag that asks every router on the way to look inside the packet. RFC 9570 (May 2024) removed it. Any one of the guards is enough to keep the request from traveling on, no implementation that relied on this one had been reported, and Router Alert brings security problems of its own ([RFC 9570 §2.1](https://www.rfc-editor.org/rfc/rfc9570.html#section-2.1) for the first two points, [§1](https://www.rfc-editor.org/rfc/rfc9570.html#section-1) for the security problems, which it takes from RFC 6398).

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

The Target FEC Stack is the heart of the request: it names the LSP, and the egress checks it. It is a list of sub-TLVs: small Type-Length-Value (TLV) fields inside it, one per label in the stack being tested, outermost first, and each sub-TLV type is one kind of FEC (RFC 8029 §3.2). The ones an MPLS VPN operator meets:

| Sub-TLV | FEC | Use it to test |
|---|---|---|
| 1 | LDP IPv4 prefix | the LDP LSP to a PE's loopback, as above |
| 2 | LDP IPv6 prefix | the same for IPv6 |
| 3 | Resource Reservation Protocol (RSVP) IPv4 LSP | an RSVP traffic-engineering tunnel |
| 6 | VPN IPv4 prefix | a customer prefix in a VPN, with its Route Distinguisher |
| 12 | BGP labeled IPv4 prefix | a labeled BGP route, such as an LSP between Autonomous Systems (inter-AS) |
| 16 | Nil FEC | a reserved label (Router Alert, Explicit Null) in the stack, which has no FEC to check |

So "the LSP works" is always "this FEC's LSP works". To test a customer's path, you send a request whose stack has two entries: the LDP FEC of the remote PE, and the VPN IPv4 prefix under it. It carries the two labels the customer's packets get. The egress PE then checks both: that it ends the transport LSP, and that the VPN label it gave out really maps to that prefix in that customer's Virtual Routing and Forwarding (VRF) table.

Three bits in the Global Flags change what the receiver does (§3): **V** asks it to validate the FEC stack at all; **T** asks it to answer only if the TTL expired at it (useful in traceroute); **R** asks it to validate the reverse path, for a bidirectional LSP.

</details>

<details class="deeper"><summary>Going deeper: inside an MPLS echo packet, and the return codes</summary>

After the IP and UDP headers, an MPLS echo request or reply (RFC 8029 §3) has a fixed part:

| Field | Size | Meaning |
|---|---|---|
| Version number | 2 bytes | 1 |
| Global flags | 2 bytes | for example "validate FEC stack" |
| Message type | 1 byte | 1 = echo request, 2 = echo reply |
| Reply mode | 1 byte | 1 = don't reply, 2 = reply by IPv4/IPv6 UDP (the usual), 3 = reply with Router Alert (removed by RFC 9570), 4 = reply via the control channel |
| Return code / subcode | 1 + 1 byte | set in the reply; the subcode is usually the stack depth |
| Sender's handle, sequence number | 4 + 4 bytes | match replies to requests |
| Timestamps sent / received | 8 + 8 bytes | round-trip and one-way timing |

TLV fields follow: the Target FEC Stack (type 1), the Downstream Detailed Mapping (type 20) in traceroute, and Pad. The reply's **return code** is the diagnosis. The ones you meet most:

| Code | Meaning | What it tells you |
|---|---|---|
| 3 | replying router is an egress for the FEC | the LSP works end to end |
| 4 | replying router has no mapping for the FEC | the packet reached a router that has no label binding for it |
| 8 | label switched at stack depth | a traceroute hop forwarded it correctly |
| 9 | label switched but no MPLS forwarding | the hop has the label but can't send it on labeled |
| 10 | mapping for this FEC is not the given label | the upstream router used a label this router didn't give it |
| 11 | no label entry | the incoming label isn't in this router's label forwarding table at all |
| 13 | premature termination, label stack shrank to a single label | the stack shrank to one label before the egress, which ends the ping early; RFC 8029 §4.7 gives a multi-AS Carrier's Carrier VPN as an example |
| 15 | label switched with FEC change | the hop changed the FEC, as a stitching point between two LSPs does |

Why 127/8, of all addresses? The authors considered others and say why they passed on them ([RFC 8029 §2.1](https://www.rfc-editor.org/rfc/rfc8029.html#section-2.1)). Private addresses were no good, because the leading MPLS service is the IPv4 VPN, and VPN customers use private addresses themselves: a lost test packet could land on a customer's machine. IPv4 link-local addresses came closer. But the first router a stray packet reached might own that very address, and some older routers would have forwarded it along their default route. A host drops a packet for 127/8 that arrives from outside, and a router doesn't forward it by default.

Why a whole range, 127.0.0.0/8, and not just 127.0.0.1? Some core routers balance load by hashing on the IP addresses under the labels. RFC 8029 §2.1 notes that the 16 million addresses in 127/8 give room to exercise those equal-cost paths. By choosing different 127/8 destination addresses, LSP traceroute can steer its probes down each equal-cost branch in turn and test every path, not just the one its first probe happened to hash onto (RFC 8029 §3.4 multipath information).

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

The two tools are meant to work as a pair. Ping an FEC from time to time to know that it works, and run the traceroute when the ping fails, to find out where. You could also trace every FEC on a schedule, but RFC 8029 advises caution, because each trace makes every router on the path do extra work ([RFC 8029 §2](https://www.rfc-editor.org/rfc/rfc8029.html#section-2)). The echo requests are handled by the control plane, so a flood of them can be used to overload a router. For that reason the RFC also recommends a rate limit on UDP port 3503, and a check of who may send requests ([RFC 8029 §5](https://www.rfc-editor.org/rfc/rfc8029.html#section-5)).

## BFD for LSPs: keep checking, many times a second

LSP ping is a test an operator runs. To **detect** a broken LSP automatically, as fast as their configured timers allow, routers run Bidirectional Forwarding Detection (BFD) inside it (RFC 5884). The ingress PE sends an LSP ping that carries a BFD discriminator. It tells the egress "this LSP is about to be monitored, and this is my session ID". The egress starts a BFD session for it.

From then on, the ingress sends BFD control packets **in the LSP**, labeled like the traffic. The egress answers either as plain routed IP, or inside an MPLS label stack, for example over a return LSP (RFC 5884 §7). If the packets in the LSP stop arriving, the session goes down after the detection time: the transmit interval times the detect multiplier (RFC 5880 §6.8.4). The ingress can then switch to another path.

Why not simply run LSP ping very often? Because it does too much. Every request makes the egress check the FEC against its control plane. RFC 5884 (June 2010) places LSP ping in the range of tens of seconds or minutes. BFD only asks whether packets still arrive, and its fixed format is easier to build into hardware, so a router can watch more LSPs and notice a failure in less than a second ([RFC 5884 §3.1](https://www.rfc-editor.org/rfc/rfc5884.html#section-3.1)).

What BFD gives up is the FEC check. It can't tell you whether the data plane still matches what the control plane believes. So the RFC uses both: BFD for speed, and an occasional LSP ping beside it to confirm that the LSP still belongs to the right FEC ([RFC 5884 §3.2](https://www.rfc-editor.org/rfc/rfc5884.html#section-3.2)).

```show
title: "Bootstrapping BFD on an LSP"
text: The control packets ride the LSP itself, so they fail exactly when the LSP's traffic would.
simplifies: "FRR 10.4 has no BFD for LSPs, so nothing here is captured: the steps follow RFC 5884 §6–7 and carry no numbers of their own. The reply path is drawn as the reverse of the LSP."
stage:
  nodes:
    pe1: {at: [40, 130], kind: router, label: "ingress"}
    p1: {at: [250, 130], kind: router, label: "p1"}
    p2: {at: [460, 130], kind: router, label: "p2"}
    pe2: {at: [670, 130], kind: router, label: "egress"}
  links: [pe1-p1, p1-p2, p2-pe2]
simulate:
  - caption: "pe1 sends an LSP ping for the FEC with one extra field, the BFD Discriminator TLV (type 15): the number pe1 will use to name this BFD session."
    send:
      - {path: [pe1, p1, p2, pe2], label: "LSP ping + BFD discriminator", color: "#1c7ed6", pdu: {proto: MPLS echo request + BFD, Target FEC: "pe2's loopback", BFD Discrim.: "pe1's session ID"}}
  - caption: "pe2 ties that discriminator to this LSP and must send BFD Control packets to pe1 (RFC 5884 §6). Routed as plain IP, those packets go to pe1 on UDP port 4784."
    send:
      - {path: [pe2, p2, p1, pe1], label: "BFD Control (IP, port 4784)", color: "#2b8a3e", pdu: {proto: BFD Control, Your Discrim.: "pe1's session ID", port: UDP 4784}}
  - caption: "From now on pe1 sends BFD Control packets inside the LSP, with the LSP's label, to a 127/8 address on UDP port 3784, at the interval the two sides agreed."
    send:
      - {path: [pe1, p1, p2, pe2], label: "[LSP label] BFD", color: "#1c7ed6", pdu: {proto: MPLS + BFD Control, label: "the LSP's label", destination: "a 127/8 address", port: UDP 3784}, tag: [label, destination]}
  - caption: "The LSP breaks at p1–p2. When nothing has arrived for the detection time, the agreed interval times the detect multiplier (RFC 5880 §6.8.4), pe2 declares the session down and tells pe1, which can move traffic to another path."
    links: {p1:p2: down}
    send:
      - {from: pe1, to: p1, label: "[LSP label] BFD", color: "#c92a2a"}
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

Why does BFD need LSP ping to introduce it at all? Think of what the egress sees. With penultimate hop popping, the label is already gone when the packet arrives, so nothing on it says which LSP it came through. The discriminator does that job: LSP ping ties the number to a FEC once, and every later BFD packet carries the number ([RFC 5884 §5](https://www.rfc-editor.org/rfc/rfc5884.html#section-5)).

One setting can do harm. When a link fails, fast reroute may already be moving the LSP to a backup path. If BFD's detection time is shorter than that switchover, BFD declares a failure on an LSP that is being repaired. RFC 5884 says to keep the detection interval longer than the switchover time ([RFC 5884 §4](https://www.rfc-editor.org/rfc/rfc5884.html#section-4)).

How fast it detects is the BFD arithmetic from RFC 5880 §6.8.4: the receiver's detection time is the agreed transmit interval times the sender's detect multiplier. Both numbers are configured, and what a platform can sustain depends on whether BFD runs in software or in the forwarding hardware.

</details>

## BGP PIC: converge without counting prefixes

A PE in a large network may carry a million routes learned from BGP: the full Internet table plus VPN routes. Almost all of them use a handful of BGP next hops, the other PEs' loopbacks. In a **flat** forwarding table, each of those million entries holds the full forwarding answer: outgoing interface, next-hop router, labels. When the IGP path to one remote PE changes, the router has to rewrite every route that uses it, one by one. So the outage grows with the number of routes. How long each rewrite takes depends on the platform: software or hardware forwarding table, processor, how updates are batched. There is no single number. What matters is that the total is that time multiplied by a million.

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

The design is written up in an Internet-Draft, *BGP Prefix Independent Convergence* (draft-ietf-rtgwg-bgp-pic, version 24). PIC is internal router behavior: it is a way of building one router's forwarding table. So a single router can gain from it, whatever its neighbors do ([draft-ietf-rtgwg-bgp-pic-24 §7.5](https://www.ietf.org/archive/id/draft-ietf-rtgwg-bgp-pic-24.txt)).

The draft rests PIC on "two pillars" (§2):

- a **shared hierarchical forwarding chain**, in which many prefixes reference common next-hop and path objects;
- a **forwarding plane with several levels of indirection**, so that the hardware itself follows the chain instead of holding a flattened copy.

Its section on PIC core covers "a core link or node" failing while "the BGP next-hop remains reachable" (§6.1).

The situation the first version of the draft describes is a network with thousands of BGP peers and millions of routes, where many destinations can be reached in more than one way. The second path is already there. What takes the time is telling every route about it ([draft-bashandy-rtgwg-bgp-pic-00](https://www.ietf.org/archive/id/draft-bashandy-rtgwg-bgp-pic-00.txt)).

**What it costs.** The hardware has to follow several pointers for each packet, and not every platform can follow that many. Such a platform flattens some of the levels. That means fewer lookups per packet, but more memory and less sharing, so a failure can again touch many entries ([draft-ietf-rtgwg-bgp-pic-24 §2.1.1](https://www.ietf.org/archive/id/draft-ietf-rtgwg-bgp-pic-24.txt)). "Supports PIC" on a data sheet is therefore worth a second question: for how many levels?

**PIC edge** goes one step further, for the failure of the edge node or its link (§6.2). The shared next-hop entry holds a **backup BGP next hop** as well: another PE that advertises the same routes. That needs BGP to deliver more than one path. Normally it doesn't: a new route for a prefix replaces the previous one from the same peer ([RFC 7911 §1](https://www.rfc-editor.org/rfc/rfc7911.html#section-1)). Two common ways round that are Advertisement of Multiple Paths (ADD-PATH), and different Route Distinguishers on each PE in a VPN.

If pe2 itself fails, the IGP soon removes the route to its loopback, or BFD reports it down. The router then flips the shared entry to pe3, before BGP has even noticed the session is gone.

A backup has to exist before the failure. If a prefix has only one exit, PIC edge has nothing to switch to, and that prefix waits for BGP as before.

<details class="deeper"><summary>Going deeper: when only the customer link fails</summary>

Suppose pe2 is healthy, but its link to the customer goes down. If pe2 advertises its own loopback as the next hop, pe1 sees no change at all: the loopback is still reachable, and pe1 keeps sending traffic to pe2 until BGP withdraws the routes.

So pe2 makes the repair itself. It noticed the failure first, and it holds a backup path through pe3. A packet that arrives with pe2's VPN label gets that label swapped for pe3's, and goes on to pe3 ([draft-ietf-rtgwg-bgp-pic-24 §6.2.2](https://www.ietf.org/archive/id/draft-ietf-rtgwg-bgp-pic-24.txt)). The packet takes a detour through the core, but it arrives. Once BGP has converged, pe1 sends to pe3 directly.

The general rule: the router next to the failure can act at once, and a remote router can act only after the IGP or BGP tells it ([draft-ietf-rtgwg-bgp-pic-24 §7.3](https://www.ietf.org/archive/id/draft-ietf-rtgwg-bgp-pic-24.txt)).

</details>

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

BGP PIC was not tested for this reading, so it makes no claim about FRR's support.

You can see the first pillar's building block in the kernel, though: FRR's `zebra` installs next hops as Linux nexthop objects that many routes share. In the data center labs, `ip nexthop show` on a leaf lists a group such as `id 29 group 23/25` (`dc-evpn-multihoming-aliasing-mass-withdraw-frr`), one object that the routes to the other leaves' loopbacks all use. FRR's zebra documentation describes the commands that manage these groups (`zebra nexthop-group keep`, `show nexthop-group rib`). The idea behind it, a repair that doesn't wait for the slow part of convergence, is the same one you can measure in the `mpls-isis-rlfa-failover` lab.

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
answers. `pe1`'s probes to `pe2`'s loopback are labeled: they expire inside the LSP, and Linux drops
an expired labeled packet without sending Time Exceeded, so the core shows only `*`. Both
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
labeled ones (`id 23`, `id 24`) carry the LDP label inside the next hop.

## Reference

- [RFC 4379 §2](https://www.rfc-editor.org/rfc/rfc4379.html#section-2): Kompella (Juniper) and Swallow (Cisco), February 2006: a failed LSP cannot always be detected by the control plane; finding black holes and misrouting; diagnosing control and data planes out of sync; verifying that packets of a FEC end their path at an egress for that FEC; modeled on ping and traceroute
- [RFC 4377 §4.1](https://www.rfc-editor.org/rfc/rfc4377.html#section-4.1): Nadeau, Morrow, Swallow, Allan and Matsushima, OAM Requirements for MPLS Networks, February 2006: why an ICMP ping in an LSP can mislead; detecting defects before customers do
- [RFC 8029](https://www.rfc-editor.org/rfc/rfc8029.html): LSP ping and traceroute, March 2017, obsoletes RFC 4379: 127/8 destinations (§2.1); packet format, global flags V, T, R, and return codes, including 13 and 15 (§3, §3.1); Target FEC Stack sub-TLV types (§3.2); multipath information in the Downstream Detailed Mapping TLV (§3.4); sending an echo request (§4.3); ping and traceroute as a pair (§2); rate limits and source checks (§5); return code 13 and the Carrier's Carrier example (§4.7)
- [RFC 9570 §2.1](https://www.rfc-editor.org/rfc/rfc9570.html#section-2.1): Kompella, Bonica and Mirsky, Deprecating the Use of Router Alert in LSP Ping, May 2024: the option removed from the echo request (§2.1), reply mode 3 removed (§2.2), security problems of the option (§1)
- [RFC 5884](https://www.rfc-editor.org/rfc/rfc5884.html): BFD for MPLS LSPs: BFD compared with LSP ping (§3.1, §3.2); fast reroute and the detection interval (§4); why a discriminator is needed (§5); the egress MUST send a BFD Control packet (§6); BFD Discriminator TLV 15 (§6.1); ports 3784/4784 and 127/8 destinations (§7)
- [RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1): Jork, Atlas and Fang, LDP IGP Synchronization, March 2009: one link without an LDP session is a black hole for label-dependent services
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection; detection time (§6.8.4)
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): ADD-PATH; a new route implicitly replaces the previous one ([§1](https://www.rfc-editor.org/rfc/rfc7911.html#section-1))
- [IETF draft: BGP Prefix Independent Convergence](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/): version 24 (November 2026, Informational); §2 the two pillars, §2.1.1 hierarchical hardware and flattening, §6.1 PIC core, §6.2 PIC edge, §7.2 convergence independent of the number of prefixes, §7.3 local and remote repair, §7.5 incremental deployment ([text of version 24](https://www.ietf.org/archive/id/draft-ietf-rtgwg-bgp-pic-24.txt))
- [draft-bashandy-rtgwg-bgp-pic-00](https://www.ietf.org/archive/id/draft-bashandy-rtgwg-bgp-pic-00.txt): the first individual version, October 2015
- [FRR zebra documentation](https://docs.frrouting.org/en/latest/zebra.html): nexthop groups (`zebra nexthop-group keep`, `show nexthop-group rib`)

## Summary

- A ping between loopbacks can succeed while the label path is broken, because the core can route it as
  plain IP. Customer packets have no such way out.
- LSP ping sends a UDP echo request with the same labels as the traffic, and asks the router at the end
  whether it is the egress for that FEC.
- The request is addressed to 127.0.0.0/8 with an IP TTL of 1, so if it falls out of the label path no
  router forwards it by its IP route.
- LSP traceroute raises the label's TTL one step at a time. Each router reports the label it would send
  next, which shows the hop where the chain breaks.
- BFD inside an LSP detects a failure quickly but doesn't check the FEC. An occasional LSP ping beside it
  does. LSP ping also starts the BFD session, by telling the egress which LSP it belongs to.
- In a flat table, the outage after a path change grows with the number of routes. BGP PIC lets many
  routes share one next-hop entry, so one rewrite moves them all.
- PIC core covers a change on the path to a next hop that stays reachable. PIC edge covers the loss of the
  next hop itself, and it needs a backup path learned beforehand.
- FRR 10.4 has no LSP ping, LSP traceroute or BFD for LSPs.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| OAM | Operations, Administration, and Maintenance: tools that prove a label path works and find where it breaks | Why ping isn't enough on an MPLS network |
| Black hole | A place on the path where packets are dropped while every protocol looks healthy | Why ping isn't enough on an MPLS network |
| MPLS echo request | The UDP packet, to port 3503, that LSP ping sends down the LSP being tested | LSP ping: an echo request that rides the LSP |
| Target FEC Stack | The field that says which LSP is being tested | LSP ping: an echo request that rides the LSP |
| Return code | The number in the reply that says what the answering router found | LSP ping: an echo request that rides the LSP |
| Downstream Detailed Mapping | A router's report of the label it would swap to and the next hop it would use | LSP traceroute: which hop breaks it |
| BFD for LSPs | Control packets sent inside the LSP to detect a break automatically | BFD for LSPs: keep checking, many times a second |
| Detection time | The transmit interval times the detect multiplier | BFD for LSPs: keep checking, many times a second |
| Prefix Independent Convergence (PIC) | A layered forwarding table, so failover time doesn't depend on the number of routes | BGP PIC: converge without counting prefixes |
| PIC core | One shared entry is rewritten when the path to a BGP next hop changes | BGP PIC: converge without counting prefixes |
| PIC edge | The shared entry also holds a backup BGP next hop, for when the edge node fails | BGP PIC: converge without counting prefixes |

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
