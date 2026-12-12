# NAT traversal: one-way audio, rport, symmetric RTP, STUN, TURN, ICE and SBCs

Web browsing barely notices **Network Address Translation (NAT)**: your browser opens an outbound
Transmission Control Protocol (TCP) connection, the NAT router rewrites the outer Internet Protocol
(IP) source address and port, and the reply comes straight back through the same mapping. Voice
over IP (VoIP) breaks that assumption completely, because the **Session Initiation Protocol (SIP)**
and **Session Description Protocol (SDP)** write IP addresses and User Datagram Protocol (UDP)
ports *inside* the message body — and Real-time Transport Protocol (RTP) media travels on separate ports from SIP signalling. That
mismatch is the number-one cause of **one-way audio** in IP telephony.

## Concepts for this lesson

- **One-way audio:** a call connects and rings normally, yet one side hears silence because RTP
  packets in that direction are sent to an unreachable private IP address or blocked by a NAT
  firewall.
- **`received` and `rport`:** parameters added to a SIP `Via` header (Request for Comments, RFC,
  3261 and RFC 3581) recording the real public IP and UDP port a request arrived from so responses
  return through the NAT pinhole.
- **Symmetric RTP:** sending and receiving RTP on the exact same local UDP port (RFC 4961), letting
  a server learn a NATted phone's real public IP and port from its first incoming audio packet.
- **Session Traversal Utilities for NAT (STUN):** a lightweight protocol (RFC 8489) that lets a
  client discover its own public IP and port as seen by a server on the Internet.
- **Traversal Using Relays around NAT (TURN):** an extension of STUN (RFC 8656) that allocates a
  public relay address on a server when direct peer-to-peer media is blocked.
- **Interactive Connectivity Establishment (ICE):** the RFC 8445 framework that gathers local, STUN
  and TURN candidates, tests pairs with connectivity checks, and picks the best working path.
- **Session Border Controller (SBC):** a Back-to-Back User Agent (B2BUA) at the network edge that
  rewrites SIP/SDP addresses and anchors RTP media so endpoints behind NAT work without STUN or ICE.

## Why NAT causes one-way audio

**The problem.** Alice's desk phone sits on a home Local Area Network (LAN) with private address
`192.168.1.10`. Her home router NATs outbound traffic to public IP `203.0.113.5`. When Alice calls
Bob on a public IP (`198.51.100.50`), Alice's phone only knows its own LAN address — so it writes
`c=IN IP4 192.168.1.10` and `m=audio 16384` inside its SDP offer.

The NAT router translates the outer IP header of Alice's `INVITE` (`192.168.1.10` → `203.0.113.5`),
but it leaves the SDP text untouched. Bob's phone reads `c=IN IP4 192.168.1.10` and sends his RTP
audio straight toward `192.168.1.10:16384` — a private RFC 1918 address that Internet routers drop
immediately! Meanwhile, Alice's RTP to Bob (`198.51.100.50:20000`) reaches Bob cleanly. Result:
**Bob hears Alice, but Alice hears dead silence.**

```show
title: "NAT mapping table and one-way audio"
text: "Alice sits behind a NAT router (.1.10 → 203.0.113.5). Watch her RTP reach Bob while Bob's RTP to her private SDP address drops on the Internet."
simplifies: "SIP signalling already succeeded; the card focuses on the SDP c= line and the resulting RTP streams."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice 192.168.1.10"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    bob: {at: [480, 120], kind: phone, label: "bob 198.51.100.50"}
  links: [alice-nat, nat-bob]
tables:
  "NAT translation table":
    columns: [proto, inside local, outside global]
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
  - caption: "Bob obeys Alice's SDP and sends RTP to 192.168.1.10:16384. That private IP is unroutable on the Internet (and never hits NAT's pinhole). Alice hears dead silence: one-way audio!"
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
5060 and tries to rewrite private IPs inside `Via`, `Contact` and SDP on the fly. In practice,
buggy ALGs frequently corrupt `Content-Length`, break `Via` branches, fail completely over Transport Layer Security (TLS)
(port 5061), or clash with a provider's SBC that already handles NAT properly. That is why VoIP
engineers almost universally disable SIP ALG and rely on explicit standards (`rport`, symmetric
RTP, ICE or an SBC).

</details>

## Fixing SIP signalling: `received` and `rport`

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

```text
Example — RFC 3581 Via header before and after the server stamps it
Sent by Alice:
  Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK91a2;rport

