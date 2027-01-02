# The BGP finite-state machine and session establishment

## Introduction

**What BGP is.** The Border Gateway Protocol (BGP) is the routing protocol that runs between
separately run networks. Its job, in the words of its specification, is to exchange *network
reachability information* with other BGP systems: which addresses a network can reach, and through
which other networks (Request for Comments (RFC) 4271 §1). It is the protocol the Internet's networks use between each
other today, and the one this whole module is about.

**The problem it solves.** Inside one organization, an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS) floods a full map of every link to every router. Between two separate organizations that won't work. Each organization is an **Autonomous System (AS)**, identified by an **Autonomous System Number (ASN)** such as `65001`. Operators have little reason to hand their internal maps to another AS. They still need two things at the border: control over which routes go in and out, and a way to stop routing loops.

**The answer: a path vector.** BGP version 4 (RFC 4271) is a **path-vector** protocol. Every route carries the ordered list of ASNs it has crossed, the `AS_PATH`. If a router sees its own ASN in that list, the route has come back to where it started, so the router rejects it.

Think of international mail: each country stamps a mailbag at its border, so a bag that returns with your own stamp has gone in a circle. The analogy stops at the data plane: BGP stamps *route advertisements*, not user packets.

**Where it came from.** BGP replaced the Exterior Gateway Protocol (EGP). EGP's 1982
description says it was meant for networks joined like a tree, with no cycles, and couldn't carry
enough information to prevent routing loops if cycles existed (RFC 827). Its 1984 specification
expected it to evolve beyond tree-shaped topologies one day (RFC 904). By 1989 the US research
backbone, the National Science Foundation Network (NSFNET), had regional networks with "backdoor"
links to each other, so the tree had cycles. That February, Yakov Rekhter of International Business Machines (IBM) listed what went
wrong: EGP couldn't mark one path as primary and another as backup, and a regional could announce
another's networks as zero distance away and create a black hole. He called EGP an interim measure
(RFC 1092).

BGP was sketched over lunch at an Internet Engineering Task Force (IETF) meeting that year by Kirk
Lougheed of Cisco and Rekhter, on napkins, which is why it is still called the "two-napkin protocol"
(Computer History Museum; Cisco's own retelling adds Len Bosack to the table). It became RFC 1105 in
June 1989. Its key idea is the one above: exchange the list of ASes a route crosses, enough to build a
graph of AS connectivity from which routing loops can be pruned (RFC 1105 §1). BGP-4 (RFC 1654 in
1994, now RFC 4271 from 2006) added support for classless routing (RFC 1654 §1), and is the version in
use today.

**Where it's used today.** BGP is how separate networks exchange routes on the Internet. Internet
Service Providers (ISPs) run it at their borders, and so does any network with its own routing policy
and more than one provider: that is when a network needs its own AS (RFC 1930 §4, §5). It also
carries Virtual Private Networks (VPNs). In a BGP/MPLS Internet Protocol (IP) VPN, a provider's edge routers send each
customer's routes to each other with BGP, and Multiprotocol Label Switching (MPLS) tunnels the
packets across the backbone (RFC 4364); the `mpls-reading-l3vpn-architecture` lesson and the
`mpls-l3vpn-*` labs build one.

Ethernet VPN (EVPN) uses BGP for layer-2 and layer-3 VPNs (RFC 7432),
and data centers use it as the overlay across their fabrics (RFC 8365; `dc-reading-vxlan-evpn-l2`).
Operators of data centers with over one hundred thousand servers run BGP as their only routing
protocol (RFC 7938; `dc-reading-clos-underlay`), and `platform-kubernetes-bgp-fabric` has a
Kubernetes cluster announce its services into such a fabric.

**Where this lab fits.** This is the first hands-on BGP lab, and the first of four in the eBGP
fundamentals series. Before anything else, two routers have to agree to talk: you bring up one
session between two ASes and watch it climb the protocol's state machine, message by message. The
next labs keep this session and build on it: `timers-liveness` asks how a router notices its peer is
gone, and `export-rib` and `import-rfc8212` decide which routes cross the session.

## Before you start

<!-- only: srl -->
- `routing-static`: Internet Protocol (IP) forwarding, longest-prefix match, and reading packet captures.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: Internet Protocol (IP) forwarding, longest-prefix match, and reading packet captures.
<!-- /only -->
- The Transmission Control Protocol (TCP) handshake: a Synchronize (SYN) packet is answered by a SYN-ACK when something listens on the port, and by a Reset (RST) when nothing does.
- No earlier Border Gateway Protocol (BGP) lab. The BGP basics lesson introduces the ideas, and this lab explains each one again as it needs it.

## Scenario

<!-- only: srl -->
Two independent networks — **Autonomous System (AS) 65001** (`r1`) and **AS 65002** (`r2`) — run Nokia SR Linux and connect over a point-to-point `/31` peering link (`r1–r2`). Every interface is up, so `r1` can ping `r2` across `10.0.12.0/31`, but no Border Gateway Protocol (BGP) is configured yet. Your job is to bring up an External Border Gateway Protocol (eBGP) session and watch how two peers negotiate parameters on the wire.
<!-- /only -->
<!-- only: frr -->
Two independent networks — **Autonomous System (AS) 65001** (`r1`) and **AS 65002** (`r2`) — run FRRouting (FRR) on Linux and connect over a point-to-point `/31` peering link (`r1–r2`). Every interface is up, so `r1` can ping `r2` across `10.0.12.0/31`, but no Border Gateway Protocol (BGP) is configured yet. Your job is to bring up an External Border Gateway Protocol (eBGP) session and watch how two peers negotiate parameters on the wire.
<!-- /only -->

| Node | Platform | Role / AS | Loopback | Peering interface |
|---|---|---|---|---|
<!-- only: srl -->
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Border router, AS 65001 | `10.255.0.1/32` (`lo`) | `eth1` `10.0.12.0/31` → `r2` |
| `r2` | FRR | Border router, AS 65002 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.12.1/31` → `r1` |
<!-- /only -->

## Concepts for this lab

**Sessions are configured, not discovered.** OSPF and IS-IS find their neighbors by themselves, with multicast. BGP doesn't. You configure each peer's IP address and ASN by hand.

<!-- only: srl -->
The two routers then open a **Transmission Control Protocol (TCP)** connection to port **179** (RFC 4271 §1). TCP takes care of delivery, ordering and retransmission, so BGP stays quiet once both sides are in sync. By default on SR Linux, eBGP sends its packets with an IP Time to Live (TTL) of `1` (Nokia's BGP documentation). So an eBGP session only forms across a directly connected link, unless you configure multihop.
<!-- /only -->
<!-- only: frr -->
The two routers then open a **Transmission Control Protocol (TCP)** connection to port **179** (RFC 4271 §1). TCP takes care of delivery, ordering and retransmission, so BGP stays quiet once both sides are in sync. By default, eBGP sends its packets with an IP Time to Live (TTL) of `1`; Nokia's SR Linux documentation states it, and the FRR BGP documentation says a session to a neighbor that isn't directly connected won't establish unless you enable ebgp-multihop. So an eBGP session only forms across a directly connected link, unless you configure multihop.
<!-- /only -->

**Every message starts the same way.** Each BGP message begins with the same **19-byte common header**: a 16-byte `Marker` (all `0xff`), a 2-byte total `Length` and a 1-byte `Type` (RFC 4271 §4.1). The type says which of the four messages that RFC 4271 defines follows:

| Type | Message | What it's for |
|---|---|---|
| `1` | `OPEN` | the first message on a new session: who I am, and what I support |
| `2` | `UPDATE` | routes to add or withdraw |
| `3` | `NOTIFICATION` | an error; the sender then closes the session |
| `4` | `KEEPALIVE` | "I'm still here" |

```figure
type: header
title: BGP common header, the start of every BGP message
note: "Layout from RFC 4271 §4.1."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, about: "Total message length in bytes, header included"}
  - {name: Type, bits: 8, about: "Message type: 1 OPEN, 2 UPDATE, 3 NOTIFICATION, 4 KEEPALIVE", highlight: true}
```

**The `OPEN` message.** Right after TCP connects, each peer introduces itself with an **`OPEN`** message (RFC 4271 §4.2). Its body has six fields. The list after the figure explains five of them. The sixth, Optional Parameters Length, only gives the size of the last:

<!-- only: srl -->
```figure
type: header
title: BGP OPEN message body, sent by r1
note: "Layout from RFC 4271 §4.2."
fields:
  - {name: Version, bits: 8, value: 4, about: "BGP protocol version, always 4"}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65001, about: "The sender's AS number (23456 if it needs 4 bytes)", highlight: true}
  - {name: Hold Time, bits: 16, value: 90, about: "Seconds the sender proposes to wait between messages"}
  - {name: BGP Identifier, bits: 32, value: "10.255.0.1", about: "The sender's router ID", highlight: true}
  - {name: Optional Parameters Length, short: Opt Parm Len, bits: 8, about: "Length in bytes of the optional parameters"}
  - {name: Optional Parameters, bits: var, about: "Capabilities the sender supports, as type-length-value entries"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: BGP OPEN message body, sent by r1
note: "Layout from RFC 4271 §4.2."
fields:
  - {name: Version, bits: 8, value: 4, about: "BGP protocol version, always 4"}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65001, about: "The sender's AS number (23456 if it needs 4 bytes)", highlight: true}
  - {name: Hold Time, bits: 16, value: 180, about: "Seconds the sender proposes to wait between messages"}
  - {name: BGP Identifier, bits: 32, value: "10.255.0.1", about: "The sender's router ID", highlight: true}
  - {name: Optional Parameters Length, short: Opt Parm Len, bits: 8, about: "Length in bytes of the optional parameters"}
  - {name: Optional Parameters, bits: var, about: "Capabilities the sender supports, as type-length-value entries"}
