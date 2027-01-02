# NAT traversal: one-way audio, rport, symmetric RTP, STUN, TURN, ICE and SBCs

## Introduction

**The problem.** Web browsing barely notices **Network Address Translation (NAT)**. Your browser opens an outbound
Transmission Control Protocol (TCP) connection, the NAT router rewrites the outer Internet Protocol
(IP) source address and port, and the reply comes straight back through that same mapping.

Voice over IP (VoIP) breaks that assumption. **Session Initiation Protocol (SIP)** and **Session
Description Protocol (SDP)** write IP addresses and User Datagram Protocol (UDP) ports *inside* the
message text, and **Real-time Transport Protocol (RTP)** audio travels on separate ports from SIP
signaling. It is like mailing a letter with "Apt 4B" written inside instead of your street
address: the recipient cannot mail a reply back. That mismatch is the number-one cause of
**one-way audio**—calls that connect normally, yet leave one side hearing dead silence.

**Where it came from.** By January 2001 the problem was on record. RFC 3027,
a survey of protocols that break behind NAT, said SIP would not normally traverse a NAT without a
SIP-aware helper in the NAT itself: a response to a SIP request goes to the port written in the
message, not to the port the request came from, and the IP addresses and ports inside SDP lose their
meaning on the far side. The fixes in this lesson came over the next decade. Jonathan Rosenberg and Henning Schulzrinne wrote RFC 3581, the rport
extension, in August 2003 ([RFC 3581](https://www.rfc-editor.org/rfc/rfc3581.html)). Dan Wing of
Cisco wrote RFC 4961, on symmetric RTP, in July 2007 ([RFC
4961](https://www.rfc-editor.org/rfc/rfc4961.html)). STUN, TURN and ICE took another route, letting
the phone help itself; the fold in the STUN section tells how STUN learned its limits.

This lesson walks through the four ways VoIP crosses NAT:

- **`received` and `rport`** to get SIP responses back through the NAT **pinhole** (the temporary mapping that the phone's own outgoing packet opened);
- **symmetric RTP** to fix one-way audio when at least one side has a public IP;
- **Session Traversal Utilities for NAT (STUN), Traversal Using Relays around NAT (TURN), and
  Interactive Connectivity Establishment (ICE)** for client-driven NAT traversal when both sides sit
  behind NAT;
- **Session Border Controllers (SBCs)** for enterprise and carrier networks.

**Where this lesson fits.** This is the fifth reading of the IP telephony module. It builds on the
addresses that `voip-reading-sip-fundamentals` put in SIP headers and `voip-reading-sdp-and-rtp`
put in SDP. The next reading is `voip-reading-voice-quality-and-qos`. The `voip-nat-signalling`,
`voip-nat-one-way-audio`, `voip-nat-keepalive` and `voip-nat-ice-turn` labs reproduce each problem
and fix here; `voip-reading-webrtc` shows ICE at work in the browser.

## Before you start

- How NAT rewrites addresses: a router replaces the private source address and port of an outgoing
  packet and remembers the pair, so that the reply can find its way back.
- The SIP fundamentals and SIP call flow readings: the Via and Contact headers, REGISTER and INVITE.
- SDP's address and port lines, and RTP on its own UDP ports: the SDP and RTP reading.

## Why NAT causes one-way audio

**The problem.** Alice's desk phone sits on a home Local Area Network (LAN) with private address
`192.168.1.10`. Her home router NATs outbound traffic to public IP `203.0.113.5`. When Alice calls
Bob on a public IP (`198.51.100.50`), Alice's phone only knows its own LAN address. So it writes
`c=IN IP4 192.168.1.10` and `m=audio 16384` inside its SDP offer.

The NAT router translates the outer IP header of Alice's `INVITE` (`192.168.1.10` → `203.0.113.5`),
but it leaves the SDP text untouched. Bob's phone reads `c=IN IP4 192.168.1.10` and sends his RTP
audio to `192.168.1.10:16384`—a private Request for Comments (RFC) 1918 address that Internet
routers drop immediately. Meanwhile, Alice's RTP to Bob (`198.51.100.50:20000`) arrives cleanly.
Result: **Bob hears Alice, but Alice hears dead silence.**

```show
title: "NAT mapping table and one-way audio"
text: "Alice sits behind a NAT router (.1.10 → 203.0.113.5). Watch her RTP reach Bob while Bob's RTP to her private SDP address drops on the Internet."
simplifies: "SIP signaling already succeeded; the card focuses on the SDP c= line and the resulting RTP streams."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice 192.168.1.10"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    bob: {at: [480, 120], kind: phone, label: "bob 198.51.100.50"}
  links: [alice-nat, nat-bob]
tables:
  "NAT translation table":
    columns: [traffic, Alice's private side, public side seen on the Internet]
    rows: [[SIP, "192.168.1.10:5060", "203.0.113.5:49152"]]
simulate:
  - caption: "Alice's INVITE carries her private LAN address in SDP (c=192.168.1.10, port 16384). NAT rewrites the outer IP header to 203.0.113.5, NOT the SDP body."
    send:
      - path: [alice, nat, bob]
        label: "INVITE (c=192.168.1.10)"
        color: "#1c7ed6"
        pdu: {proto: SDP Offer, Outer src: 203.0.113.5, SDP c=: 192.168.1.10, SDP port: 16384}
        tag: [Outer src, SDP c=]
  - caption: "Alice sends RTP from 192.168.1.10:16384 to Bob's public IP 198.51.100.50:20000. NAT creates a pinhole (203.0.113.5:51004) and Bob hears Alice clearly."
    send:
      - path: [alice, nat, bob]
        label: "RTP Alice → Bob"
        color: "#2b8a3e"
        pdu: {proto: RTP, Src: "203.0.113.5:51004", Dst: "198.51.100.50:20000"}
    tables: {"NAT translation table": {set: [[RTP, "192.168.1.10:16384", "203.0.113.5:51004"]]}}
    ports: {bob:nat: {text: "hears Alice", tone: ok}}
  - caption: "Bob obeys Alice's SDP and sends RTP to 192.168.1.10:16384. That private IP is unroutable on the Internet, so the packet never reaches the NAT's pinhole at 203.0.113.5:51004. Alice hears dead silence: one-way audio. The call itself works; only the address written inside the SDP is wrong, which is what the fixes below deal with."
    send:
      - path: [bob, nat]
        label: "RTP → 192.168.1.10"
        color: "#c92a2a"
        drop: "private IP unroutable"
        pdu: {proto: RTP, Src: "198.51.100.50:20000", Dst: "192.168.1.10:16384"}
    ports: {alice:nat: {text: "silence!", tone: bad}}
```

<details class="deeper"><summary>Going deeper: why SIP ALGs in home routers often make things worse</summary>

Many consumer routers ship with a **SIP Application Layer Gateway (ALG)** that inspects UDP port
5060 and tries to rewrite private IPs inside `Via`, `Contact`, and SDP on the fly. In practice,
buggy ALGs often corrupt `Content-Length`, break `Via` branches, or fail completely over Transport
Layer Security (TLS) on port 5061. They also clash with a provider's SBC that already handles NAT
properly. For these reasons, VoIP engineers almost always disable SIP ALG and rely on explicit
standards (`rport`, symmetric RTP, ICE, or an SBC).

</details>

## Fixing SIP signaling: `received` and `rport`

**The problem.** Even before RTP starts, Alice's `REGISTER` or `INVITE` has `Via: SIP/2.0/UDP
192.168.1.10:5060`. If the SIP server replies to `192.168.1.10:5060`, the response is dropped. Even
if the server replies to the public IP `203.0.113.5` on port `5060`, the NAT router mapped Alice's
outbound port to `49152`, so a packet aimed at port `5060` misses the pinhole!

**The fix.** Two RFC parameters work together on the `Via` header:

1. **`received=` (RFC 3261 §18.2.1):** the server compares the IP in `Via` (`192.168.1.10`) with
   the actual packet source IP (`203.0.113.5`) and appends `;received=203.0.113.5`.
2. **`rport` (RFC 3581):** Alice puts an empty `;rport` parameter in her `Via`. When the server
   sees `;rport`, it fills in the actual UDP source port (`;rport=49152`) and sends the response
   back to **`203.0.113.5:49152`** — right through the open NAT pinhole.

**Why SIP needed the fix at all.** Plain SIP over UDP sends a response to a "hybrid" destination:
the IP address comes from the packet that carried the request, but the port comes from the Via
header. RFC 3581 gives the reason for that rule: a server can then take both requests and responses
on one address and port, which helps it scale.

Behind a NAT the same rule breaks, because the reply no longer matches the binding the request
created, and the received parameter already told the client its address but never its port ([RFC
3581 §1](https://www.rfc-editor.org/rfc/rfc3581.html#section-1)).

**What rport costs the client.** The flag has no value. By sending it, the client promises to listen
for the reply on the same address and port it sent from, and, for backward compatibility, on the
port in its Via as well. The binding must also outlive the transaction. RFC 3581 notes that most
UDP bindings seemed to last about a minute, longer than a non-INVITE transaction, but an INVITE can
ring for much longer, so the client SHOULD resend its INVITE every 20 seconds or so to keep the
binding fresh ([RFC 3581 §3](https://www.rfc-editor.org/rfc/rfc3581.html#section-3)).

```text
Example — RFC 3581 Via header before and after the server stamps it
Sent by Alice:
  Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK91a2;rport

Returned by Server in 200 OK:
  Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK91a2;received=203.0.113.5;rport=49152
```

To keep that UDP NAT pinhole from timing out, the phone or server sends periodic keepalives.
RFC 4787 asks NATs to keep an idle UDP mapping for at least 2 minutes, but many expire it sooner.
Common keepalives are short `REGISTER` intervals, SIP `OPTIONS` pings, or the two keepalives that
RFC 5626 standardizes, which a later Part of this lesson takes apart.

```show
title: "Fixing SIP responses with Via received and rport (RFC 3581)"
text: "Alice adds ;rport to her Via header. Watch the server stamp both the real public IP and NAT port so 200 OK returns through the pinhole."
simplifies: "Single REGISTER transaction over UDP through one NAT router."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice .1.10:5060"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    srv: {at: [480, 120], kind: server, label: "SIP server"}
  links: [alice-nat, nat-srv]
tables:
  "NAT UDP pinhole":
    columns: [inside, outside, status]
    rows: []
simulate:
  - caption: "Alice sends REGISTER with ;rport in Via. The NAT router rewrites the outer source to 203.0.113.5:49152 and opens a pinhole."
    send:
      - path: [alice, nat, srv]
        label: "REGISTER (;rport)"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Outer src: "203.0.113.5:49152", Via: "192.168.1.10:5060;rport"}
        tag: [Outer src, Via]
    tables: {"NAT UDP pinhole": {set: [["192.168.1.10:5060", "203.0.113.5:49152", open]]}}
  - caption: "The server sees the mismatch, appends ;received=203.0.113.5;rport=49152, and sends 200 OK straight back to 203.0.113.5:49152. The NAT matches that to its pinhole and delivers it to 192.168.1.10:5060. SIP replies now reach Alice; her audio is a separate stream on other ports, fixed next."
    send:
      - path: [srv, nat, alice]
        label: "200 OK → :49152"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Outer dst: "203.0.113.5:49152", received: 203.0.113.5, rport: 49152}
        new: [received, rport]
        tag: [received, rport]
    ports: {alice:nat: {text: "200 OK arrived", tone: ok}}
```

```show
title: "The same fix in a real run: what alice wrote, what nat1 did, what the PBX answered"
text: "One REGISTER through nat1 in the lab voip-nat-signalling. Follow alice's address from her Via header to nat1's table and back into the PBX's reply."
simplifies: "One REGISTER and its reply; the 401 challenge in between is left out, and the Via branch is not shown. nat1's random public port was 29985 in this run."
scene:
  type: table
  refs: {"Via, as alice sent it": {nat1 side: "nat1: its table row"}, "Via, as the PBX answered": {nat1 side: "nat1: its table row"}}
  from: "voip-nat-signalling run: pjsua log on alice, conntrack -L on nat1, Asterisk 20"
tables:
  "Via, as alice sent it":
    columns: [part, value, nat1 side]
    rows: [[address, "192.168.1.10:5060", inside], [rport, "(empty: please fill in)", inside]]
  "nat1: its table row":
    columns: [side, address and port]
    rows: []
  "Via, as the PBX answered":
    columns: [part, value, nat1 side]
    rows: []
simulate:
  - caption: "alice's phone writes its own private address into Via, 192.168.1.10:5060, and adds an empty ;rport: a request to the server to fill in the port it really sees."
    mark: {"Via, as alice sent it": {rport: {value: info}}}
  - caption: "nat1 rewrites the outer IP and UDP header on the way out and remembers the pair in its table: inside 192.168.1.10:5060, outside 203.0.113.2:29985. It does not touch the SIP text, so Via still says 192.168.1.10."
    tables: {"nat1: its table row": {set: [[inside, "192.168.1.10:5060"], [outside, "203.0.113.2:29985"]]}}
    mark: {"nat1: its table row": {outside: ok}}
  - caption: "The PBX sees the packet come from 203.0.113.2:29985. It stamps both into Via, received=203.0.113.2 (the address) and rport=29985 (the port), and sends its reply there instead of to 192.168.1.10."
    tables: {"Via, as the PBX answered": {set: [[received, "203.0.113.2", outside], [rport, "29985", outside]]}}
    mark: {"Via, as the PBX answered": {received: ok, rport: ok}}
  - caption: "What you end with: the reply goes to nat1's outside address and port, which nat1 matches to its row and delivers to 192.168.1.10:5060. Both arrows land on the same row: what alice wrote is the inside, what the PBX answered is the outside."
```

## Fixing one-way audio: symmetric RTP

**The problem.** `rport` fixes SIP signaling, but RTP media uses different UDP ports negotiated in
SDP. How can Bob—or a Private Branch Exchange (PBX) or SBC—reach Alice's phone if Alice's SDP still
lists `192.168.1.10`?

**The fix.** **Symmetric RTP** (RFC 4961) works like replying to the return address stamped on an
envelope instead of the address written inside the letter. Alice's phone sends and receives RTP on
the **same local UDP port** (`16384`).

The moment Alice sends her first RTP packet to Bob's public IP (`198.51.100.50:20000`), her NAT
router opens a pinhole (`203.0.113.5:51004` ↔ `192.168.1.10:16384`). Bob's server ignores the
private IP in Alice's SDP. Instead, it **learns `203.0.113.5:51004` from the source header of
Alice's first arriving RTP packet**—a technique called *latching* (RFC 7362)—and sends its own RTP
straight back to `203.0.113.5:51004`.

```show
title: "The same call fixed by symmetric RTP (RFC 4961)"
text: "Bob's server learns Alice's real public RTP address (203.0.113.5:51004) from her first incoming voice packet and replies right back through the NAT pinhole."
simplifies: "Bob is on a public IP (such as a PBX or SBC) with symmetric RTP (comedia / latch) enabled."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice .1.10:16384"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    bob: {at: [480, 120], kind: pbx, label: "PBX/Bob .50:20000"}
  links: [alice-nat, nat-bob]
tables:
  "Bob's learned RTP target":
    columns: [source, target IP:port, audio]
    rows: [["SDP c=/m=", "192.168.1.10:16384", "unusable"]]
simulate:
  - caption: "Alice sends her first RTP packet from 192.168.1.10:16384 to Bob (.50:20000). NAT opens pinhole 203.0.113.5:51004."
    send:
      - path: [alice, nat, bob]
        label: "RTP (opens pinhole)"
        color: "#e8590c"
        pdu: {proto: RTP, Outer src: "203.0.113.5:51004", Outer dst: "198.51.100.50:20000"}
    tables: {"Bob's learned RTP target": {set: [["Symmetric latch", "203.0.113.5:51004", "learned!"]]}}
  - caption: "Bob latches onto 203.0.113.5:51004 instead of 192.168.1.10 and sends his RTP straight back through the open NAT pinhole. Two-way audio works!"
    send:
      - path: [bob, nat, alice]
        label: "RTP → 203.0.113.5:51004"
        color: "#2b8a3e"
        pdu: {proto: RTP, Outer dst: "203.0.113.5:51004", Translated: "192.168.1.10:16384"}
    ports: {alice:nat: {text: "2-way audio!", tone: ok}, bob:nat: {text: "2-way audio!", tone: ok}}
    tables: {"Bob's learned RTP target": {set: [["Symmetric latch", "203.0.113.5:51004", "2-way OK"]]}}
```

Notice the one limit of symmetric RTP: **at least one side must have a reachable public IP**. If
*both* Alice and Bob sit behind NATs and try to send direct peer-to-peer RTP, neither knows the
other's public IP/port first. That is where STUN, TURN, ICE or an SBC come in.

**Why "symmetric" had to be written down.** TCP sends and receives on the same local port by its
nature, but UDP doesn't have to, and RTP never said which port to send from. RFC 4961 notes that
many firewalls, NATs and RTP implementations already expected symmetric RTP and failed without it,
yet the term had never been defined.

The RFC makes it REQUIRED in two places: behind a NAT with no Application Layer Gateway (ALG), and
through Session Border Controllers (SBCs) and other relays such as TURN. It also notes a firewall
can keep a tighter per-call filter when it can expect symmetric media, finds no case where it is
harmful, and so RECOMMENDS it for every two-way stream ([RFC 4961 §1,
§4](https://www.rfc-editor.org/rfc/rfc4961.html#section-4)).

<details class="deeper"><summary>Going deeper: where latching came from, and what it risks</summary>

Latching predates the standard tools. RFC 7362 (Emil Ivov, Hadriel Kaplan and Dan Wing, September
2014) records that STUN, TURN and ICE did not exist when SIP began to be deployed, and early STUN
was unreliable. So the SBCs that SIP providers already ran began to use their own, proprietary ways
to carry calls across NATs. These were usually invisible to the phones, and relied on learning the
address and port from arriving packets ([RFC 7362 §1](https://www.rfc-editor.org/rfc/rfc7362.html#section-1)).

The cost is trust. A device that latches onto whoever sends first may latch onto an attacker. RFC
7362 contrasts this with ICE, whose ice-ufrag and ice-pwd tokens confirm the peer before any media
flows. Without such tokens, an attacker can flood an SBC's latching ports so calls fail, or send
media first and hope to receive the call's audio. The common defense is restricted latching: the
SBC latches only to packets from the public IP address the phone used for its SIP signaling. That
still leaves a gap when the attacker sits behind the same NAT as the phone, which the RFC flags as
a particular concern with Carrier-Grade NATs (CGNs) that front many customers ([RFC 7362 §5](https://www.rfc-editor.org/rfc/rfc7362.html#section-5)).

</details>

## What a NAT really does: mapping, filtering and timers (RFC 4787)

**The problem.** Engineers used to sort NATs into four boxes: "full cone", "restricted cone", "port
restricted cone" and "symmetric". RFC 4787 (January 2007), the Internet Engineering Task Force's
(IETF's) list of behavior requirements for NATs that carry unicast UDP, says that terminology caused
much confusion and proved inadequate for real NATs. Instead it describes each behavior on its own.
Three of them decide whether a voice call gets through.

**Mapping: which outside port do I get?** Alice sends from her inside address and port, call it
`X:x` (`192.168.1.10:16384`). The NAT picks an outside address and port for it. When she then sends
from the *same* `X:x` to a second destination, does the NAT reuse that outside port?

- **Endpoint-Independent Mapping:** yes, for every destination. The port the STUN server saw is the
  port Bob will see. This is the old "cone".
- **Address-Dependent Mapping:** only if the new destination has the same IP address, whatever its
  port.
- **Address and Port-Dependent Mapping:** only for the same IP address *and* port. Every new
  destination gets a fresh outside port. This is the old "symmetric" NAT, and it is the case where a
  STUN answer is useless to anyone but the STUN server.

RFC 4787's first requirement is blunt: a NAT MUST have Endpoint-Independent Mapping, because without
it, NAT traversal methods fail and calls need a relay. Note that the mapping choice changes nothing
about security; RFC 4787 says security comes entirely from filtering.

**Filtering: who may send *in*?** Once a mapping exists, which outside senders may use it?

- **Endpoint-Independent Filtering:** anyone who sends to the outside port reaches Alice.
- **Address-Dependent Filtering:** only IP addresses Alice has already sent to.
- **Address and Port-Dependent Filtering:** only the exact address and port she has already sent to.

RFC 4787 recommends Endpoint-Independent Filtering when application transparency matters most, and
Address-Dependent Filtering when stricter filtering matters more. That is why ICE sends checks from
*both* ends: Alice's own outbound packet to Bob opens her filter for him.

**Timers: how long does the pinhole stay open?** RFC 4787 says a UDP mapping MUST NOT expire in less
than 2 minutes of silence and recommends a default of 5 minutes or more. Only packets going *out*
are required to refresh it. So it is the phone, not the server, that must keep sending.

Two more rules matter for voice. RFC 4787 says a NAT MUST support **hairpinning**, so two phones
behind the same NAT can reach each other through their public addresses. And it says NAT ALGs for
UDP protocols SHOULD be turned off, the standards view of the SIP ALG problem from the first Part.

```show
title: "One NAT, three questions: mapping, filtering, timer"
text: "Alice talks to a STUN server and then to Bob. Watch which outside port each kind of mapping gives her, who may send in, and what happens when she goes quiet."
simplifies: "One NAT is shown with two mapping and two filtering behaviors side by side in the table; the address-dependent middle cases are left out. Ports are the lesson's examples; the 2-minute figure is RFC 4787's minimum."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice :16384"}
    nat: {at: [240, 130], kind: router, label: "NAT 203.0.113.5"}
    stun: {at: [470, 40], kind: server, label: "STUN server"}
    bob: {at: [470, 130], kind: phone, label: "bob"}
    carol: {at: [470, 220], kind: host, label: "carol (stranger)"}
  links: [alice-nat, nat-stun, nat-bob, nat-carol]
tables:
  "RFC 4787 behaviors":
    columns: [question, endpoint-independent, address and port-dependent]
    rows: []
simulate:
  - caption: "Mapping, first packet: alice sends from :16384 to the STUN server. Either kind of NAT gives her outside port :51004 for this destination."
    send:
      - {path: [alice, nat, stun], label: "to STUN", color: "#1c7ed6", pdu: {proto: UDP, Inside: "192.168.1.10:16384", Outside: "203.0.113.5:51004"}}
    tables: {"RFC 4787 behaviors": {set: [["port toward STUN", ":51004", ":51004"]]}}
  - caption: "Mapping, second destination: she sends from the same :16384 to bob. Endpoint-independent mapping reuses :51004; address and port-dependent mapping (the old symmetric NAT) picks a new port, :51099."
    send:
      - {path: [alice, nat, bob], label: "to bob", color: "#e8590c"}
    ports: {nat:bob: {text: ":51004 or :51099", tone: warn}}
    tables: {"RFC 4787 behaviors": {set: [["port toward bob", ":51004 (same)", ":51099 (new)"]]}}
  - caption: "Filtering: carol, whom alice never contacted, sends to :51004. Endpoint-independent filtering lets her in; address and port-dependent filtering drops her packet, because alice never sent to carol."
    send:
      - {path: [carol, nat], label: "to :51004", color: "#c92a2a", drop: "filtered"}
    ports: {nat:carol: {text: "in or dropped", tone: warn}}
    tables: {"RFC 4787 behaviors": {set: [["carol sends in", "allowed", "dropped"]]}}
  - caption: "Timer: alice stops sending. RFC 4787 says the mapping must survive at least 2 minutes of silence; after that the NAT may forget it, and a packet for alice finds no pinhole. What you end with: mapping decides whether STUN's answer is true, filtering decides who may send in, and the timer decides how often the phone must speak first."
    send:
      - {path: [bob, nat], label: "after idle", color: "#c92a2a", drop: "mapping expired"}
    ports: {alice:nat: {text: "keepalive needed", tone: bad}}
    tables: {"RFC 4787 behaviors": {set: [["idle mapping kept", "2 min minimum", "2 min minimum"]]}}
```

## STUN, TURN and ICE: client-driven NAT traversal

**The problem.** When two endpoints—such as two WebRTC browsers or remote softphones—both sit
behind NATs and firewalls, how can they find a working media path between them?

**Why three standards.** The first STUN, in 2003, let a phone ask a public server for its outside address and
hoped that address would work for every peer. It did for some and not for others, with no way to tell which.
So its successor, RFC 5389, decided that **STUN is not a NAT traversal solution by itself, but a tool for
one**, and left the job of finding a working path to ICE. That is the division of labor: STUN discovers
addresses, TURN relays, ICE tests and picks. (The fold below has the history.)

```show
title: "From 'what NAT am I behind?' to 'which path works?'"
text: Step through a 2003-style STUN check that works for one peer and fails for another, then ICE testing both paths.
simplifies: One NAT that maps ports differently per destination, and two peers; ICE's candidate gathering, priorities and TURN relay are condensed into one test step.
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: alice}
    nat: {at: [230, 120], kind: router, label: NAT}
    stun: {at: [460, 30], kind: server, label: STUN server}
    bob: {at: [690, 120], kind: phone, label: bob}
    carol: {at: [460, 230], kind: phone, label: carol}
  links: [alice-nat, nat-stun, nat-bob, nat-carol]
simulate:
  - caption: "alice asks the STUN server what her address looks like from outside. The answer is the NAT's public address and port 51004."
    send:
      - {path: [alice, nat, stun], label: Binding Request, color: "#1c7ed6"}
      - {path: [stun, nat, alice], label: "you are :51004", color: "#2b8a3e", at: 0.6}
  - caption: "She gives that address to carol, and it works: this NAT happened to keep port 51004 for carol too."
    send:
      - {path: [carol, nat, alice], label: "RTP to :51004", color: "#2b8a3e"}
    ports: {nat:carol: {text: works, tone: ok}}
  - caption: "She gives the same address to bob, and his audio is dropped: toward bob the NAT chose a different port. RFC 3489's address and NAT type gave alice no way to know."
    send:
      - {path: [bob, nat], label: "RTP to :51004", color: "#c92a2a", drop: no mapping}
    ports: {nat:bob: {text: fails, tone: bad}}
  - caption: "The 2008 to 2010 answer: STUN becomes a tool, and ICE tests each candidate path with real checks and uses one that answers, relaying through TURN if none does."
    send:
      - {path: [alice, nat, bob], label: connectivity check, color: "#1c7ed6"}
      - {path: [bob, nat, alice], label: check answered, color: "#2b8a3e", at: 0.6}
    ports: {nat:bob: {text: tested path, tone: ok}}
```

**The fix.** Three standards build on each other:

1. **Session Traversal Utilities for NAT (STUN, RFC 8489):** think of asking a friend outside your
   building what return address your letter arrived with. Alice sends a 20-byte UDP **Binding
   Request** to a public STUN server (default port **3478**). The server replies with a **Binding
   Success Response** carrying an **`XOR-MAPPED-ADDRESS`** attribute—Alice's public IP and port as
   seen from the Internet (XORed with the magic cookie `0x2112A442` so naive NAT ALGs do not
   corrupt it).
   - **When STUN works:** behind an **endpoint-independent mapping** ("cone") NAT, Alice's local
     port `16384` gets the *same* public port `51004` whether she talks to the STUN server or to
     Bob.
   - **When STUN fails:** behind an **endpoint-dependent mapping** (**symmetric NAT**, common on
     corporate firewalls and mobile carrier NATs), talking to STUN maps to port `51004`, while
     talking to Bob maps to a *different* port `51099`. The STUN answer is useless to Bob.

```figure
type: header
title: "The 20-byte STUN message header (Binding Request)"
note: "Layout from RFC 8489 §5. STUN attributes (such as XOR-MAPPED-ADDRESS) follow the 20-byte header."
fields:
  - {name: Zero, short: "00", bits: 2, value: 0, about: "Most significant 2 bits are always 00 (distinguishes STUN from RTP/DTLS when muxed)"}
  - {name: STUN Message Type, short: Type, bits: 14, value: "0x0001", highlight: true, about: "0x0001 = Binding Request, 0x0101 = Binding Success Response"}
  - {name: Message Length, short: Length, bits: 16, value: 0, about: "Byte length of STUN attributes following the 20-byte header"}
  - {name: Magic Cookie, bits: 32, value: "0x2112A442", highlight: true, about: "Fixed value 0x2112A442 identifying RFC 5389 / RFC 8489 STUN"}
  - {name: Transaction ID, bits: 96, value: "96-bit random", about: "Cryptographically random 96-bit ID matching responses to requests"}
```

```show
title: "STUN works on cone NAT, but fails on symmetric NAT"
text: "The same question to the STUN server, asked behind two kinds of NAT. Watch whether the public port STUN reports is the port Bob can actually reach Alice on."
simplifies: "One STUN server on UDP 3478; Bob is drawn on a public address so only Alice's NAT matters. The two NAT types are shown one after the other on the same drawing; port numbers are the lesson's examples."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice :16384"}
    nat: {at: [220, 120], label: "NAT 203.0.113.5"}
    stun: {at: [460, 40], kind: server, label: "STUN :3478"}
    bob: {at: [460, 200], kind: phone, label: "bob :20000"}
  links: [alice-nat, nat-stun, nat-bob]
tables:
  "NAT ports for alice:16384":
    columns: [NAT type, port STUN reports, port used toward Bob, "Bob reaches Alice?"]
    rows: []
simulate:
  - caption: "Cone NAT (endpoint-independent mapping): Alice asks the STUN server what her address looks like from outside. The answer, in XOR-MAPPED-ADDRESS, is 203.0.113.5:51004. She puts that in her SDP."
    send:
      - path: [alice, nat, stun]
        label: "Binding Request"
        color: "#1c7ed6"
        pdu: {proto: STUN, Type: "Binding Request", Cookie: "0x2112A442"}
      - path: [stun, nat, alice]
        label: "XOR-MAPPED :51004"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: STUN, XOR-MAPPED: "203.0.113.5:51004"}
    tables: {"NAT ports for alice:16384": {set: [["Cone", ":51004", "?", "?"]]}}
  - caption: "Alice sends RTP to Bob. A cone NAT reuses the SAME public port (51004) for every destination, so Bob's audio, sent to the :51004 from Alice's SDP, comes straight back in. STUN's answer was right."
    send:
      - path: [alice, nat, bob]
        label: "RTP from :51004"
        color: "#e8590c"
      - path: [bob, nat, alice]
        label: "RTP → :51004"
        color: "#c2255c"
        at: 0.7
    ports: {nat:bob: {text: "2-way audio", tone: ok}}
    tables: {"NAT ports for alice:16384": {set: [["Cone", ":51004", ":51004 (same)", "yes"]]}}
  - caption: "Now a symmetric NAT (endpoint-dependent mapping). STUN again reports :51004, and Alice advertises it. But when she sends to Bob, a different destination, the NAT gives her a NEW public port, :51099."
    send:
      - path: [alice, nat, stun]
        label: "Binding Request"
        color: "#1c7ed6"
      - path: [stun, nat, alice]
        label: "XOR-MAPPED :51004"
        color: "#2b8a3e"
        at: 0.5
      - path: [alice, nat, bob]
        label: "RTP from :51099"
        color: "#e8590c"
        at: 1.0
    ports: {nat:bob: {text: "maps to :51099", tone: warn}}
    tables: {"NAT ports for alice:16384": {set: [["Symmetric", ":51004", ":51099 (different)", "?"]]}}
  - caption: "Bob sends his audio to :51004, the port in Alice's SDP. On a symmetric NAT that mapping belongs to the STUN server only, so the NAT drops Bob's packets."
    send:
      - path: [bob, nat]
        label: "RTP → :51004"
        color: "#c92a2a"
        drop: "not Bob's mapping"
        pdu: {proto: RTP, Dst: "203.0.113.5:51004", Bob's mapping: ":51099"}
    ports: {nat:bob: {text: "needs TURN", tone: bad}}
    tables: {"NAT ports for alice:16384": {set: [["Symmetric", ":51004", ":51099 (different)", "no"]]}}
  - caption: "What you end with: STUN tells you your public address as one server sees it. Behind a cone NAT that is the address everyone sees; behind a symmetric NAT it isn't, and the call needs a relay (TURN, next) or an SBC."
```

**Reading the answer: `XOR-MAPPED-ADDRESS` by hand.** RFC 8489 §14.2 says the server does not write
Alice's address in plain binary. It combines the port, by exclusive OR (XOR), with the top 16 bits of the magic cookie
(`0x2112`), and an IPv4 address with the whole cookie (`0x2112A442`). Why the disguise? The RFC
explains that some NATs, in a misguided attempt at a generic ALG, rewrote any 32-bit value that
looked like their own public address, which broke STUN and its integrity check.

Work it through for Alice. Her outside port 51004 is `0xC73C`. XOR it with `0x2112` and you get
`0xE62E`, which is 58926: that is the number on the wire. Her outside address `203.0.113.5` is
`CB.00.71.05`; XOR it byte by byte with `21.12.A4.42` and you get `EA.12.D5.47`, which reads as
`234.18.213.71`. A NAT scanning the packet for `203.0.113.5` finds nothing to rewrite. Alice's phone
runs the same XOR again and gets her real address back.

**Reliability without TCP.** A Binding Request over UDP can be lost, so the client retransmits.
RFC 8489 recommends a first retransmission timeout of 500 ms that doubles each time, up to 7
requests (`Rc`). With those defaults, requests leave at 0, 500, 1500, 3500, 7500, 15500 and 31500
ms, and the client gives up at 39500 ms. The 96-bit transaction ID matches each answer to its
request.

**Sharing one port with the voice.** The first two bits of every STUN message are zero. RFC 5764,
which runs STUN, Datagram Transport Layer Security (DTLS) and RTP on one port, uses that: a first byte
of 0 or 1 is STUN, 20 to 63 is DTLS, and 128 to 191 is RTP. That is how ICE checks and keepalives
can travel on the very port the audio uses.

<details class="deeper"><summary>Going deeper: how STUN learned its limits, 2003 to 2010</summary>

So in March 2003 RFC 3489 let the endpoint help itself. STUN, then short for Simple Traversal of
User Datagram Protocol (UDP) Through NATs, let a phone ask a public server for its outside address.
It also tried to classify the NAT in front of it by type. In October 2008 its successor, RFC 5389,
reported that addresses learned this way worked with some peers but not others, with no way to tell
which, and that the classification algorithm was faulty, because many NATs fit none of its types.

RFC 5389 kept the acronym but took a new name, Session Traversal Utilities for NAT. ICE was
published as RFC 5245 in April 2010, and RFC 8445 has since replaced it.

</details>

## TURN: allocations, permissions and channels (RFC 8656)

**The problem.** When neither side can reach the other directly, for example Bob behind an address
and port-dependent mapping NAT, somebody on the public Internet has to carry the packets.

**The fix.** **Traversal Using Relays around NAT (TURN)** extends STUN so Alice can rent a public
address on a relay server. TURN runs on the same ports as STUN: 3478 for UDP and TCP, and 5349 for
TURN over TLS or DTLS. It works in four steps.

1. **Allocate, and prove who you are.** Relaying is an open door through a firewall, so RFC 8656
   says the server requires the client to authenticate, typically with STUN's long-term credential
   mechanism. Alice's first `Allocate` request has no credentials, so the server answers `401
   (Unauthorized)` with a realm and a nonce. She sends it again with her username and a
   `MESSAGE-INTEGRITY` hash. The success response carries `XOR-RELAYED-ADDRESS`, her new public
   relayed address (say `198.51.100.80:60010`), and `XOR-MAPPED-ADDRESS`, her server-reflexive
   address, so one exchange gives ICE two candidates.
2. **Keep it alive.** An allocation lasts 10 minutes by default. Alice sends a `Refresh` request
   before it runs out, and a `Refresh` with a lifetime of zero deletes it when the call ends.
3. **Say who may reach you.** A relayed address does not accept packets from just anyone. RFC 8656
   says TURN **permissions** copy the address-restricted filtering of an RFC 4787 NAT: the server
   relays a datagram to Alice only if its source IP address matches a permission she installed
   with `CreatePermission`. A permission expires after 5 minutes unless refreshed.
4. **Send the voice cheaply.** There are two ways to pass packets through the relay:
   - Alice can wrap each packet in a `Send` indication, and the server hands Bob's packets back in
     `Data` indications. RFC 8656 notes that these add 36 bytes to every packet, a real cost for
     VoIP. For a 20 ms G.711 packet (160 bytes of audio plus a 12-byte RTP header), 36 bytes is
     about a fifth more.
   - So Alice binds a **channel** with `ChannelBind`: a number from `0x4000` to `0x4FFF` that stands
     for Bob's address. After that each packet travels in a **ChannelData** message with only a
     4-byte header. A channel binding lasts 10 minutes and also installs the permission.

TURN works across almost any NAT, at the cost of relay bandwidth and an extra hop for every packet.
That is why ICE treats it as the last resort.

```show
title: "A TURN allocation: from 401 to ChannelData"
text: "Alice rents a public address on a TURN server, lets Bob in, and then sends her voice on a channel. Watch the overhead per packet shrink."
simplifies: "UDP throughout, one peer, and no NAT drawn between Alice and the server; the nonce, username and hash values are not shown. Addresses and the channel number are the lesson's examples; the lifetimes and overheads are RFC 8656's."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice (client)"}
    turn: {at: [270, 130], kind: server, label: "TURN :3478"}
    bob: {at: [500, 130], kind: phone, label: "bob (peer)"}
  links: [alice-turn, turn-bob]
tables:
  "TURN server: alice's allocation":
    columns: [item, value, lifetime]
    rows: []
simulate:
  - caption: "Alice sends Allocate with no credentials. The server refuses with 401 (Unauthorized) and a realm and nonce: relaying for strangers would open a hole in any firewall."
    send:
      - {path: [alice, turn], label: "Allocate", color: "#1c7ed6", pdu: {proto: TURN Allocate, Credentials: none}}
      - {path: [turn, alice], label: "401 + realm, nonce", color: "#c92a2a", at: 0.6}
  - caption: "She retries with her username and a MESSAGE-INTEGRITY hash. The success response gives her a relayed address, 198.51.100.80:60010, and tells her the address the server saw her come from."
    send:
      - {path: [alice, turn], label: "Allocate + creds", color: "#1c7ed6"}
      - {path: [turn, alice], label: "success", color: "#2b8a3e", at: 0.6, pdu: {proto: TURN success, XOR-RELAYED: "198.51.100.80:60010", LIFETIME: "600 s"}, new: [XOR-RELAYED]}
    tables: {"TURN server: alice's allocation": {set: [[relayed address, "198.51.100.80:60010", "10 min"]]}}
  - caption: "Bob tries to send to the relayed address before Alice has let him in. There is no permission for his IP address, so the server silently discards his packet."
    send:
      - {path: [bob, turn], label: "to :60010", color: "#c92a2a", drop: "no permission"}
  - caption: "Alice binds channel 0x4000 to Bob's address. That also installs a permission for his IP address."
    send:
      - {path: [alice, turn], label: "ChannelBind 0x4000", color: "#1c7ed6"}
      - {path: [turn, alice], label: "success", color: "#2b8a3e", at: 0.6}
    tables: {"TURN server: alice's allocation": {set: [[permission, "bob's IP", "5 min"], [channel 0x4000, "bob's address", "10 min"]]}}
  - caption: "Now the voice flows as ChannelData with a 4-byte header instead of a 36-byte Send or Data indication. What you end with: a public address that only Bob may use, kept alive by Refresh and ChannelBind, at the price of every packet crossing the relay."
    send:
      - {path: [alice, turn, bob], label: "ChannelData → RTP", color: "#2b8a3e", pdu: {proto: ChannelData, Channel: "0x4000", Header: "4 bytes"}}
      - {path: [bob, turn, alice], label: "RTP → ChannelData", color: "#c2255c", at: 0.5}
    ports: {turn:bob: {text: "relayed", tone: ok}}
```

## ICE: candidates, priorities, checks and nomination (RFC 8445)

**The problem.** Alice now holds up to three addresses: her host address, her server-reflexive
address from STUN and her relayed address from TURN. Bob holds the same. Which pair will work?
Guessing is what failed in 2003.

**Why ICE tests instead of predicting.** RFC 8445 lays out the history. Session protocols such as SIP want media to flow
directly between the two ends, with no application-layer relay in the middle, to cut delay, packet loss and running
cost. Earlier fixes (ALGs, a middlebox control protocol, classic STUN, Realm Specific IP) each
worked in some network layouts and failed in others. That made administrators and implementers
guess at the layout, which the RFC calls a source of "complexity and brittleness".

ICE drops the guess: it swaps many addresses and lets real connectivity checks decide. Because it
tries pairs systematically, it keeps going until one works. The ordering is there for speed and
quality, ranking direct routes above routes through NATs or relays ([RFC 8445 §1,
§2](https://www.rfc-editor.org/rfc/rfc8445.html#section-2)).

**The fix.** **Interactive Connectivity Establishment (ICE)** tests the pairs and keeps one that
answers. It works in five steps.

1. **Gather candidates.** Each endpoint collects **host** (local interface), **srflx**
   (server-reflexive, from STUN) and **relay** (from TURN) candidates. It lists them in SDP as
   `a=candidate:` lines:
   ```text
   Example — ICE candidates in SDP, priorities from RFC 8445's recommended values
   a=candidate:1 1 UDP 2130706431 192.168.1.10 16384 typ host
   a=candidate:2 1 UDP 1694498815 203.0.113.5 51004 typ srflx raddr 192.168.1.10 rport 16384
   a=candidate:3 1 UDP 16777215 198.51.100.80 60010 typ relay raddr 203.0.113.5 rport 51004
   ```
2. **Give each candidate a priority.** RFC 8445 §5.1.2 gives the formula: priority = 2^24 × type
   preference + 2^8 × local preference + (256 − component ID). The recommended type preferences are
   126 for host, 110 for peer-reflexive, 100 for server-reflexive and 0 for relayed, and a phone
   with a single IP address should use a local preference of 65535. For component 1 (RTP) that gives
   exactly the numbers above: 126 × 16777216 + 65535 × 256 + 255 = 2130706431 for the host
   candidate, 1694498815 for srflx and 16777215 for relay. A type preference of 0 means "last
   resort".
3. **Pair them and sort.** Each local candidate is paired with the peer's candidates. One agent is
   **controlling**: when both are full ICE agents, it is the one that started ICE processing. With G the controlling agent's candidate priority and D the controlled agent's, the pair
   priority is 2^32 × min(G,D) + 2 × max(G,D) + (1 if G > D, else 0). The smaller of the two counts
   most, so a pair is only as good as its weaker end.
4. **Check them.** Each check is a STUN Binding Request sent from the local candidate to the remote
   one.
   - It is protected by STUN's short-term credentials: the username is the peer's `ufrag` and your
     own, joined by a colon, and the password is the one the peer sent in SDP.
   - Each pair moves through the states Frozen, Waiting, In-Progress, and then Succeeded or Failed.
     Checks are paced, a new one every `Ta`, which RFC 8445 sets to 50 ms by default.
   - When a check arrives from a pair you have not tried yet, you answer with a **triggered check**
     back along the same path, which is how both NAT pinholes open at once.
   - An answer from an address you did not know about becomes a new **peer-reflexive** candidate.
5. **Nominate.** When the controlling agent is satisfied, it repeats the check on its chosen valid
   pair with the `USE-CANDIDATE` attribute. That pair becomes the selected pair and the voice uses
   it. RFC 8445 dropped RFC 5245's "aggressive nomination": data may now flow on any valid pair, so
   there is no need to nominate early. Afterwards each side keeps the selected pair warm with a
   keepalive at least every `Tr`, which RFC 8445 says should be 15 seconds and never less.

```mermaid
flowchart TD
  G["1. Gather candidates<br/>(host, STUN srflx, TURN relay)"] --> E["2. Exchange candidates<br/>in SDP offer/answer"]
  E --> C["3. Run STUN connectivity checks<br/>on candidate pairs (highest priority first)"]
  C --> D{"Direct pair<br/>(host or srflx) works?"}
  D -- "Yes" --> P["4. Nominate direct pair<br/>(lowest latency, no relay cost)"]
  D -- "No (symmetric NAT / firewall)" --> T["4. Nominate TURN relay pair<br/>(works when no direct path does)"]
```

```show
title: "ICE connectivity checks: trying host, srflx and TURN relay"
text: "Alice and Bob are both behind NATs. Watch ICE test candidate pairs in priority order and nominate the best working path."
simplifies: "Alice is the controlling agent, and the NAT routers are not drawn: the alice–bob line is the direct path ICE tries. Real ICE pairs every candidate on both sides and learns extra candidates from the checks; three pairs stand for them here."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (NAT A)"}
    turn: {at: [260, 40], kind: server, label: "TURN relay"}
    bob: {at: [480, 120], kind: phone, label: "bob (sym NAT B)"}
  links: [alice-bob, alice-turn, turn-bob]
tables:
  "ICE candidate pairs":
    columns: [pair, priority, check result]
    rows:
      - ["host ↔ host", high, waiting]
      - ["srflx ↔ srflx", medium, waiting]
      - ["relay ↔ srflx", low, waiting]
simulate:
  - caption: "Pair 1 (host ↔ host), the highest priority: Alice sends a STUN connectivity check to Bob's private LAN address. They are on different networks, so no answer ever comes back and the pair fails."
    send:
      - path: [alice, bob]
        label: "STUN check (host)"
        color: "#c92a2a"
        drop: "private IP"
        pdu: {proto: ICE Check, Pair: "host ↔ host", Result: Failed}
    tables: {"ICE candidate pairs": {set: [["host ↔ host", high, failed]]}}
  - caption: "Pair 2 (srflx ↔ srflx): STUN check to Bob's STUN-mapped port also fails because Bob sits behind a symmetric NAT."
    send:
      - path: [alice, bob]
        label: "STUN check (srflx)"
        color: "#c92a2a"
        drop: "symmetric NAT"
        pdu: {proto: ICE Check, Pair: "srflx ↔ srflx", Result: Failed}
    tables: {"ICE candidate pairs": {set: [["srflx ↔ srflx", medium, failed]]}}
  - caption: "Pair 3, through the TURN relay: the check succeeds in both directions. Alice nominates it (USE-CANDIDATE) and RTP flows over the relay. Two-way audio works at the cost of an extra hop, and ICE used the relay only because both direct pairs failed."
    send:
      - path: [alice, turn, bob]
        label: "STUN check (TURN)"
        color: "#2b8a3e"
        pdu: {proto: ICE Check, Pair: "relay ↔ srflx", Nominated: "USE-CANDIDATE"}
      - path: [bob, turn, alice]
        label: "STUN OK → RTP"
        color: "#2b8a3e"
        at: 0.7
    ports: {turn:alice: {text: "nominated", tone: ok}}
    tables: {"ICE candidate pairs": {set: [["relay ↔ srflx", low, "succeeded · nominated"]]}}
```

## Keeping the path open: SIP Outbound and keepalives (RFC 5626)

**The problem.** Everything so far happens when a call starts. But a phone also has to be *reachable*
between calls. Its registration lives in a NAT mapping that the NAT forgets after a quiet spell, and
when that happens the next INVITE for Alice hits a closed pinhole. Some NATs, RFC 5626 notes, time out
UDP after as little as 30 seconds.

**The fix.** RFC 5626, "Managing Client-Initiated Connections in SIP" and usually called **SIP
Outbound**, turns the phone's outgoing registration into a long-lived **flow** that the server sends
everything back over, and keeps that flow alive.

- **Name the device and the flow.** Each phone has a permanent instance ID, a Uniform Resource Name
  (URN) sent as `+sip.instance` in its `Contact`, and a `reg-id` for each flow. With them the
  registrar can tell a phone that rebooted (same instance, same `reg-id`, new flow) from a second
  phone on the same account. A phone may register over two flows, to two edge proxies, for
  redundancy.
- **Keepalive over UDP: STUN.** On UDP the proxy or registrar acts as a limited STUN server on its
  SIP port. Without a server hint, the phone sends a Binding Request every 24 to 29 seconds, chosen
  at random each time. RFC 5626 explains the numbers: 29 seconds stays under NATs that time out at
  30, and the random spread keeps thousands of phones from pinging in step. There is a bonus: if the
  `XOR-MAPPED-ADDRESS` in the answer changes, the NAT has rebooted or remapped the phone, and the
  phone MUST treat the flow as failed and register again.
- **Keepalive over TCP or TLS: the double-CRLF ping.** On a connection the ping is a double carriage
  return line feed (CRLF), and the pong is a single CRLF, sent between SIP messages and, over TLS, inside the
  encrypted channel. If no pong comes back within 10 seconds, the flow is dead. The default interval
  is 95 to 120 seconds, or 672 to 840 seconds where battery life matters.
- **The server can set the pace.** A `Flow-Timer` header in the `200 OK` to `REGISTER` says how many
  seconds the server will wait without a keepalive. The phone must ping at least that often, at a
  random point between 80% and 100% of it: for 120 seconds, between 95 and 120.

The CRLF ping is for connections only; RFC 5626 says it MUST NOT be used on UDP, and the STUN ping
MUST NOT be used on TCP. Without SIP Outbound, phones fall back on re-registering every minute or two
or on `OPTIONS` pings, which keep the mapping but cannot tell the phone that its outside address has
changed.

```show
title: "SIP Outbound keepalives: a STUN ping that notices a NAT reboot"
text: "Alice registers over UDP and pings the registrar's SIP port with STUN. Watch the answer change when the NAT forgets her, and what she does about it."
simplifies: "One UDP flow to one edge proxy with no Flow-Timer, so the 24 to 29 second default applies; the 401 challenge, the reg-id and the second flow are left out. Ports are the lesson's examples."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice :5060"}
    nat: {at: [260, 130], kind: router, label: "NAT 203.0.113.5"}
    reg: {at: [480, 130], kind: server, label: "edge proxy :5060"}
  links: [alice-nat, nat-reg]
tables:
  "alice's flow":
    columns: [time, mapped address, flow]
    rows: []
simulate:
  - caption: "Alice registers with +sip.instance and reg-id=1 in her Contact. The NAT maps her to 203.0.113.5:49152 and the proxy will send her calls back down this flow."
    send:
      - {path: [alice, nat, reg], label: "REGISTER (reg-id=1)", color: "#1c7ed6", pdu: {proto: SIP REGISTER, Outer src: "203.0.113.5:49152", Contact: "+sip.instance, reg-id=1"}}
      - {path: [reg, nat, alice], label: "200 OK", color: "#2b8a3e", at: 0.6}
    tables: {"alice's flow": {set: [["0 s", "203.0.113.5:49152", "up"]]}}
  - caption: "About 26 seconds later, a random point between 24 and 29, she sends a STUN Binding Request to the proxy's SIP port. The answer's XOR-MAPPED-ADDRESS is unchanged, and the packet refreshed her NAT mapping on the way out."
    send:
      - {path: [alice, nat, reg], label: "STUN ping", color: "#1c7ed6"}
      - {path: [reg, nat, alice], label: "you are :49152", color: "#2b8a3e", at: 0.6}
    tables: {"alice's flow": {set: [["~26 s", "203.0.113.5:49152", "up (refreshed)"]]}}
  - caption: "The NAT reboots and forgets her. Her next ping leaves on a new mapping, and the answer says :50311. A changed XOR-MAPPED-ADDRESS means a changed flow, so RFC 5626 says she MUST treat it as failed."
    send:
      - {path: [alice, nat, reg], label: "STUN ping", color: "#1c7ed6"}
      - {path: [reg, nat, alice], label: "you are :50311", color: "#e8590c", at: 0.6, pdu: {proto: STUN, XOR-MAPPED: "203.0.113.5:50311"}, new: [XOR-MAPPED]}
    ports: {alice:nat: {text: "flow failed", tone: bad}}
    tables: {"alice's flow": {set: [["~52 s", "203.0.113.5:50311", "failed"]]}}
  - caption: "She registers again at once with the same instance and reg-id, so the registrar replaces her old flow instead of adding a second phone. What you end with: calls for alice reach her new mapping within one ping interval, not at her next scheduled registration."
    send:
      - {path: [alice, nat, reg], label: "REGISTER (same reg-id)", color: "#1c7ed6"}
      - {path: [reg, nat, alice], label: "200 OK", color: "#2b8a3e", at: 0.6}
    ports: {alice:nat: {text: "flow up", tone: ok}}
    tables: {"alice's flow": {set: [["~52 s", "203.0.113.5:50311", "up (replaced)"]]}}
```

## SBCs and media anchoring: the carrier & enterprise approach

**The problem.** Many enterprise desk phones do not support ICE or TURN, and enterprises do not
want their internal IP addresses exposed to carriers or remote workers.

**The fix.** Place a **Session Border Controller (SBC)**—a Back-to-Back User Agent (B2BUA) at the
network border—on a public IP. A SIP proxy paired with a media relay such as Kamailio + `rtpengine`
plays the same role. The SBC does three things:

1. It rewrites SIP `Contact` and `Record-Route` so all signaling stays anchored through it, using
   `rport` toward NATted phones.
2. It rewrites SDP `c=` and `m=audio` on **both** legs to point to its own public RTP ports.
3. It uses **symmetric RTP** on both legs, latching onto each phone's NAT pinhole as soon as audio
   starts. Because both Alice and Bob send RTP to the SBC's public IP, even two phones behind
   double symmetric NATs get two-way audio with zero client-side STUN or ICE setup.

```show
title: "SBC / media anchoring: traversing double symmetric NAT"
text: "Both Alice and Bob sit behind strict symmetric NATs. The SBC on a public IP rewrites both SDPs to itself and anchors RTP with symmetric latching."
simplifies: "One SBC stands for an enterprise SBC or Kamailio + rtpengine; SIP and RTP share the drawn links."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (sym NAT)"}
    sbc: {at: [260, 120], kind: server, label: "SBC (public IP)"}
    bob: {at: [480, 120], kind: phone, label: "bob (sym NAT)"}
  links: [alice-sbc, sbc-bob]
tables:
  "SBC media anchor":
    columns: [leg, phone told to send to, SBC sends back to (latched)]
    rows: []
simulate:
  - caption: "The SBC rewrites Alice's SDP c= to its own public IP (198.51.100.1:30000) before forwarding INVITE to Bob, and rewrites Bob's 200 OK SDP to 198.51.100.1:30002 for Alice. Each phone now believes the SBC is the other end of the audio."
    send:
      - path: [alice, sbc]
        label: "INVITE (c=.1.10)"
        color: "#1c7ed6"
      - path: [sbc, bob]
        label: "INVITE (c=SBC:30000)"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SBC Rewrite, Old c=: 192.168.1.10, New c=: "198.51.100.1:30000"}
        new: [New c=]
      - path: [bob, sbc, alice]
        label: "200 OK (c=SBC:30002)"
        color: "#2b8a3e"
        at: 1.2
    tables: {"SBC media anchor": {set: [["Leg A (Alice)", "SBC:30002", waiting], ["Leg B (Bob)", "SBC:30000", waiting]]}}
  - caption: "Both phones send outbound RTP to the SBC's public IP, opening their own NAT pinholes. The SBC latches onto both pinholes (the source address of each phone's first packet) and bridges audio in both directions. Neither phone needed STUN or ICE: the one public box in the middle is what made it work."
    send:
      - path: [alice, sbc, bob]
        label: "RTP A → SBC → B"
        color: "#2b8a3e"
      - path: [bob, sbc, alice]
        label: "RTP B → SBC → A"
        color: "#c2255c"
        at: 0.4
    ports: {sbc:alice: {text: "latched", tone: ok}, sbc:bob: {text: "latched", tone: ok}}
    tables: {"SBC media anchor": {set: [["Leg A (Alice)", "SBC:30002", "203.0.113.5:51004"], ["Leg B (Bob)", "SBC:30000", "203.0.113.9:62010"]]}}
```

```quiz
question: "Alice (behind a home NAT) calls Bob (on a public IP). The call rings and connects, Bob hears Alice clearly, but Alice hears total silence. What is the single most likely cause?"
choices:
  - text: "Alice's phone advertised its private RFC 1918 IP in SDP c=, and Bob is sending RTP to that unroutable address instead of latching onto Alice's NAT pinhole"
    correct: true
    why: "Alice's outbound RTP reaches Bob's public IP cleanly, while Bob's RTP aimed at Alice's private LAN IP is dropped on the Internet — the textbook cause of one-way audio."
  - text: "Alice forgot to include ;rport in her Via header"
    why: "Missing rport breaks SIP signaling responses (like 200 OK), so the call would not even connect cleanly."
  - text: "Alice and Bob have no audio codec in common"
    why: "A codec mismatch causes 488 Not Acceptable Here during setup, not a connected call with one-way audio."
```

```quiz
question: "Why does STUN alone fail when a phone sits behind a symmetric (endpoint-dependent) NAT?"
choices:
  - text: "Symmetric NAT blocks UDP port 3478 completely"
    why: "Symmetric NAT allows outbound STUN requests; the problem is how it assigns public source ports per destination."
  - text: "The public port NAT assigns when talking to the STUN server is different from the public port NAT assigns when talking to the remote peer"
    correct: true
    why: "An endpoint-dependent mapping NAT allocates a fresh external port for each distinct destination IP:port, so the port STUN reports does not match the pinhole opened toward the peer."
  - text: "STUN only works over IPv6"
    why: "STUN was specifically created for IPv4 NAT traversal (though it supports IPv6 as well)."
```

```quiz
question: "In ICE (RFC 8445), why are host and srflx candidates tried before relay (TURN) candidates?"
choices:
  - text: "Because TURN does not support RTP audio"
    why: "TURN relays any UDP or TCP media stream, including RTP and SRTP."
  - text: "Because direct paths avoid relay server bandwidth costs and extra latency, so TURN is reserved as a fallback when direct connectivity checks fail"
    correct: true
    why: "ICE prioritizes host (same LAN), then srflx (direct across NAT), and nominates TURN only when neither direct path succeeds."
  - text: "Because TURN requires SIP ALG to be turned on"
    why: "TURN is an explicit client-server relay protocol and never relies on a router's SIP ALG."
```

```quiz
question: "Alice's TURN server gave her the relayed address 198.51.100.80:60010, and she put it in her SDP. Bob sends RTP to it, but the server discards every packet. What has Alice not done yet?"
choices:
  - text: "Installed a permission for Bob's IP address, with CreatePermission or ChannelBind"
    correct: true
    why: "RFC 8656 §3.3: the server relays a datagram from a peer only if its source IP address matches a permission on the allocation; otherwise it is silently discarded."
  - text: "Sent a Refresh request"
    why: "Refresh keeps the allocation alive (10 minutes by default, RFC 8656 §3.2); an expired allocation would have no relayed address at all, not one that drops a single peer."
  - text: "Turned on the SIP ALG in her home router"
    why: "TURN does not depend on an ALG; RFC 4787 REQ-10 says UDP ALGs SHOULD be turned off."
```

```quiz
question: "A phone uses SIP Outbound (RFC 5626) over UDP. Its STUN keepalive answer suddenly shows a different XOR-MAPPED-ADDRESS. What must the phone do?"
choices:
  - text: "Nothing: the keepalive got an answer, so the flow is fine"
    why: "RFC 5626 §4.4.2: if the XOR-MAPPED-ADDRESS changes, the UA MUST treat this as a failure of the flow."
  - text: "Treat the flow as failed and register again, so the registrar learns the new mapping"
    correct: true
    why: "RFC 5626 §4.4.2 makes a changed mapped address a flow failure; the phone recovers by registering again (§4.5), and its unchanged instance ID and reg-id let the registrar replace the old flow."
  - text: "Switch to CRLF keepalives"
    why: "RFC 5626 §4.4.1: the CRLF keepalive MUST only be used on connection-oriented transports such as TCP, never on UDP."
```

*In the labs:* the `voip-nat` series puts alice behind a masquerading home router. Read the private
addresses in her REGISTER and the address the router really gave her (`voip-nat-signalling`), find the
private address in her SDP behind one-way audio (`voip-nat-one-way-audio`), and keep a pinhole open that
the router forgets between registrations (`voip-nat-keepalive`). Each one is fixed at the Asterisk PBX,
which stays in the media path.

## Summary

- NAT rewrites the packet's outer header but not the addresses inside SIP and SDP. That mismatch is
  the usual cause of one-way audio.
- The received and rport parameters send a SIP response back to the address and port the request
  really came from.
- With symmetric RTP, a phone sends and receives on one port, and the far side answers to the
  address it saw. At least one side needs a public address.
- Mapping decides whether the address a STUN server reports is also right for another peer.
  Filtering decides who may send in, and the timer decides how often the phone must speak first.
- STUN tells a phone its outside address, which is useless to others behind an endpoint-dependent
  NAT. TURN gives it a relayed address that works, at the price of an extra hop.
- ICE gathers host, server-reflexive and relayed candidates, tests the pairs and uses one that
  answers.
- SIP Outbound keeps a registration reachable with keepalives, and a changed mapped address means
  the phone must register again.
- An SBC puts itself in both legs of the call, so phones behind any NAT only ever talk to its public
  address.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pinhole | the temporary NAT mapping that an outgoing packet opens | Why NAT causes one-way audio |
| rport | the Via parameter in which the server writes the source port it saw | Fixing SIP signaling: received and rport |
| Symmetric RTP | sending and receiving RTP on the same local port | Fixing one-way audio: symmetric RTP |
| Latching | learning the far side's real address from its first RTP packet | Fixing one-way audio: symmetric RTP |
| Endpoint-independent mapping | a NAT that reuses one outside port for every destination (the old "cone") | What a NAT really does |
| Address and port-dependent mapping | a NAT that picks a new outside port per destination (the old "symmetric") | What a NAT really does |
| STUN | the protocol that asks a public server for your outside address and port | STUN, TURN and ICE |
| TURN allocation | a public address rented on a relay server | TURN: allocations, permissions and channels |
| Candidate | one address a phone might be reached on: host, server-reflexive, peer-reflexive or relayed | ICE: candidates, priorities, checks and nomination |
| Nomination | the controlling side's final choice of a tested pair | ICE: candidates, priorities, checks and nomination |
| Flow | the long-lived path a registration opened, kept alive by the phone (SIP Outbound) | Keeping the path open |
| Session Border Controller (SBC) | a back-to-back user agent at the network's edge that anchors signaling and media | SBCs and media anchoring |

## Check your understanding

1. Why does a NAT router that works fine for HTTP Secure (HTTPS) break SIP/SDP calls?

   <details class="deeper"><summary>Answer</summary>

   HTTPS never embeds the client's local IP and port inside the application payload, and replies
   return over the same TCP connection. SIP/SDP embeds private IP addresses and UDP media ports
   inside text headers and SDP bodies, and RTP travels on separate UDP ports that the NAT router
   does not know about.

   </details>

2. What is the difference between `received=` and `rport=` on a `Via` header?

   <details class="deeper"><summary>Answer</summary>

   `received=` records the real public **IP address** the SIP request arrived from (RFC 3261), while
   `rport=` records the real public **UDP source port** (RFC 3581). Both are needed so the response
   hits the exact NAT pinhole.

   </details>

3. When does symmetric RTP fail to solve NAT traversal on its own?

   <details class="deeper"><summary>Answer</summary>

   When *both* endpoints sit behind NATs and attempt direct peer-to-peer RTP: neither side has a
   public IP for the other to send its first packet to, so neither pinhole can be opened without
   ICE/STUN, TURN or a public media-anchoring SBC.

   </details>

4. What are the three candidate types gathered by ICE, in order of preference?

   <details class="deeper"><summary>Answer</summary>

   1. **Host** (local interface IP/port), 2. **Server-reflexive (`srflx`)** (public IP/port learned
   via STUN), and 3. **Relayed (`relay`)** (public relay IP/port allocated on a TURN server).

   </details>

5. In RFC 4787's terms, which NAT behavior makes a STUN answer useless to Bob, and which one decides
   whether a stranger can send in?

   <details class="deeper"><summary>Answer</summary>

   **Address and port-dependent mapping** (the old "symmetric" NAT) gives each new destination a new
   outside port, so the port STUN saw is not the port Bob sees. **Filtering** decides who may send in;
   the mapping choice, RFC 4787 says, does not change the NAT's security at all.

   </details>

6. Why does a TURN client bind a channel instead of using Send and Data indications for voice?

   <details class="deeper"><summary>Answer</summary>

   Send and Data indications add 36 bytes to every packet; a ChannelData message adds only a 4-byte
   header (RFC 8656 §3.5). For small, frequent voice packets that difference is significant.

   </details>

## Where you'll see this

- `voip-reading-sip-security`: how SBCs also enforce TLS, Secure Real-time Transport Protocol
  (SRTP), and rate limits at the network perimeter.
- `voip-reading-troubleshooting-voip`: diagnosing one-way audio and calls that drop at 32 seconds
  due to NATted `Contact` headers or missing `rport`.

## Reference

- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581.html): An Extension to the Session Initiation Protocol (SIP) for Symmetric Response Routing (`rport`), J. Rosenberg and H. Schulzrinne, August 2003 (Introduction): §1 the hybrid response address and why (one address and port, scalability), §3 the empty flag, listening on the source port, resending an INVITE about every 20 seconds (Fixing SIP signaling)
- [RFC 3261 §18.2.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-18.2.1): Receiving Requests (`received` parameter)
- [RFC 4961](https://www.rfc-editor.org/rfc/rfc4961.html): Symmetric RTP / RTP Control Protocol (RTCP), D. Wing, BCP 131, July 2007 (Introduction): §1 UDP is not bidirectional and the term had never been defined, §4 where symmetric RTP is required, tighter firewall filters, no known harm (Fixing one-way audio)
- [RFC 7362](https://www.rfc-editor.org/rfc/rfc7362.html): Latching: Hosted NAT Traversal (HNT) for Media in Real-Time Communication, E. Ivov, H. Kaplan and D. Wing, September 2014: §1 why SBCs adopted proprietary latching, §5 latching to a malicious source, restricted latching, the same-NAT and CGN gap (Going deeper: where latching came from)
- [RFC 5626](https://www.rfc-editor.org/rfc/rfc5626.html): Managing Client-Initiated Connections in SIP (Outbound / NAT keepalives)
- [RFC 8489](https://www.rfc-editor.org/rfc/rfc8489.html): Session Traversal Utilities for NAT (STUN) (§5 header format, `XOR-MAPPED-ADDRESS`)
- [RFC 8656](https://www.rfc-editor.org/rfc/rfc8656.html): Traversal Using Relays around NAT (TURN)
- [RFC 8445](https://www.rfc-editor.org/rfc/rfc8445.html): Interactive Connectivity Establishment (ICE)
- [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html): Network Address Translation (NAT) Behavioral Requirements for Unicast UDP (endpoint-independent vs endpoint-dependent mapping)
- M. Holdrege and P. Srisuresh, ["Protocol Complications with the IP Network Address Translator", RFC 3027](https://www.rfc-editor.org/rfc/rfc3027.html), January 2001: §4.5, SIP will not normally traverse a NAT without a SIP-ALG, since responses go to the port in the message; SDP addresses lose significance (Introduction)
- J. Rosenberg, J. Weinberger, C. Huitema and R. Mahy, ["STUN - Simple Traversal of UDP Through NATs", RFC 3489](https://www.rfc-editor.org/rfc/rfc3489.html), March 2003: the original STUN and its NAT classification (Going deeper: how STUN learned its limits)
- J. Rosenberg, R. Mahy, P. Matthews and D. Wing, ["Session Traversal Utilities for NAT (STUN)", RFC 5389](https://www.rfc-editor.org/rfc/rfc5389.html), October 2008: §1 and §2, why classic STUN was changed, faulty classification, the new name, STUN as a tool for ICE (STUN, TURN and ICE, and its Going deeper fold)
- J. Rosenberg, ["Interactive Connectivity Establishment (ICE)", RFC 5245](https://www.rfc-editor.org/rfc/rfc5245.html), April 2010, since replaced by RFC 8445 (Going deeper: how STUN learned its limits)
- F. Audet and C. Jennings, ["Network Address Translation (NAT) Behavioral Requirements for Unicast UDP", RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html), January 2007: §3 the cone/symmetric terms dropped, §4.1 the three mapping behaviors and REQ-1, §4.3 REQ-5 timers, §5 the three filtering behaviors and REQ-8, §6 hairpinning REQ-9, §7 REQ-10 ALGs off (What a NAT really does)
- M. Petit-Huguenin et al., ["Session Traversal Utilities for NAT (STUN)", RFC 8489](https://www.rfc-editor.org/rfc/rfc8489.html), February 2020: §6.2.1 retransmission (500 ms, Rc = 7, 39.5 s), §14.2 XOR-MAPPED-ADDRESS and why it is XORed (STUN, TURN and ICE)
- D. McGrew and E. Rescorla, ["Datagram Transport Layer Security (DTLS) Extension to Establish Keys for the Secure Real-time Transport Protocol (SRTP)", RFC 5764](https://www.rfc-editor.org/rfc/rfc5764.html), May 2010: §5.1.2 first-byte demultiplexing of STUN, DTLS and RTP on one port (STUN, TURN and ICE)
- T. Reddy et al., ["Traversal Using Relays around NAT (TURN)", RFC 8656](https://www.rfc-editor.org/rfc/rfc8656.html), February 2020: §3.1 ports 3478 and 5349, §3.2 allocations, authentication and the 10-minute lifetime, §3.3 permissions (5 minutes), §3.4 Send and Data indications, §3.5 channels, 36 versus 4 bytes, 0x4000–0x4FFF (TURN)
- A. Keranen, C. Holmberg and J. Rosenberg, ["Interactive Connectivity Establishment (ICE)", RFC 8445](https://www.rfc-editor.org/rfc/rfc8445.html), July 2018: §5.1.2 candidate priority and recommended type preferences, §6.1.1 roles, §6.1.2.3 pair priority, §6.1.2.6 pair states, §14.2 Ta = 50 ms, §7.2.2 check credentials, §8.1.1 nomination with USE-CANDIDATE, §11 keepalives and Tr (ICE); §1 the earlier fixes and their "complexity and brittleness", §2 searching all pairs and preferring direct routes (ICE)
- C. Jennings, R. Mahy and F. Audet (eds.), ["Managing Client-Initiated Connections in the Session Initiation Protocol (SIP)", RFC 5626](https://www.rfc-editor.org/rfc/rfc5626.html), October 2009: §3.1 instance ID and reg-id, §3.5 keepalives, §4.4 Flow-Timer and the 80–100% rule, §4.4.1 CRLF ping and pong, 10 s, 95–120 s, §4.4.2 STUN keepalive every 24–29 s and a changed mapping as flow failure (Keeping the path open)