Returned by Server in 200 OK:
  Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK91a2;received=203.0.113.5;rport=49152
```

To keep that UDP NAT pinhole from timing out (RFC 4787 asks NATs to keep an idle UDP mapping for at
least 2 minutes, but many expire it sooner), the phone or server sends periodic keepalives (short `REGISTER` intervals, SIP
`OPTIONS` pings, or Carriage Return Line Feed (CRLF) keepalives per RFC 5626).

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
  - caption: "The server sees the mismatch, appends ;received=203.0.113.5;rport=49152, and sends 200 OK straight back to 203.0.113.5:49152. NAT translates it to Alice."
    send:
      - path: [srv, nat, alice]
        label: "200 OK → :49152"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Outer dst: "203.0.113.5:49152", received: 203.0.113.5, rport: 49152}
        new: [received, rport]
        tag: [received, rport]
    ports: {alice:nat: {text: "200 OK arrived", tone: ok}}
```

## Fixing one-way audio: symmetric RTP

**The problem.** `rport` fixed SIP signalling, but RTP media uses different UDP ports negotiated in
SDP. How can Bob (or a Private Branch Exchange (PBX)/SBC) reach Alice's phone if Alice's SDP still contains `192.168.1.10`?

**The fix.** **Symmetric RTP** (RFC 4961): Alice's phone sends and receives RTP on the **same local
UDP port** (`16384`). The moment Alice sends her first RTP packet to Bob's public IP
(`198.51.100.50:20000`), her NAT router opens a pinhole (`203.0.113.5:51004` ↔ `192.168.1.10:16384`).
Bob's server (or SBC) ignores the private IP in Alice's SDP, **learns `203.0.113.5:51004` from the
source header of Alice's first arriving RTP packet** (a technique called *latching*, RFC 7362), and immediately directs its outbound RTP back
to `203.0.113.5:51004`!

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

## STUN, TURN and ICE: client-driven NAT traversal

**The problem.** When two endpoints (such as two WebRTC browsers or remote softphones) both sit
behind NATs and firewalls, how can they find a working media path between them?

**The fix.** Three IETF standards build on each other:

1. **STUN (RFC 8489):** Alice sends a 20-byte UDP **Binding Request** to a public STUN server (default
   port **3478**). The STUN server replies with a **Binding Success Response** carrying an
   **`XOR-MAPPED-ADDRESS`** attribute — Alice's public IP and port as seen from the Internet (XORed
   with the magic cookie `0x2112A442` so naive NAT ALGs don't corrupt it).
   - **When STUN works:** behind an **endpoint-independent mapping** ("cone") NAT, where Alice's
     local port `16384` gets the *same* public port `51004` whether she talks to the STUN server or
     to Bob.
   - **When STUN fails:** behind an **endpoint-dependent mapping** (**symmetric NAT**, common on
     corporate firewalls and mobile carrier NATs), where talking to the STUN server maps to port
     `51004`, but talking to Bob maps to a *different* port `51099` — making the STUN answer useless
     to Bob!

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
text: "Compare what happens when Alice queries a STUN server behind a cone NAT versus a symmetric NAT."
simplifies: "One STUN server on UDP 3478; Bob's side is shown as a public endpoint."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice :16384"}
    nat: {at: [220, 120], label: "NAT"}
    stun: {at: [460, 40], kind: server, label: "STUN :3478"}
    bob: {at: [460, 200], kind: phone, label: "bob :20000"}
  links: [alice-nat, nat-stun, nat-bob]
tables:
  "NAT mapping for alice:16384":
    columns: [NAT type, dest STUN, dest Bob, result]
    rows: []