```
<!-- /only -->

- **Version (`4`):** BGP-4.
- **My AS (16 bits):** the sender's ASN. A sender whose ASN needs 4 bytes (above `65535`) puts `23456` (`AS_TRANS`) here.
<!-- only: srl -->
- **Hold Time (16 bits):** the longest the sender proposes to wait between messages, in seconds (`90` s by default on SR Linux).
<!-- /only -->
<!-- only: frr -->
- **Hold Time (16 bits):** the longest the sender proposes to wait between messages, in seconds (`180` s by default on FRR with `frr defaults traditional`; RFC 4271 suggests `90`).
<!-- /only -->
- **BGP Identifier (32 bits):** the sender's unique router ID (`10.255.0.1` on `r1`, `10.255.0.2` on `r2`).
- **Optional Parameters:** the **Capabilities** the sender supports (RFC 5492), each coded as a Type-Length-Value (TLV) entry. Examples: `MP_BGP` (Code `1`, Multiprotocol Extensions), `ROUTE_REFRESH` (Code `2`), `GRACEFUL_RESTART` (Code `64`) and `4-OCTET_ASN` (Code `65`, RFC 6793).

<!-- only: srl -->
**What each router checks.** On `r1–r2`, `r1` sends `Version = 4`, `My AS = 65001`, `Hold Time = 90`, `BGP Identifier = 10.255.0.1` and its capability list. `r2` answers with `My AS = 65002`, `Hold Time = 90` and `BGP Identifier = 10.255.0.2`. Each router then asks three questions about the `OPEN` it received:
<!-- /only -->
<!-- only: frr -->
**What each router checks.** On `r1–r2`, `r1` sends `Version = 4`, `My AS = 65001`, `Hold Time = 180`, `BGP Identifier = 10.255.0.1` and its capability list. `r2` answers with `My AS = 65002`, `Hold Time = 180` and `BGP Identifier = 10.255.0.2`. Each router then asks three questions about the `OPEN` it received:
<!-- /only -->

<!-- only: srl -->
1. Does `My AS` match the `peer-as` I configured for this neighbor?
<!-- /only -->
<!-- only: frr -->
1. Does `My AS` match the `remote-as` I configured for this neighbor?
<!-- /only -->
2. Is the remote `BGP Identifier` non-zero, and (inside one AS) different from my own?
3. Which capabilities do we both advertise? Only those get used.

A capability that only one side supports is simply not used. If a router *requires* it, it refuses the session with `NOTIFICATION` Code `2`, Subcode `7` (RFC 5492 §3, §5).

**When something is wrong.** A router that finds a fatal error sends a `NOTIFICATION` message. It carries an Error Code, an Error Subcode and the offending bytes. The router then closes TCP at once and drops back to `Idle`. A mismatched ASN, for example, is Code `2`, Subcode `2` (Bad Peer AS). An operator shutdown is Code `6`, Subcode `2` (Administrative Shutdown, RFC 4486).

<!-- only: srl -->
Here is what a fatal error looks like on the wire. Suppose `r2` had been told to expect AS 65009 on this session:
<!-- /only -->
<!-- only: frr -->
Here is what a fatal error looks like on the wire. Suppose `r2` had been configured with `remote-as 65009` on this session:
<!-- /only -->

<!-- only: srl -->
```show
title: A wrong peer AS ends the session with a NOTIFICATION
text: A what-if, not this lab's configuration. We ran it once with r2 expecting AS 65009 while r1 is AS 65001.
simplifies: TCP's SYN-ACK, ACK and FIN segments are left out; times count from r2's commit.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-fsm-session, VM run with peer-as 65009 on r2, capture on r1 e1-1"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (expects 65009)"}]
start: {mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}}
simulate:
  - caption: "r2 commits peer-as 65009. The session that is up no longer matches r2's configuration, so r2 closes it with NOTIFICATION code 6, subcode 6: Cease, Other Configuration Change."
    send: [{from: r2, to: r1, label: "close: config changed (NOTIF 6/6)", time: "0 ms", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 6 (Other Config Change)}}]
    mark: {r1: {text: "down (Idle)", tone: muted}, r2: {text: "down (Idle)", tone: muted}}
  - caption: "Both dial again at once. On the connection r1 opened, r1 sends its OPEN: My AS 65001, Hold Time 90, BGP Identifier 10.255.0.1."
    send:
      - {from: r1, to: r2, label: "TCP SYN to port 179", time: "+2.5 ms", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "OPEN: I am AS 65001", time: "+5.2 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}, tag: [My AS]}
    mark: {r1: {text: "sent OPEN (OpenSent)", tone: info}}
  - caption: "r2 compares My AS, 65001, with the 65009 it now expects. They differ, so r2 refuses: NOTIFICATION code 2, subcode 2, Bad Peer AS. Then it closes TCP."
    send: [{from: r2, to: r1, label: "refused: Bad Peer AS (NOTIF 2/2)", time: "+11.5 ms", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 2 (OPEN Message Error), Subcode: 2 (Bad Peer AS)}}]
    mark: {r1: {text: "refused (Idle)", tone: bad}, r2: {text: "wrong AS (Idle)", tone: bad}}
  - caption: "The connection r2 opened meets the same fate 4.5 ms later: r1's OPEN arrives on it, and r2 answers with the same NOTIFICATION 2/2. No routes were exchanged."
    send:
      - {from: r1, to: r2, label: "OPEN: I am AS 65001", time: "+14.4 ms", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "refused: Bad Peer AS (NOTIF 2/2)", time: "+16.0 ms", color: "#c92a2a"}
  - caption: "29 s later both try again, and fail the same way. In this run r2 had sent five of these NOTIFICATIONs within 30 s. A configuration error never fixes itself; the session stays down."
    send:
      - {from: r1, to: r2, label: "OPEN: I am AS 65001", time: "+29.3 s", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "refused: Bad Peer AS (NOTIF 2/2)", time: "+29.3 s", color: "#c92a2a"}
    mark: {r1: {text: "retrying (Active)", tone: warn}, r2: {text: "retrying (Active)", tone: warn}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A wrong peer AS ends the session with a NOTIFICATION
text: Simulated. A what-if, not this lab's configuration. r2 expects AS 65009 but r1 is AS 65001.
start:
  ports: {r1:eth1: {text: OpenSent, tone: info}, r2:eth1: {text: OpenSent, tone: info}}
simulate:
  - caption: TCP is up and r1 sends its OPEN with My AS 65001, Hold Time 180 and BGP Identifier 10.255.0.1.
    send: [{from: r1, to: r2, label: "OPEN AS65001", color: "#1c7ed6"}]
  - caption: r2 compares My AS with its configured remote-as, 65009. They differ, so r2 answers with NOTIFICATION code 2, subcode 2, Bad Peer AS.
    send: [{from: r2, to: r1, label: "NOTIFICATION 2/2 Bad Peer AS", color: "#c92a2a"}]
  - caption: Both sides close TCP at once and drop back to Idle. No routes were exchanged. r1 will try again after its retry timer.
    ports: {r1:eth1: {text: Idle, tone: bad}, r2:eth1: {text: Idle, tone: bad}}
```
<!-- /only -->

**The state machine.** Before any routes move, both peers walk through BGP's six-state **Finite State Machine (FSM)** (RFC 4271 §8). The next section steps through it. Two routers can also both dial at the same moment; BGP has a tie-break rule for that, and you'll predict it below.

<!-- only: srl -->
**Where you'll see it.** In `show network-instance default protocols bgp neighbor`, a healthy session reads `established`, with a climbing `Uptime` and the `[Rx/Active/Tx]` prefix counters (routes received, active and sent). A misconfigured or unreachable peer stays stuck in `active` or `connect`, with zero uptime. For the full wire formats and the `NOTIFICATION` code table, see `bgp-reading-sessions-and-ribs`.
<!-- /only -->
<!-- only: frr -->
**Where you'll see it.** In FRR's `show bgp summary`, a healthy session shows a climbing `Up/Down` time, and a prefix count (or a word in brackets) under `State/PfxRcd`. A misconfigured or unreachable peer shows `never`, and a state such as `Active` or `Connect` in that column. For the full wire formats and the `NOTIFICATION` code table, see `bgp-reading-sessions-and-ribs`.
<!-- /only -->

## How a BGP session comes up

These are the six states of the BGP FSM (RFC 4271 §8). `r1` and `r2` walk through them before any routes move over TCP port `179`:

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Connect: start
  Connect --> Active: TCP fails (in practice)
  Active --> Connect: retry timer
  Connect --> OpenSent: TCP up / send OPEN
  Active --> OpenSent: TCP up / send OPEN
  OpenSent --> OpenConfirm: valid OPEN / send KEEPALIVE
  OpenConfirm --> Established: rx KEEPALIVE
```

<!-- only: srl -->
The arrow from Connect to Active shows what SR Linux and FRRouting (FRR) do. The RFC's own machine goes from Connect to Idle when TCP fails, unless its optional DelayOpen timer, which holds back the BGP OPEN message, is running (RFC 4271 §8.2.2).
<!-- /only -->
<!-- only: frr -->
The arrow from Connect to Active shows what FRR does. The RFC's own machine goes from Connect to Idle when TCP fails, unless its optional DelayOpen timer, which holds back the BGP OPEN message, is running (RFC 4271 §8.2.2).
<!-- /only -->

When `r1` (`10.0.12.0`) tries to peer with `r2` (`10.0.12.1`), each state tells you where the handshake stands:

- **Idle:** BGP is down or waiting for a start event and refuses incoming connections.
- **Connect:** `r1` sends a TCP Synchronize (SYN) to `10.0.12.1:179` and waits for the handshake to finish.
<!-- only: srl -->
- **Active:** TCP failed (for example, `r2` isn't listening yet). `r1` listens while it waits for the `ConnectRetry` timer (default 120 seconds, RFC 4271 §10), then tries again. A peer stuck in `Active` often means missing config, a firewall, or broken reachability.
<!-- /only -->
<!-- only: frr -->
- **Active:** TCP failed (for example, `r2` isn't listening yet). `r1` listens while it waits for the `ConnectRetry` timer, then tries again. RFC 4271 §10 suggests 120 seconds, but FRR uses 30 (`BGP Connect Retry Timer in Seconds: 30` in `show bgp neighbors`), so `r1` tries again every 30 seconds. A peer stuck in `Active` often means missing config, a firewall, or broken reachability.
<!-- /only -->
- **OpenSent:** TCP is up. `r1` sent an `OPEN` carrying AS `65001`, its proposed Hold Time, router-id `10.255.0.1` and its capabilities. Now it waits for `r2`'s `OPEN`.
<!-- only: srl -->
- **OpenConfirm:** `r1` checked `r2`'s `OPEN` (it matches `peer-as 65002`, has a valid Hold Time and a different router-id) and sent a `KEEPALIVE`. Now it waits for `r2`'s `KEEPALIVE`, or a `NOTIFICATION` error.
<!-- /only -->
<!-- only: frr -->
- **OpenConfirm:** `r1` checked `r2`'s `OPEN` (it matches `remote-as 65002`, has a valid Hold Time and a different router-id) and sent a `KEEPALIVE`. Now it waits for `r2`'s `KEEPALIVE`, or a `NOTIFICATION` error.
<!-- /only -->
- **Established:** both sides have confirmed. `UPDATE` messages can now flow.

Step through those states on the `r1–r2` link once both routers are configured; the chip at each end is that router's state:

<!-- only: srl -->
```show
title: eBGP session establishment (TCP, OPEN, KEEPALIVE)
text: Simulate traces the FSM handshake between AS65001 (r1) and AS65002 (r2).
start:
  ports:
    r1:e1-1: {text: Connect, tone: muted}
    r2:e1-1: {text: Active, tone: muted}
simulate:
  - caption: r1 opens a TCP connection with destination address 10.0.12.1 and destination port 179. r2 is listening, so it answers with SYN-ACK and the TCP handshake completes.
    send:
      - {from: r1, to: r2, label: "TCP SYN :179", speed: 500, color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Dst port: "179"}}
      - {from: r2, to: r1, label: "TCP SYN-ACK", speed: 500, color: "#1c7ed6", at: 0.6, pdu: {proto: TCP SYN-ACK, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Source port: "179"}}
  - caption: With TCP up, each side sends an OPEN with its AS number, proposed Hold Time and router-id, and moves to OpenSent to wait for the other's.
    send:
      - {from: r1, to: r2, label: "OPEN AS65001 (id .1)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}}
      - {from: r2, to: r1, label: "OPEN AS65002 (id .2)", color: "#1c7ed6", at: 0.4, pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}}
    ports:
      r1:e1-1: {text: OpenSent, tone: warn}
      r2:e1-1: {text: OpenSent, tone: warn}
  - caption: Each OPEN matches what the other expects (the peer AS, a valid Hold Time, a different router-id), so each answers with a KEEPALIVE and moves to OpenConfirm.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.2, pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
    ports:
      r1:e1-1: {text: OpenConfirm, tone: warn}
      r2:e1-1: {text: OpenConfirm, tone: warn}
  - caption: Receiving the other's KEEPALIVE moves both to Established. Now UPDATEs can flow; here each has nothing to advertise yet, so each sends an End-of-RIB marker, an empty UPDATE meaning "that's all I have".
    send:
      - {from: r1, to: r2, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Withdrawn: none, NLRI: none (End-of-RIB)}}
      - {from: r2, to: r1, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", at: 0.3, pdu: {proto: BGP UPDATE, Withdrawn: none, NLRI: none (End-of-RIB)}}
    ports:
      r1:e1-1: {text: Established, tone: ok}
      r2:e1-1: {text: Established, tone: ok}
```

The same handshake as we captured it after Task 2, message by message, with each router's state:

```show
title: "The handshake on the wire: 20 ms from SYN to Established"
text: The first session after Task 2. In this run only r1 dialed, so there was one connection.
simplifies: TCP's ACK-only segments and the second KEEPALIVE each router sent are left out; times count from r1's SYN.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-fsm-session, Task 2, capture on r1 e1-1"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
start: {mark: {r1: {text: "dialing (Connect)", tone: muted}, r2: {text: "listening on 179", tone: muted}}}
simulate:
  - caption: "r1 opens TCP from port 43237 to r2's port 179, and r2 accepts. TCP is up after one round trip, 2.4 ms here."
    send:
      - {from: r1, to: r2, label: "TCP SYN to port 179", time: "0 ms", color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Source port: "43237", Dst port: "179"}, tag: [Dst port]}
      - {from: r2, to: r1, label: "TCP SYN-ACK", time: "+2.4 ms", color: "#1c7ed6"}
  - caption: "Each side sends an OPEN: its AS number, the Hold Time it proposes and its BGP Identifier. Both propose 90 s, SR Linux's default."
    send:
      - {from: r1, to: r2, label: "OPEN: AS 65001, hold 90 s", time: "+7.7 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}, tag: [My AS, BGP ID]}
      - {from: r2, to: r1, label: "OPEN: AS 65002, hold 90 s", time: "+8.3 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}, tag: [My AS, BGP ID]}
    mark: {r1: {text: OpenSent, tone: info}, r2: {text: OpenSent, tone: info}}
  - caption: "Each OPEN matches what the other side expects, so each answers with a KEEPALIVE: \"yes, agreed\"."
    send:
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+9.6 ms", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+19.5 ms", color: "#2b8a3e"}
    mark: {r1: {text: OpenConfirm, tone: warn}, r2: {text: OpenConfirm, tone: warn}}
  - caption: "Each KEEPALIVE that arrives moves its receiver to Established, about 20 ms after the SYN."
    mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}
  - caption: "Neither router has anything to advertise yet, so each sends only an empty UPDATE, the End-of-RIB marker: \"that's all I have\"."
    send:
      - {from: r1, to: r2, label: "End-of-RIB (empty UPDATE)", time: "+4.0 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Length: 23 bytes, NLRI: none (End-of-RIB)}}
      - {from: r2, to: r1, label: "End-of-RIB (empty UPDATE)", time: "+5.5 s", color: "#2b8a3e"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: eBGP session establishment (TCP, OPEN, KEEPALIVE)
text: Simulate traces the FSM handshake between AS65001 (r1) and AS65002 (r2).
start:
  ports:
    r1:eth1: {text: Connect, tone: muted}
    r2:eth1: {text: Active, tone: muted}
simulate:
  - caption: r1 opens a TCP connection with destination address 10.0.12.1 and destination port 179. r2 is listening, so it answers with SYN-ACK and the TCP handshake completes.
    send:
      - {from: r1, to: r2, label: "TCP SYN :179", speed: 500, color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Dst port: "179"}}
      - {from: r2, to: r1, label: "TCP SYN-ACK", speed: 500, color: "#1c7ed6", at: 0.6, pdu: {proto: TCP SYN-ACK, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Source port: "179"}}
  - caption: With TCP up, each side sends an OPEN with its AS number, proposed Hold Time and router-id, and moves to OpenSent to wait for the other's.
    send:
      - {from: r1, to: r2, label: "OPEN AS65001 (id .1)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 180 s, BGP ID: 10.255.0.1}}
      - {from: r2, to: r1, label: "OPEN AS65002 (id .2)", color: "#1c7ed6", at: 0.4, pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 180 s, BGP ID: 10.255.0.2}}
    ports:
      r1:eth1: {text: OpenSent, tone: warn}
      r2:eth1: {text: OpenSent, tone: warn}
  - caption: Each OPEN matches what the other expects (the peer AS, a valid Hold Time, a different router-id), so each answers with a KEEPALIVE and moves to OpenConfirm.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.2, pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
    ports:
      r1:eth1: {text: OpenConfirm, tone: warn}
      r2:eth1: {text: OpenConfirm, tone: warn}
  - caption: Receiving the other's KEEPALIVE moves both to Established. Now UPDATEs can flow; here each has nothing to advertise yet, so each sends an End-of-RIB marker, an empty UPDATE meaning "that's all I have".
    send:
      - {from: r1, to: r2, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Withdrawn: none, NLRI: none (End-of-RIB)}}
      - {from: r2, to: r1, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", at: 0.3, pdu: {proto: BGP UPDATE, Withdrawn: none, NLRI: none (End-of-RIB)}}
    ports:
      r1:eth1: {text: Established, tone: ok}
      r2:eth1: {text: Established, tone: ok}
```
<!-- /only -->

**Predict:** After you configure BGP on `r1` alone (before touching `r2`), which FSM state will `r1` sit in? Once both routers are configured, they may both open TCP at once and end up with two connections for one session. Which router's connection do you think survives, and what could the tie-break be based on?

<!-- only: srl -->
**Task 1.** On `r1`, configure BGP in the `default` network-instance (SR Linux's name for a routing instance) for AS 65001 with router-id `10.255.0.1`. Enable Internet Protocol version 4 (IPv4) unicast (`ipv4-unicast`), create peer-group `ebgp` (a template of settings that its neighbors share) with `peer-as 65002`, and add neighbor `10.0.12.1` to it:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1`, configure BGP for AS 65001 with router-id `10.255.0.1`. Create peer group `ebgp` (a template of settings that its neighbors share) with `remote-as 65002`, and add neighbor `10.0.12.1` to it. With `frr defaults traditional`, every IPv4 neighbor is active for Internet Protocol version 4 (IPv4) unicast without another line:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols bgp autonomous-system 65001
set / network-instance default protocols bgp router-id 10.255.0.1
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group ebgp peer-as 65002
set / network-instance default protocols bgp neighbor 10.0.12.1 peer-group ebgp
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router bgp 65001
 bgp router-id 10.255.0.1
 neighbor ebgp peer-group
 neighbor ebgp remote-as 65002
 neighbor 10.0.12.1 peer-group ebgp
end
show bgp summary
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp router-id 10.255.0.1
     neighbor 10.0.12.1 remote-as 65002
     address-family ipv4 unicast
      neighbor 10.0.12.1 activate
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    set routing-options autonomous-system 65001
    set routing-options router-id 10.255.0.1
    set protocols bgp group ebgp type external
    set protocols bgp group ebgp peer-as 65002
    set protocols bgp group ebgp neighbor 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: |
    /configure router "Base" autonomous-system 65001
    /configure router "Base" router-id 10.255.0.1
    /configure router "Base" bgp group "ebgp" peer-as 65002
    /configure router "Base" bgp neighbor "10.0.12.1" group "ebgp"
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp router-id 10.255.0.1
     neighbor 10.0.12.1 remote-as 65002
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    set routing-options router-id 10.255.0.1
    set routing-options autonomous-system 65001
    set protocols bgp group ebgp type external
    set protocols bgp group ebgp peer-as 65002
    set protocols bgp group ebgp neighbor 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: |
    config router
        autonomous-system 65001
        router-id 10.255.0.1
        bgp
            group "ebgp"
                peer-as 65002
                neighbor 10.0.12.1
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/bgp-unicast-routing-protocols.html
```
<!-- /only -->

<!-- only: srl -->
**Task 2.** Configure the mirror image on `r2` (AS 65002, router-id `10.255.0.2`, `peer-as 65001`, neighbor `10.0.12.0`):
<!-- /only -->
<!-- only: frr -->
`r1` alone can't finish the handshake: `10.0.12.1` shows `never` under `Up/Down` and `Active` under
`State/PfxRcd`.
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols bgp autonomous-system 65002
set / network-instance default protocols bgp router-id 10.255.0.2
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group ebgp peer-as 65001
set / network-instance default protocols bgp neighbor 10.0.12.0 peer-group ebgp
commit now
```
<!-- /only -->
<!-- only: frr -->
**Task 2.** Configure the mirror image on `r2` (AS 65002, router-id `10.255.0.2`, `remote-as 65001`, neighbor `10.0.12.0`):

```on:r2
configure terminal
router bgp 65002
 bgp router-id 10.255.0.2
 neighbor ebgp peer-group
 neighbor ebgp remote-as 65001
 neighbor 10.0.12.0 peer-group ebgp
end
```
<!-- /only -->

Verify the session state, transport ports, and capabilities on `r1`:

<!-- only: srl -->
```on:r1
show network-instance default protocols bgp neighbor
info from state network-instance default protocols bgp neighbor 10.0.12.1 transport
info from state network-instance default protocols bgp neighbor 10.0.12.1 advertised-capabilities
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show bgp summary
show bgp neighbors 10.0.12.1
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp ipv4 unicast neighbors 10.0.12.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show bgp neighbor 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: |
    show router bgp summary all
    show router bgp neighbor 10.0.12.1
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp neighbors 10.0.12.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.0.12.1
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

<!-- only: srl -->
You should see `10.0.12.1` in `established` with `[0/0/0]` under `[Rx/Active/Tx]` and capabilities `[ ROUTE_REFRESH, 4-OCTET_ASN, MP_BGP, GRACEFUL_RESTART ]`:
<!-- /only -->
<!-- only: frr -->
You should see `10.0.12.1` with an `Up/Down` time and `(Policy)` under `State/PfxRcd` and `PfxSnt`:
<!-- /only -->

<!-- only: srl -->
```text
+-----------+-----------+-------+-------+---------+-------------+--------------+--------------+----------------+
| Net-Inst  | Peer      | Group | Flags | Peer-AS | State       | Uptime       | AFI/SAFI     | [Rx/Active/Tx] |
+===========+===========+=======+=======+=========+=============+==============+==============+================+
| default   | 10.0.12.1 | ebgp  | S     | 65002   | established | 0d:0h:0m:35s | ipv4-unicast | [0/0/0]        |
+-----------+-----------+-------+-------+---------+-------------+--------------+--------------+----------------+
```
<!-- /only -->
<!-- only: frr -->
```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002         3         3        0    0    0 00:00:10     (Policy) (Policy) N/A
```
<!-- /only -->

Each column of that table:

| Column | Here | What it tells you |
|---|---|---|
<!-- only: srl -->
| `Net-Inst` | `default` | the routing instance |
| `Peer`, `Peer-AS` | `10.0.12.1`, `65002` | the remote neighbor and its AS |
| `Group` | `ebgp` | the peer-group template |
| `Flags` | `S` | the flag shown for this hand-configured neighbor |
| `State`, `Uptime` | `established`, `0d:0h:0m:35s` | the FSM state, and how long it has stayed `established` |
| `AFI/SAFI` | `ipv4-unicast` | the negotiated address family (Address Family Identifier / Subsequent Address Family Identifier) |
| `[Rx/Active/Tx]` | `[0/0/0]` | routes received into `Adj-RIB-In`, active in `Loc-RIB`, and transmitted from `Adj-RIB-Out` |
<!-- /only -->
<!-- only: frr -->
| `Neighbor`, `AS` | `10.0.12.1`, `65002` | the remote peer and its AS |
| `V` | `4` | the BGP version |
| `MsgRcvd`, `MsgSent` | `3`, `3` | messages each way (here one `OPEN`, one `KEEPALIVE` and one `UPDATE`) |
| `TblVer` | `0` | the version of the BGP table last sent to this peer |
| `InQ`, `OutQ` | `0`, `0` | messages waiting to be processed or sent |
| `Up/Down` | `00:00:10` | how long the session has been in its current state |
| `State/PfxRcd` | `(Policy)` | the FSM state while the session is down; once it's `Established`, the number of prefixes accepted from the peer |
| `PfxSnt` | `(Policy)` | prefixes sent |
<!-- /only -->

<!-- only: srl -->
`Adj-RIB-In`, `Loc-RIB` and `Adj-RIB-Out` are each a Routing Information Base (RIB): a table of routes. `bgp-ebgp-fundamentals-export-rib` explains them. Here all three counts are `0`.
<!-- /only -->
<!-- only: frr -->
`(Policy)` is FRR applying RFC 8212. An eBGP session with no import or export policy exchanges no
routes at all, so a new peer can't leak or accept the whole table by accident. The session is up;
routes will flow once `bgp-ebgp-fundamentals-export-rib-frr` and
`bgp-ebgp-fundamentals-import-rfc8212-frr` add policies.
<!-- /only -->

<!-- only: srl -->
Open **Capture** on `r1–r2` and pick the **BGP** preset. Then run `tools network-instance default protocols bgp neighbor 10.0.12.1 reset-peer` on `r1`. The reset makes both routers send a fresh `OPEN`, so you can inspect its fields: **My AS**, **Hold Time**, **BGP Identifier** and **Capabilities**.
<!-- /only -->
<!-- only: frr -->
`show bgp neighbors 10.0.12.1` gives the detail behind that line:

```text
  BGP version 4, remote router ID 10.255.0.2, local router ID 10.255.0.1
  BGP state = Established, up for 00:00:11
  Hold time is 180 seconds, keepalive interval is 60 seconds
  Neighbor capabilities:
    4 Byte AS: advertised and received
    Extended Message: advertised and received
    Route refresh: advertised and received
    Enhanced Route Refresh: advertised and received
    Address Family IPv4 Unicast: advertised and received
    Graceful Restart Capability: advertised and received
  …
  Message statistics:
                         Sent       Rcvd
    Opens:                  1          1
    Updates:                1          1
    Keepalives:             1          1
Local host: 10.0.12.0, Local port: 179
Foreign host: 10.0.12.1, Foreign port: 46998
```

`Address Family IPv4 Unicast` is the Multiprotocol Extensions capability (`MP_BGP`, Code `1`) for
IPv4 unicast. `Extended Message` (RFC 8654) allows messages longer than 4,096 bytes. FRR also
advertises a few capabilities of its own, such as its host name.

Open **Capture** on `r1–r2` and pick the **BGP** preset. Then run `clear bgp 10.0.12.1` on `r1`. The
reset makes both routers send a fresh `OPEN`, so you can inspect its fields: **My AS**, **Hold
Time**, **BGP Identifier** and **Capabilities**.
<!-- /only -->

### What happened

<!-- only: srl -->
While only `r1` was configured, `r2` refused port 179 with a TCP Reset (`RST`). That left `r1` cycling in `active`. Once `r2` came up, both routers exchanged `OPEN` and `KEEPALIVE` messages and reached `established`.
<!-- /only -->
<!-- only: frr -->
While only `r1` was configured, `r2` refused port 179 with a TCP Reset (`RST`). That left `r1` cycling in `Active`. Once `r2` came up, both routers exchanged `OPEN` and `KEEPALIVE` messages and reached `established`.
<!-- /only -->

**Who wins a collision.** If both routers open TCP to port `179` at once, there are two connections for one session: a **connection collision**. RFC 4271 §6.8 resolves it: the router with the **higher** 32-bit BGP Identifier keeps the connection *it* opened. The other connection is closed with `NOTIFICATION` Cease / Connection Collision Resolution (Code `6`, Subcode `7`, RFC 4486).

<!-- only: srl -->
Step through both halves of what you just did: `r1` alone, then the session coming up once `r2` was configured too.
<!-- /only -->
<!-- only: frr -->
Step through both halves of what you just did: `r1` alone, then the collision once `r2` was configured too.
<!-- /only -->

<!-- only: srl -->
```show
title: From Active to Established
text: Both halves of what you just did, from two captures on r1 e1-1. Your timings will differ.
simplifies: TCP acknowledgments are left out. The Task 2 half is from a second run; its times count from r1's SYN.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-fsm-session, two VM runs of Tasks 1 and 2, captures on r1 e1-1"
  parties: [{r1: "r1 (10.255.0.1)"}, {r2: "r2 (10.255.0.2)"}]
start: {mark: {r1: {text: "configured (Idle)", tone: muted}, r2: {text: no BGP yet, tone: muted}}}
simulate:
  - caption: "After Task 1 only r1 runs BGP. About 34 s after the commit it dials TCP to 10.0.12.1 port 179. Nothing on r2 listens there, so r2's kernel answers with a TCP Reset (RST) in 3.1 ms."
    send:
      - {from: r1, to: r2, label: "SYN to port 179", time: "0 ms", color: "#1c7ed6", pdu: {proto: TCP SYN, Source port: "44585", Dst port: "179"}}
      - {from: r2, to: r1, label: "RST: nobody listening", time: "+3.1 ms", color: "#c92a2a"}
    mark: {r1: {text: "Active (openFail)", tone: warn}}
  - caption: "r1 waits in Active, listening, until its ConnectRetry timer sends it back to Connect. The next try came 92 s later and got the same RST. A peer stuck in Active almost always means missing configuration, a filter, or no route."
    send:
      - {from: r1, to: r2, label: "SYN to port 179", time: "+92.1 s", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "RST: nobody listening", time: "+92.1 s", color: "#c92a2a"}
    mark: {r1: {text: "Active (openFail)", tone: warn}}
  - caption: "After Task 2, r2 listens on port 179. In our second run r1's next try reached r2 1.3 s after r2's commit, so r2 answered instead of resetting."
    send:
      - {from: r1, to: r2, label: "SYN to port 179", time: "0 ms", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "SYN-ACK: connection accepted", time: "+2.4 ms", color: "#1c7ed6"}
    mark: {r1: {text: Connect, tone: info}, r2: {text: "listening (Active)", tone: info}}
  - caption: "One connection, so the OPENs and KEEPALIVEs all travel on it and the session reaches Established. r2 hadn't dialed yet, so there was no collision; you make one with reset-peer below."
    send:
      - {from: r1, to: r2, label: "OPEN", time: "+7.7 ms", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN", time: "+8.3 ms", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+9.6 ms", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+19.5 ms", color: "#2b8a3e"}
    mark: {r1: {text: Established, tone: ok}, r2: {text: Established, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: From Active to Established, and who wins a collision
text: Simulated, in the order this lab produced it.
start:
  ports: {r1:eth1: {text: Idle, tone: muted}, r2:eth1: {text: no BGP, tone: muted}}
simulate:
  - caption: After Task 1 only r1 runs BGP. It opens TCP with destination 10.0.12.1 port 179, but nothing on r2 listens there, so r2's kernel answers with a TCP RST.
    send:
      - {from: r1, to: r2, label: "SYN :179", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "RST", color: "#c92a2a", at: 0.7}
    ports: {r1:eth1: {text: Active, tone: warn}}
  - caption: r1 sits in Active, listening and waiting for its retry timer. A peer stuck in Active almost always means missing configuration, a filter, or no route.
  - caption: After Task 2, if both routers dial at the same moment, two connections exist, one opened by each side. Both carry OPENs.
    send:
      - {from: r1, to: r2, label: "SYN + OPEN (r1's)", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "SYN + OPEN (r2's)", color: "#1c7ed6"}
    ports: {r1:eth1: {text: OpenConfirm, tone: info}, r2:eth1: {text: OpenConfirm, tone: info}}
  - caption: Collision. The higher BGP Identifier keeps the connection it opened. 10.255.0.2 beats 10.255.0.1, so r1's connection is closed with NOTIFICATION Cease, Connection Collision Resolution.
    send: [{from: r2, to: r1, label: "NOTIFICATION 6/7 on r1's conn", color: "#c92a2a"}]
  - caption: On r2's connection both sides exchange KEEPALIVE and reach Established. On r1, show bgp neighbors reports Local port 179, because r2 opened the connection.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
    ports: {r1:eth1: {text: established, tone: ok}, r2:eth1: {text: established, tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
Both sides then sent an empty 23-byte `UPDATE`, the **End-of-RIB** marker from Graceful Restart (RFC 4724 §2). It says "my initial routing update is complete". So `total-updates` is already `1`, with zero prefixes advertised.

Don't read the connection's direction from `transport` on SR Linux 25.10. In our run `r1` opened the session after Task 2 (its SYN left from port `43237` to `r2`'s port `179`), yet `r1` reported `local-port 179` and `remote-port 43237`: the two fields came out swapped. A capture shows who sent the SYN. In a simultaneous open, `r2`'s connection would win (`10.255.0.2 > 10.255.0.1`, RFC 4271 §6.8).
<!-- /only -->
<!-- only: frr -->
Both sides then sent an empty 23-byte `UPDATE`, the **End-of-RIB** (End of Routing Information Base) marker from Graceful Restart (RFC 4724 §2). It says "my initial routing update is complete". So `Updates` is already `1` each way, with zero prefixes advertised. On `r1`, `Local port: 179` and a high `Foreign port` show that the connection `r2` opened is the one that survived. In a simultaneous open, `r2`'s connection would win anyway (`10.255.0.2 > 10.255.0.1`, RFC 4271 §6.8).
<!-- /only -->

<details class="deeper"><summary>Going deeper: the FSM's events, and why "Active" is the waiting state</summary>

The names mislead almost everyone once. **Connect** is the state where the router is actively
dialing: its TCP SYN is out. **Active** is the state where that attempt failed and the router is
*waiting*: it listens on port 179 for the peer to call in, until the ConnectRetry timer sends it
back to Connect. A peer that toggles between the two is a router calling a number nobody answers.

That is how routers behave in practice, and what this lab shows. The RFC's own state machine is
stricter: a failed attempt in Connect goes to Idle unless the optional DelayOpen timer is running,
and Active is reached mainly from a passive start or a TCP failure in OpenSent (RFC 4271 §8.2.2).

**The name Active made sense once.** BGP-1, in 1989, had no Connect state. Active was the state in which the
router opened the connection itself ([RFC 1105 §4](https://www.rfc-editor.org/rfc/rfc1105.html#section-4)).
BGP-2 added Connect a year later. The only reason it gives for its changes to the state machine is
the TCP interface of the Berkeley Software Distribution (BSD) of Unix, version 4.3
([RFC 1163, Appendix 2](https://www.rfc-editor.org/rfc/rfc1163.html#page-28)).

Dialing now started in Connect, and Active
became the state you land in when it fails. RFC 4271 finally describes Active as listening for a
connection and accepting it, but the old name stayed.

RFC 4271 §8.1 drives the machine with numbered **events**. The ones that matter in practice:

| Event | What happens | Typical transition |
|---|---|---|
| ManualStart (1) | you configure or enable the neighbor | Idle → Connect |
| ConnectRetryTimer_Expires (9) | the retry time passed without a TCP connection (120 s in the RFC and on SR Linux, 30 s on FRR `traditional`) | Active → Connect (try again) |
| Tcp_CR_Acked / TcpConnectionConfirmed (16, 17) | the TCP handshake finished, in either direction | Connect or Active → OpenSent, sending `OPEN` |
| TcpConnectionFails (18) | a RST came back, or the attempt timed out | Connect → Idle in the RFC (Active if DelayOpen is running); OpenSent → Active |
| BGPOpen (19) | a valid `OPEN` arrived | OpenSent → OpenConfirm, sending `KEEPALIVE` |
| KeepAliveMsg (26) | the peer's `KEEPALIVE` arrived | OpenConfirm → Established |
| HoldTimer_Expires (10) | no message for the hold time | any up state → Idle, sending `NOTIFICATION` 4 |
| NotifMsg (25), or any error | the peer refused us, or we refused the peer | any state → Idle |

Every error path leads to **Idle**, and from Idle the router waits before trying again. RFC 4271
calls that optional back-off *DampPeerOscillations*: the RFC's example raises the Idle hold time
from 0 to 120 s after 10 flaps in 5 minutes, and leaves the exact logic to each implementation
(§8.1.1). Either way, a peer with a permanent fault (a wrong AS, say) is retried less often over
time.

A neighbor can also be configured **passive**: it never dials, and only waits in Active for the
<!-- only: srl -->
other side to connect. Listeners for dynamic peers (in FRR, `bgp listen range`, for example) work
<!-- /only -->
<!-- only: frr -->
other side to connect. Listeners for dynamic peers (FRR's `bgp listen range`, for example) work
<!-- /only -->
that way, and two passive ends never come up.

<!-- only: srl -->
In SR Linux the state appears in lower case (`active`, `established`) in `show network-instance default protocols bgp neighbor`, and the counters behind it are in `info from state network-instance default protocols bgp neighbor 10.0.12.1 statistics`.
<!-- /only -->
<!-- only: frr -->
FRR prints the state under `State/PfxRcd` in `show bgp summary` while the session is down, and adds a reason in brackets where it has one: `Idle (Admin)` for a peer you shut down, `Idle (PfxCt)` after a maximum-prefix limit tripped. `show bgp neighbors 10.0.12.1` prints `BGP state = …` and a `Last reset` line with the reason and the last `NOTIFICATION`.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: reading a session failure from its state</summary>

The state a session is stuck in tells you which layer is broken, before you open a single log:

| Stuck in | What it proves | Usual causes | Where it shows |
|---|---|---|---|
| Idle | BGP isn't even trying | neighbor shut down, no route to the peer address at all, or the back-off timer after repeated failures | the state, and the last error |
| Connect ⇄ Active | TCP never completes | peer not configured, wrong peer address, a filter on port 179, eBGP TTL 1 across more than one hop, wrong source address | a capture: SYN with no answer, or SYN answered by RST |
<!-- only: srl -->
| OpenSent → Idle, repeating | TCP works, the `OPEN` is refused | wrong `peer-as` (`NOTIFICATION` 2/2), same router ID inside one AS (2/3), hold time 1 or 2 s (2/6) | the last `NOTIFICATION` code and subcode |
<!-- /only -->
<!-- only: frr -->
| OpenSent → Idle, repeating | TCP works, the `OPEN` is refused | wrong `remote-as` (`NOTIFICATION` 2/2), same router ID inside one AS (2/3), hold time 1 or 2 s (2/6) | the last `NOTIFICATION` code and subcode |
<!-- /only -->
| Established, then drops | the session came up and something later killed it | hold timer expired (4/0), maximum prefixes exceeded (6/1), a malformed `UPDATE` (3/x), an operator reset (6/4) | the last `NOTIFICATION`, and the uptime resetting |
| Established, no routes | the session is healthy | no policy yet (RFC 8212), or a policy that matches nothing | the prefix counters |

Three details catch people.

A SYN answered by a TCP RST means the peer host is up but no BGP is
listening on 179. And when BGP does run but has no neighbor configured for *your source address*,
it may refuse the connection too (RFC 4271 §8.1.1 makes accepting connections from unconfigured
peers an optional behavior), so a session sourced from the wrong interface looks much like a missing
configuration.

And a `NOTIFICATION` is sent by the side that found the problem: when r2 rejects
<!-- only: srl -->
r1's AS, r1's log says "received 2/2" and r2's says "sent 2/2". On this platform, the `statistics` container counts `NOTIFICATION`s sent and received.
<!-- /only -->
<!-- only: frr -->
r1's AS, r1's log says "received 2/2" and r2's says "sent 2/2". On this platform, the `Last reset` line names the last `NOTIFICATION`, with its code and subcode in words.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: collisions and router IDs</summary>

**When a collision is detected.** RFC 4271 §6.8 checks for a collision whenever an `OPEN` arrives
on one connection while the router already has another connection to the same peer in OpenConfirm
(or in OpenSent, if it already knows the peer's identifier). It compares the two BGP Identifiers as
unsigned 32-bit numbers: 10.255.0.2 is `0x0AFF0002`, larger than `0x0AFF0001`.

The router with the
higher identifier keeps the connection *it* opened. If the two identifiers are equal, which RFC
6286 allows between different ASes, the connection opened by the router with the larger AS number
wins. The losing connection is closed with `NOTIFICATION` 6/7 (Cease, Connection Collision
Resolution).

So whenever a collision is resolved, the surviving connection is the one the
higher-identifier router opened. Without a collision, whichever connection completes first is
used, so the direction you see in a capture also depends on start-up timing.

**Router IDs.** The BGP Identifier looks like an IPv4 address but is just a 32-bit number: it need
not be reachable or even configured on an interface. That is newer than BGP itself. RFC 4271 wanted a
real IPv4 address of the router, which a network running only IPv6 doesn't have, so RFC 6286 relaxed
the rule in 2011 ([RFC 6286 §1](https://www.rfc-editor.org/rfc/rfc6286.html#section-1)).

<!-- only: srl -->
It must be non-zero, and RFC 6286 says it should be unique inside the AS; RFC 4271 §9.1.2.2 uses it in a best-path tie-break. Task 1 sets the router ID explicitly. Setting it by hand is good practice: FRR, for one, takes the largest interface address when none is set (FRR BGP documentation), so the ID can then change when that address does.
<!-- /only -->
<!-- only: frr -->
It must be non-zero, and RFC 6286 says it should be unique inside the AS; RFC 4271 §9.1.2.2 uses it in a best-path tie-break. Task 1 sets the router ID explicitly. Without `bgp router-id`, FRR takes the largest IP address of its interfaces (FRR BGP documentation, `bgp router-id`), so the ID can change when that address does. Setting it by hand avoids that.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "After Task 1, only `r1` ran BGP. Why did `r1` sit in `active` instead of `connect` or `established`?"
choices:
  - text: "Its TCP connection attempts to `10.0.12.1` port 179 were refused, so it waits and listens before retrying"
    correct: true
    why: "With no BGP on `r2`, nothing listens on port 179 and `r2` sends a TCP RST. `r1` falls to Active and retries after ConnectRetry."
  - text: "It was waiting for `r2`'s `OPEN` message"
    why: "Waiting for an `OPEN` is OpenSent, which needs TCP to be up first. Here TCP never connected."
  - text: "The two Hold Times didn't match"
    why: "Hold Times are compared only inside `OPEN` messages, and differing values are negotiated down to the smaller one. Only a value that is itself unacceptable, such as 1 or 2 seconds, is refused (RFC 4271 §6.2)."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, only `r1` ran BGP. Why did `r1` show `Active` instead of `Connect` or `Established`?"
choices:
  - text: "Its TCP connection attempts to `10.0.12.1` port 179 were refused, so it waits and listens before retrying"
    correct: true
    why: "With no BGP on `r2`, nothing listens on port 179 and `r2` sends a TCP RST. `r1` falls to Active and retries after ConnectRetry."
  - text: "It was waiting for `r2`'s `OPEN` message"
    why: "Waiting for an `OPEN` is OpenSent, which needs TCP to be up first. Here TCP never connected."
  - text: "The two Hold Times didn't match"
    why: "Hold Times are compared only inside `OPEN` messages, and differing values are negotiated down to the smaller one. Only a value that is itself unacceptable, such as 1 or 2 seconds, is refused (RFC 4271 §6.2)."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Both routers opened TCP at the same time. Which connection survived, and why?"
choices:
  - text: "`r1`'s, because it was configured first"
    why: "Configuration order doesn't matter. The rule only looks at the two BGP Identifiers."
  - text: "`r2`'s, because 10.255.0.2 is the higher BGP Identifier"
    correct: true
    why: "RFC 4271 §6.8: the speaker with the higher BGP Identifier keeps the connection it opened. In our capture of a reset, `r1` closed the connection it had opened, and the session ran on the one `r2` opened."
  - text: "`r1`'s, because the lower BGP Identifier wins"
    why: "It's the higher Identifier that wins collision resolution. (The lowest router ID only matters as a best-path tie-breaker.)"
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Both routers opened TCP at the same time. Which connection survived, and why?"
choices:
  - text: "`r1`'s, because it was configured first"
    why: "Configuration order doesn't matter. The rule only looks at the two BGP Identifiers."
  - text: "`r2`'s, because 10.255.0.2 is the higher BGP Identifier"
    correct: true
    why: "RFC 4271 §6.8: the speaker with the higher BGP Identifier keeps the connection it opened. It fits `r1` showing `Local port: 179`: the surviving connection is the one `r2` opened."
  - text: "`r1`'s, because the lower BGP Identifier wins"
    why: "It's the higher Identifier that wins collision resolution. (The lowest router ID only matters as a best-path tie-breaker.)"
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "If `r2` were configured with `peer-as 65009`, what would happen when `r1`'s `OPEN` (AS 65001) arrived?"
choices:
  - text: "`r2` would accept it and use AS 65001 for this session"
    why: "BGP never adopts the peer's AS. The configured peer-as must match exactly, which protects against connecting to the wrong network."
  - text: "`r2` would send NOTIFICATION Bad Peer AS and close the session"
    correct: true
    why: "Code 2 (OPEN Message Error), subcode 2 (Bad Peer AS). TCP closes and both sides return to Idle, then retry and fail the same way."
  - text: "The session would come up but carry no routes"
    why: "A session that comes up with no routes points at missing policy (RFC 8212). A wrong AS stops the session before Established."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "If `r2` were configured with `remote-as 65009`, what would happen when `r1`'s `OPEN` (AS 65001) arrived?"
choices:
  - text: "`r2` would accept it and use AS 65001 for this session"
    why: "BGP never adopts the peer's AS. The configured remote-as must match exactly, which protects against connecting to the wrong network."
  - text: "`r2` would send NOTIFICATION Bad Peer AS and close the session"
    correct: true
    why: "Code 2 (OPEN Message Error), subcode 2 (Bad Peer AS). TCP closes and both sides return to Idle, then retry and fail the same way."
  - text: "The session would come up but carry no routes"
    why: "A session that comes up with no routes, `(Policy)` in FRR, points at missing policy (RFC 8212). A wrong AS stops the session before Established."
```
<!-- /only -->

## Explore: every session as a ladder

Capture showed you one link's packets. The lab also records every link at once. The viewer draws
each BGP connection as a ladder: the TCP handshake, every BGP message, and each router's FSM state
beside its lane. On the lab page, click **⛶ Open the viewer**. It opens on its **Experiments** tab,
with the newest connection picked.

<!-- only: srl -->
A reset is not silent. In our runs, SR Linux's `reset-peer` sent a `NOTIFICATION` with error code 6
(Cease) and subcode 9, **Hard Reset**. RFC 8538 added that subcode for peers that also do Graceful
Restart for `NOTIFICATION`s.
<!-- /only -->
<!-- only: frr -->
A reset is not silent. `clear bgp 10.0.12.1` makes FRR send a `NOTIFICATION` before it closes the
TCP connection. The reason is Cease, subcode 4, Administrative Reset (RFC 4486; FRR source,
`peer_clear()` in `bgpd/bgpd.c`). But that is not what you see first on the wire.
<!-- /only -->

<!-- only: srl -->
Between such peers, any other `NOTIFICATION` lets the receiver keep the
peer's routes while the session restarts. A Hard Reset asks for a full reset instead, routes and all
(RFC 8538 §1, §3). Either way the receiver goes to Idle (RFC 4271 §8.2.2), so both routers start the
handshake over together. Step through what the viewer is about to draw:
<!-- /only -->
<!-- only: frr -->
Both routers advertised Graceful Restart with the N bit (`N bit: True` in `show bgp neighbors`). So
FRR wraps the reason in a **Hard Reset**: code 6, subcode 9, with the original code and subcode as
its data.
<!-- /only -->

<!-- only: srl -->
```show
title: What reset-peer puts on the ladder
text: One reset-peer on r1, as we captured it on r1–r2. Your timings will differ.
simplifies: TCP's SYN-ACK, ACK and ACK-only segments are left out; times count from r1's NOTIFICATION.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-fsm-session, reset-peer after Task 2, capture on r1 e1-1"
  parties: [{r1: "r1 (10.255.0.1)"}, {r2: "r2 (10.255.0.2)"}]
start: {mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}}
simulate:
  - caption: "You run reset-peer on r1. r1 sends NOTIFICATION code 6 (Cease), subcode 9 (Hard Reset) and closes the TCP connection. Both routers drop to Idle and remove the routes learned on the session."
    send: [{from: r1, to: r2, label: "reset: Hard Reset (NOTIF 6/9)", time: "0 ms", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 9 (Hard Reset)}}]
    mark: {r1: {text: "down (Idle)", tone: muted}, r2: {text: "down (Idle)", tone: muted}}
  - caption: "Both dial again within 7 ms of each other, so two TCP connections open: r2's first, then r1's."
    send:
      - {from: r2, to: r1, label: "SYN: r2's connection", time: "+3.9 ms", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "SYN: r1's connection", time: "+10.6 ms", color: "#1c7ed6"}
  - caption: "OPENs go both ways on r2's connection, and r2's OPEN arrives on r1's connection too. Each OPEN carries the AS, the Hold Time (90 s) and the BGP Identifier."
    send:
      - {from: r2, to: r1, label: "OPEN on r2's connection", time: "+6.1 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}, tag: [BGP ID]}
      - {from: r1, to: r2, label: "OPEN on r2's connection", time: "+11.1 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}, tag: [BGP ID]}
      - {from: r2, to: r1, label: "OPEN on r1's connection", time: "+14.3 ms", color: "#1c7ed6"}
    mark: {r1: {text: "OPENs crossed", tone: info}, r2: {text: "OPENs crossed", tone: info}}
  - caption: "Two connections for one session: a collision. 10.255.0.2 is the higher BGP Identifier, so the connection r2 opened stays. r1 closes the one it opened with a TCP FIN; no NOTIFICATION was sent."
    send: [{from: r1, to: r2, label: "FIN: r1 drops its own connection", time: "+21.9 ms", color: "#868e96"}]
    mark: {r1: {text: "collision: r2's wins", tone: warn}}
  - caption: "A KEEPALIVE each way on r2's connection, and both are Established about 23 ms after the NOTIFICATION."
    send:
      - {from: r1, to: r2, label: KEEPALIVE, time: "+21.9 ms", color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, time: "+23.2 ms", color: "#2b8a3e"}
    mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}
  - caption: "Seconds later each side sends an empty UPDATE, the End-of-RIB marker: r1 after 3.2 s, r2 after 4.7 s. From then on a KEEPALIVE goes each way every 30 s; before the reset they came 30.0 s apart."
    send:
      - {from: r1, to: r2, label: "End-of-RIB (empty UPDATE)", time: "+3.2 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Length: 23 bytes, NLRI: none (End-of-RIB)}}
      - {from: r2, to: r1, label: "End-of-RIB (empty UPDATE)", time: "+4.7 s", color: "#2b8a3e"}
```
<!-- /only -->
<!-- only: frr -->
We captured it on `r1:eth1` as 23 bytes ending `03 06 09 06 04`. Read them as: type 3
(`NOTIFICATION`), Cease, Hard Reset, then the inner Cease, Administrative Reset. RFC 8538 added
Hard Reset for peers that keep routes across a `NOTIFICATION`. It tells the receiver to flush the
peer's routes now, instead of treating the reset as a graceful restart (RFC 8538 §3).

Receiving a `NOTIFICATION` sends `r2` to Idle too (RFC 4271 §8.2.2). So both routers start the
handshake over at the same moment, which is why a reset so often ends in the collision you met
above. Step through what the viewer is about to draw:

```show
title: What clear bgp puts on the ladder
text: Simulated from the FRR source and RFC 4271; your timings will differ.
start:
  ports: {r1:eth1: {text: Established, tone: ok}, r2:eth1: {text: Established, tone: ok}}
simulate:
  - caption: You run clear bgp 10.0.12.1 on r1. r1 sends NOTIFICATION code 6 (Cease), subcode 9 (Hard Reset), carrying the reason 6/4 (Administrative Reset), and closes the TCP connection. Both routers drop to Idle and forget every route learned on the session.
    send:
      - {from: r1, to: r2, label: "NOTIFICATION 6/9", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 9 (Hard Reset), Data: "6/4 (Administrative Reset)"}}
    ports: {r1:eth1: {text: Idle, tone: muted}, r2:eth1: {text: Idle, tone: muted}}
  - caption: Both leave Idle and dial at almost the same moment, so two TCP connections exist, one opened by each router. Each carries an OPEN.
    send:
      - {from: r1, to: r2, label: "SYN :179, then OPEN", color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Dst port: "179"}}
      - {from: r2, to: r1, label: "SYN :179, then OPEN", color: "#1c7ed6", at: 0.1, pdu: {proto: TCP SYN, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Dst port: "179"}}
    ports: {r1:eth1: {text: OpenSent, tone: warn}, r2:eth1: {text: OpenSent, tone: warn}}
  - caption: Collision. 10.255.0.2 is the higher BGP Identifier, so the connection r2 opened survives and r1's connection is closed with NOTIFICATION 6/7. The viewer shows it as its own short ladder, closed by a NOTIFICATION.
    send:
      - {from: r2, to: r1, label: "NOTIFICATION 6/7 (r1's conn)", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 7 (Connection Collision Resolution)}}
  - caption: On the surviving connection the two KEEPALIVEs move both routers through OpenConfirm to Established.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e", at: 0.2}
    ports: {r1:eth1: {text: Established, tone: ok}, r2:eth1: {text: Established, tone: ok}}
  - caption: About a second later each side sends an empty UPDATE, the End-of-RIB marker, and from then on a KEEPALIVE each way roughly every 60 s keeps the 180 s hold timers from expiring.
    send:
      - {from: r1, to: r2, label: "UPDATE (End-of-RIB)", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", at: 0.3}
```
<!-- /only -->

1. Reset the session from `r1`:

<!-- only: srl -->
   ```on:r1
   tools network-instance default protocols bgp neighbor 10.0.12.1 reset-peer
   ```
<!-- /only -->
<!-- only: frr -->
   ```on:r1
   clear bgp 10.0.12.1
   ```
<!-- /only -->

<!-- only: srl -->
   The connection that was up ends with a `NOTIFICATION` **Cease: hard reset** from `r1`.
<!-- /only -->
<!-- only: frr -->
   Within a few seconds the list has new connections. The last one is the session that came up: its
   pill says **Established**.
<!-- /only -->

<!-- only: srl -->
   Within a few
   seconds the list has new connections. The one whose pill says **Established** is the new session.
   Read its ladder top to bottom: `TCP SYN`, `SYN-ACK`, an `OPEN` each way, a `KEEPALIVE`
   each way, then an empty `UPDATE` each way, the **End-of-RIB** markers (RFC 4724). The states beside
   the lanes follow the diagram above: **Connect**, **OpenSent**, **OpenConfirm**, **Established**. In
   our runs the session was Established about 20 ms after the `SYN`, and the End-of-RIB markers
   followed 3.5 to 5.1 s later; the times vary from run to run.
<!-- /only -->
<!-- only: frr -->
   Read its ladder top to bottom: `TCP SYN`, `SYN-ACK`, an `OPEN` each way,
   a `KEEPALIVE` each way, then an `UPDATE` each way. The states beside the lanes follow the diagram
   above: **Connect**, **OpenSent**, **OpenConfirm**, **Established**. The two `UPDATE`s carry no
   routes: they are the **End-of-RIB** markers (RFC 4724). In our runs the session was Established
   0.4 to 0.9 ms after the `SYN`, and the End-of-RIB markers followed about 1.1 s later; the times vary
   from run to run.
<!-- /only -->

<!-- only: srl -->
2. Click the first `OPEN`. The right-hand side shows **My AS**, **Hold time** (90 s, SR Linux's
   default) and **BGP identifier**; **Full decode** shows the capabilities too.
<!-- /only -->
<!-- only: frr -->
2. Click the first `OPEN`. The right-hand side shows **My AS**, **Hold time** and **BGP identifier**,
   as Capture did; **Full decode** shows the capabilities too.
<!-- /only -->

<!-- only: srl -->
3. Look for a connection opened at the same moment that is **closed** with no session on it. In two
   of our three resets both routers opened a connection within a few milliseconds. In each, `r1`
   closed the one it had opened with a `TCP FIN` as soon as `r2`'s `OPEN` arrived on it, and the
   session ran on the connection `r2` opened. `r2`'s BGP identifier (`10.255.0.2`) is the higher, so
   its connection is kept (RFC 4271 §6.8). Whether both routers try at once depends on timing.
<!-- /only -->
<!-- only: frr -->
3. Now pick the connection just before it. In each of our three resets, both routers opened a
   connection to the other within a millisecond, so there were two connections for one session. The
   one `r1` opened ends with a `NOTIFICATION` **Cease: connection collision resolution** and the pill
   **closed by a NOTIFICATION**. `r2`'s BGP identifier (`10.255.0.2`) is higher, so `r2`'s connection
   is the one kept (RFC 4271 §6.8): the surviving connection's title starts with `r2`. Whether both
   routers try at once depends on timing, so your reset may show only one connection.
<!-- /only -->

<!-- only: srl -->
4. Leave the viewer open on the Established session. A `KEEPALIVE` goes each way about every 30 s:
   a third of the 90 s hold time.
<!-- /only -->
<!-- only: frr -->
4. Leave the viewer open on the Established session for a minute. A `KEEPALIVE` appears each way
   about every 60 s: a third of the 180 s hold time in FRR's `traditional` defaults.
<!-- /only -->

## Summary

- BGP runs between autonomous systems. Each route carries the ASes it has crossed, so a router that sees its own ASN rejects the route as a loop.
- BGP peers are configured, not discovered. They talk over a TCP connection to port 179, and by default eBGP uses a TTL of 1, so the peers must be directly connected unless you configure multihop.
- Each side sends an OPEN with its AS, Hold Time, BGP Identifier and capabilities. The peer checks the AS against its configuration, and a mismatch ends the session with NOTIFICATION code 2, subcode 2.
- A session moves from Idle through Connect, Active, OpenSent and OpenConfirm to Established. The state it is stuck in shows which layer is broken.
- You configured r1 alone and saw it wait in Active, because nothing on r2 listened on port 179. After you configured r2, the session reached Established.
- When both routers dial at once, the connection opened by the router with the higher BGP Identifier survives. Here that is r2's.
<!-- only: srl -->
- The session came up with no routes: each side sent only an End-of-RIB marker. Resetting it showed a Hard Reset NOTIFICATION and then the whole handshake again.
<!-- /only -->
<!-- only: frr -->
- The session came up with no routes: each side sent only an End-of-RIB marker, and FRR showed the word Policy because no import or export policy existed yet. Resetting it showed a Hard Reset NOTIFICATION and then the whole handshake again.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Autonomous System (AS) | One organization's network, identified by its Autonomous System Number (ASN) | Concepts for this lab |
| Path vector | A protocol whose routes carry the ordered list of ASNs they have crossed | Concepts for this lab |
| OPEN | The first message on a new session: AS number, Hold Time, BGP Identifier and capabilities | Concepts for this lab |
| Capability | An optional feature listed in the OPEN; it is used only if both sides advertise it | Concepts for this lab |
| BGP Identifier (router ID) | The 32-bit number that names a router | Concepts for this lab |
| NOTIFICATION | The message that reports a fatal error by code and subcode before the session closes | Concepts for this lab |
| Finite State Machine (FSM) | The six states a session passes through before and after TCP connects | How a BGP session comes up |
| Active | The state in which TCP has failed and the router listens until it retries | How a BGP session comes up |
| Connection collision | Two TCP connections opened at once for one session | What happened |
| End-of-RIB | An empty UPDATE that says the initial routing update is complete | What happened |
| Hard Reset | A Cease NOTIFICATION (subcode 9) that asks for a full reset, routes and all | Explore: every session as a ladder |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-ebgp-fundamentals-fsm-session
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-ebgp-fundamentals-fsm-session-frr
```
<!-- /only -->

## Security lens

- An unauthenticated BGP TCP session can be broken by an attacker who sends spoofed TCP segments, such as a `RST` (RFC 4272 §3.2.1.4).
- A misconfigured or spoofed peer on the same subnet could establish a session if peering addresses and AS numbers are predictable.
<!-- only: srl -->
- Notice it: unexpected session flaps or `NOTIFICATION` counters in `info from state network-instance default protocols bgp neighbor 10.0.12.1 statistics`.
<!-- /only -->
<!-- only: frr -->
- Notice it: unexpected session flaps, or `Notifications` and `Last reset` in `show bgp neighbors 10.0.12.1`.
<!-- /only -->
- Stop it: protect BGP TCP sessions with TCP Message Digest 5 (TCP-MD5) or TCP Authentication Option (TCP-AO) and Generalized TTL Security Mechanism (GTSM, RFC 5082), covered in `inet-session-hardening`.

## Further consideration

1. eBGP sets the IP TTL to `1` by default. What happens if two eBGP peers try to peer between their `/32` loopbacks without configuring multihop, and why is TTL `1` a useful default?
<!-- only: srl -->
2. Suppose AS 65001 is acquired and must renumber to AS 65900 without dropping `r1–r2` traffic. How do `local-as`, `replace-peer-as`, and `prepend-local-as` let you migrate one side at a time without triggering `AS_PATH` loop detection?
<!-- /only -->
<!-- only: frr -->
2. Suppose AS 65001 is acquired and must renumber to AS 65900 without dropping `r1–r2` traffic. How does FRR's `neighbor … local-as 65900 no-prepend replace-as` let you migrate one side at a time without triggering `AS_PATH` loop detection?
<!-- /only -->
3. A peer you can't fix keeps sending the wrong ASN, so the session goes from OpenSent back to Idle again and again. What does each retry cost the two routers, and how does a back-off such as RFC 4271's DampPeerOscillations (§8.1.1) change that?

## Reference

- [RFC 4271 §1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1): BGP's primary function, exchanging network reachability information (Introduction)
- E. Rosen, ["Exterior Gateway Protocol (EGP)"](https://www.rfc-editor.org/rfc/rfc827.html), RFC 827, 1982: EGP meant for networks connected in a tree with no cycles, and unable to prevent loops if cycles exist (Introduction)
- J. Rekhter, ["EGP and Policy Based Routing in the New NSFNET Backbone"](https://www.rfc-editor.org/rfc/rfc1092.html), RFC 1092, February 1989: backdoor routes, zero-distance black holes, no primary/backup, EGP as an interim measure (Introduction)
- Computer History Museum, P. Jabloner, ["The Two-Napkin Protocol"](https://computerhistory.org/blog/the-two-napkin-protocol/), 2015: Lougheed and Rekhter sketched BGP over lunch at a 1989 IETF meeting; the "two-napkin protocol" name (Introduction)
- Cisco, ["The Two-Napkin Protocol"](https://weare.cisco.com/c/r/weare/amazing-stories/amazing-things/two-napkin.html): Lougheed and Len Bosack of Cisco with Rekhter of IBM, 1989 (Introduction)
- [RFC 1930 §4, §5](https://www.rfc-editor.org/rfc/rfc1930.html#section-4): a network needs its own AS when it has a unique routing policy, usually when multihomed (Introduction)
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html): BGP/MPLS IP VPNs, VPN routes distributed by BGP between provider edge routers and tunneled across the backbone (Introduction)
- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): BGP MPLS-based Ethernet VPN (Introduction)
- [RFC 8365](https://www.rfc-editor.org/rfc/rfc8365.html): EVPN as a network virtualization overlay over VXLAN, with BGP as its control plane (Introduction)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html): BGP as the only routing protocol in data centers of over one hundred thousand servers (Introduction)
- [RFC 4271 §4.1, §4.2, §6.8, §8, §8.1, §8.2.2, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the common header and OPEN message, connection collision detection, the BGP FSM with its events, transitions and DampPeerOscillations (Going deeper), the refusal of a 1 or 2 second Hold Time (§6.2), and ConnectRetry defaults
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492.html): Capabilities Advertisement with BGP-4
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html): BGP Support for Four-Octet Autonomous System (AS) Number Space
<!-- only: srl -->
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): BGP peer-groups, neighbors, operational state, and the default eBGP TTL of 1 (eBGP multihop)
- [Nokia SR Linux YANG models, v25.10.1, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): hold-time default 90 s, connect-retry default 120 s
<!-- /only -->
<!-- only: frr -->
- [FRR documentation: BGP](https://docs.frrouting.org/en/latest/bgp.html): neighbor ebgp-multihop, peer groups, neighbors, `show bgp summary`, `bgp ebgp-requires-policy`, and the default router ID (`bgp router-id`)
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): eBGP packets leave with TTL 1 unless multihop is configured
- [RFC 8654](https://www.rfc-editor.org/rfc/rfc8654.html): Extended Message support for BGP (message limit raised from 4,096 to 65,535 bytes)
- [FRR source, bgpd/bgpd.h and bgp_vty.h, stable/10.4](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.h): defaults of 180 s hold time and 30 s connect retry in the traditional profile
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies
<!-- /only -->
- [RFC 6286](https://www.rfc-editor.org/rfc/rfc6286.html): AS-wide unique BGP Identifier, why the IPv4-address rule was relaxed (§1), and the equal-identifier collision rule (Going deeper)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989, and [its successor](https://www.rfc-editor.org/rfc/rfc1163.html), RFC 1163, June 1990: the first state machine, without Connect (RFC 1105 §4), and the version that added it (RFC 1163 §8, Appendix 2) (Going deeper: the FSM's events)
- [RFC 1654](https://www.rfc-editor.org/rfc/rfc1654.html), July 1994: the first BGP-4 specification, and its support for classless routing (§1) (Introduction)
<!-- only: srl -->
- [FRR BGP documentation, `bgp listen range`](https://docs.frrouting.org/en/latest/bgp.html): passive listeners for dynamic peers, and the default router ID (bgp router-id)
- [RFC 8538 §1, §3, §8](https://www.rfc-editor.org/rfc/rfc8538.html): the Hard Reset Cease subcode (9) and Graceful Restart for `NOTIFICATION` messages
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease subcodes, including 7 (Connection Collision Resolution)
<!-- /only -->
<!-- only: frr -->
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease subcodes, including 4 (Administrative Reset) and 7 (Connection Collision Resolution)
<!-- /only -->
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): the End-of-RIB marker
- [RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1): the Generalized TTL Security Mechanism
- [RFC 4272 §3.2.1.4](https://www.rfc-editor.org/rfc/rfc4272.html#section-3.2.1.4): TCP RST attacks on BGP sessions; [RFC 4271 §8.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-8.1.1): optional acceptance of unconfigured peers; [RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1) and [RFC 1654 §1](https://www.rfc-editor.org/rfc/rfc1654.html): the AS-path idea and classless BGP-4 (Introduction); [RFC 904](https://www.rfc-editor.org/rfc/rfc904.html): EGP's specification, expected to evolve beyond tree-structured topologies (Introduction)
<!-- only: frr -->
- [FRR source, `peer_clear()` in `bgpd/bgpd.c`](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.c): `clear bgp` resets an open session with reason Cease / Administrative Reset
- [RFC 8538 §3, §4](https://www.rfc-editor.org/rfc/rfc8538.html): the Hard Reset Cease subcode (9), which carries the original code and subcode as data, and its use only toward peers that advertised the N bit
- Live output from this lab (Dec 2026, FRR 10.4): `show bgp neighbors 10.0.12.1` on `r1` (`BGP Connect Retry Timer in Seconds: 30`), the OPEN exchange and the `clear bgp` NOTIFICATION captured on `r1:eth1`
<!-- /only -->