simulate:
  - caption: "Cone (endpoint-independent) NAT: Alice asks STUN and learns 203.0.113.5:51004. When she sends to Bob, NAT reuses the SAME port 51004 — so STUN's answer works!"
    send:
      - path: [alice, nat, stun]
        label: "STUN Binding Req"
        color: "#1c7ed6"
        pdu: {proto: STUN, Type: "Binding Req", Cookie: "0x2112A442"}
      - path: [stun, nat, alice]
        label: "XOR-MAPPED :51004"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: STUN, XOR-MAPPED: "203.0.113.5:51004"}
    tables: {"NAT mapping for alice:16384": {set: [["Cone NAT", ":51004", ":51004 (same)", "STUN succeeds"]]}}
  - caption: "Symmetric (endpoint-dependent) NAT: STUN reports :51004, so Alice advertises :51004 in SDP — but NAT assigns a DIFFERENT port (:51099) for Bob. Packets Bob sends to :51004 are dropped!"
    send:
      - path: [bob, nat]
        label: "RTP → :51004"
        color: "#c92a2a"
        drop: "wrong port (mapped :51099)"
        pdu: {proto: RTP, Dst: "203.0.113.5:51004", Expected: ":51099"}
    ports: {nat:bob: {text: "needs TURN", tone: bad}}
    tables: {"NAT mapping for alice:16384": {set: [["Symmetric NAT", ":51004", ":51099 (diff!)", "STUN fails → use TURN"]]}}
```

2. **TURN (RFC 8656):** when direct peer-to-peer fails (symmetric NAT or a firewall blocking UDP
   except to port 443), Alice authenticates to a **TURN server** and sends an `Allocate` request.
   The TURN server reserves a public **relayed transport address** (say `198.51.100.80:60010`) and
   forwards media packets between Alice and Bob. TURN works across virtually any NAT, at the cost
   of relay bandwidth and extra hops.

3. **ICE (RFC 8445):** instead of guessing whether STUN or TURN is needed, **ICE** automates both:
   - Each endpoint gathers three kinds of **candidates**: **host** (local LAN IP), **srflx** (server-reflexive
     public IP from STUN), and **relay** (relayed IP from TURN), and lists them in SDP as
     `a=candidate:` lines:
     ```text
     Example — ICE candidates in SDP (RFC 8445)
     a=candidate:1 1 UDP 2122252543 192.168.1.10 16384 typ host
     a=candidate:2 1 UDP 1686052607 203.0.113.5 51004 typ srflx raddr 192.168.1.10 rport 16384
     a=candidate:3 1 UDP 41885439 198.51.100.80 60010 typ relay raddr 203.0.113.5 rport 51004
     ```
   - Both sides pair their candidates, sort by priority (preferring direct host → srflx → relay),
     and fire STUN **connectivity checks** from both sides simultaneously (simultaneously punching
     both NAT pinholes!).
   - The controlling agent **nominates** the highest-priority pair that succeeds, and RTP starts
     flowing over it.

```mermaid
flowchart TD
  G["1. Gather candidates<br/>(host, STUN srflx, TURN relay)"] --> E["2. Exchange candidates<br/>in SDP offer/answer"]
  E --> C["3. Run STUN connectivity checks<br/>on candidate pairs (highest priority first)"]
  C --> D{"Direct pair<br/>(host or srflx) works?"}
  D -- "Yes" --> P["4. Nominate direct pair<br/>(lowest latency, no relay cost)"]
  D -- "No (symmetric NAT / firewall)" --> T["4. Nominate TURN relay pair<br/>(guaranteed delivery)"]
```

```show
title: "ICE connectivity checks: trying host, srflx and TURN relay"
text: "Alice and Bob are both behind NATs. Watch ICE test candidate pairs in priority order and nominate the best working path."
simplifies: "Controlling agent is Alice; Bob's symmetric NAT blocks srflx so ICE falls back cleanly to TURN."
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
  - caption: "Pair 1 (host ↔ host): STUN check to Bob's private LAN IP fails immediately — they are on different networks."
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
  - caption: "Pair 3 (relay ↔ srflx): STUN check through the TURN relay succeeds in both directions! Alice nominates it (USE-CANDIDATE) and RTP flows over the TURN relay."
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

## SBCs and media anchoring: the carrier & enterprise approach

**The problem.** Many enterprise desk phones do not support ICE or TURN, and enterprises do not
want their internal IP addresses exposed to carriers or remote workers.

**The fix.** Place a **Session Border Controller (SBC)** — or a SIP proxy paired with a media relay
such as Kamailio + `rtpengine` — on a public IP at the network border. The SBC:

1. Rewrites SIP `Contact` and `Record-Route` so all signalling stays anchored through it (using
   `rport` toward NATted phones).
2. Rewrites SDP `c=` and `m=audio` on **both** legs to point to its own public RTP ports.
3. Uses **symmetric RTP** on both legs, latching onto each phone's NAT pinhole the moment audio
   starts. Because both Alice and Bob send RTP to the SBC's public IP, even two phones behind
   double symmetric NATs get reliable two-way audio with zero client-side STUN or ICE configuration.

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
    columns: [leg, SDP advertised, latched NAT pinhole]
    rows: []
simulate:
  - caption: "The SBC rewrites Alice's SDP c= to its own public IP (198.51.100.1:30000) before forwarding INVITE to Bob, and rewrites Bob's 200 OK SDP c= to 198.51.100.1:30002 for Alice."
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
    tables: {"SBC media anchor": {set: [["Leg A (Alice)", "SBC:30002", waiting], ["Leg B (Bob)", "SBC:30000", waiting]]}}
  - caption: "Both phones send outbound RTP to the SBC's public IP, opening their own NAT pinholes. The SBC latches onto both pinholes and bridges audio cleanly in both directions."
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
    why: "Missing rport breaks SIP signalling responses (like 200 OK), so the call would not even connect cleanly."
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
    why: "ICE prioritises host (same LAN), then srflx (direct across NAT), and nominates TURN only when neither direct path succeeds."
  - text: "Because TURN requires SIP ALG to be turned on"
    why: "TURN is an explicit client-server relay protocol and never relies on a router's SIP ALG."
```

*Coming in the labs:* you will place a `pjsua` phone behind a Linux NAT router, trigger real
one-way audio in a capture, then fix it first with Kamailio `rport` + `rtpengine` media anchoring
and observe the NAT translation table and RTP streams recover.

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

## Where you'll see this

- `voip-reading-sip-security`: how SBCs also enforce TLS, Secure RTP (Secure Real-time Transport Protocol, SRTP) and rate limits at the
  network perimeter.
- `voip-reading-troubleshooting-voip`: diagnosing one-way audio and calls that drop at 32 seconds
  due to NATted `Contact` headers or missing `rport`.

## Reference

- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581): An Extension to the Session Initiation Protocol (SIP) for Symmetric Response Routing (`rport`)
- [RFC 3261 §18.2.1](https://www.rfc-editor.org/rfc/rfc3261#section-18.2.1): Receiving Requests (`received` parameter)
- [RFC 4961](https://www.rfc-editor.org/rfc/rfc4961): Symmetric RTP / RTP Control Protocol (RTCP)
- [RFC 7362](https://www.rfc-editor.org/rfc/rfc7362): Latching: Hosted NAT Traversal (HNT) for Media in Real-Time Communication
- [RFC 5626](https://www.rfc-editor.org/rfc/rfc5626): Managing Client-Initiated Connections in SIP (Outbound / NAT keepalives)
- [RFC 8489](https://www.rfc-editor.org/rfc/rfc8489): Session Traversal Utilities for NAT (STUN) (§5 header format, `XOR-MAPPED-ADDRESS`)
- [RFC 8656](https://www.rfc-editor.org/rfc/rfc8656): Traversal Using Relays around NAT (TURN)
- [RFC 8445](https://www.rfc-editor.org/rfc/rfc8445): Interactive Connectivity Establishment (ICE)
- [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787): Network Address Translation (NAT) Behavioral Requirements for Unicast UDP (endpoint-independent vs endpoint-dependent mapping)
